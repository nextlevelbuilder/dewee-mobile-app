import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The one seam between the relay client and the network, so tests drive the client without a server.
public protocol HTTPTransport: Sendable {
    /// Sends `request` and returns the full body.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Sends `request` and returns the response head plus the body as it arrives.
    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>)
    /// Same as `send`, refusing a body of more than `maxBytes` with `ResponseTooLargeError`.
    func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse)
}

extension HTTPTransport {
    public func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await send(request)
        guard data.count <= maxBytes else { throw ResponseTooLargeError() }
        return (data, response)
    }
}

/// The body passed the size the caller allows; reading stopped.
public struct ResponseTooLargeError: Error, Equatable, Sendable {
    public init() {}
}

/// `URLSession` transport with an ephemeral configuration: no disk cache, cookies or credential
/// storage, so tokens and responses never land in a shared cache.
///
/// A redirect is never followed: it would carry the bearer token, a refresh token in a body or a
/// decision to an address the person never chose. The caller gets the redirect answer itself.
public final class URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            #if !canImport(FoundationNetworking)
            configuration.waitsForConnectivity = false // the only behavior elsewhere
            #endif
            configuration.timeoutIntervalForRequest = 30
            self.session = URLSession(configuration: configuration)
        }
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #if canImport(FoundationNetworking)
        // This Foundation never asks a task's own delegate about a redirect.
        return try await send(request, maxBytes: .max)
        #else
        let (data, response) = try await session.data(for: request, delegate: RedirectRefusal())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
        #endif
    }

    /// Stops reading as soon as the body passes `maxBytes`, whatever length the server announced.
    public func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (response, chunks) = try await stream(request)
        guard response.expectedContentLength <= Int64(maxBytes) else { throw ResponseTooLargeError() }
        var data = Data()
        for try await chunk in chunks {
            guard chunk.count <= maxBytes - data.count else { throw ResponseTooLargeError() }
            data.append(chunk)
        }
        // A cancelled task ends the stream early; a cut body is never returned as a whole one.
        try Task.checkCancellation()
        return (data, response)
    }

    public func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        #if canImport(FoundationNetworking)
        return try await StreamingTaskDelegate.stream(request, session: session)
        #else
        return try await streamBytes(request)
        #endif
    }

    #if !canImport(FoundationNetworking)
    private func streamBytes(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectRefusal())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let body = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                do {
                    // Yield at line ends so events reach the parser without waiting for a full buffer.
                    var chunk = Data()
                    for try await byte in bytes {
                        chunk.append(byte)
                        if byte == 0x0A || chunk.count >= 4096 {
                            continuation.yield(chunk)
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !chunk.isEmpty { continuation.yield(chunk) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (http, body)
    }
    #endif
}

#if !canImport(FoundationNetworking)
/// Refuses every redirect, so the redirect answer itself becomes the response.
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
#endif

#if canImport(FoundationNetworking)
/// Delivers a body as it arrives where `URLSession.bytes(for:)` does not exist.
private final class StreamingTaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // @unchecked: `head` and `settled` are guarded by `lock`; the continuation is safe to use from any thread.
    private let lock = NSLock()
    private var head: CheckedContinuation<HTTPURLResponse, Error>?
    private var settled: Result<HTTPURLResponse, Error>?
    private let body: AsyncThrowingStream<Data, Error>.Continuation

    private init(body: AsyncThrowingStream<Data, Error>.Continuation) {
        self.body = body
    }

    static func stream(
        _ request: URLRequest, session: URLSession
    ) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let delegate = StreamingTaskDelegate(body: continuation)
        // This Foundation streams only to a session's own delegate, so each stream gets a session.
        let session = URLSession(configuration: session.configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        continuation.onTermination = { _ in task.cancel() }
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (head: CheckedContinuation<HTTPURLResponse, Error>) in
                delegate.wait(head)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        return (response, stream)
    }

    /// A task cancelled before it started may already have ended; its result is kept for `head`.
    private func wait(_ head: CheckedContinuation<HTTPURLResponse, Error>) {
        let known = lock.withLock { () -> Result<HTTPURLResponse, Error>? in
            if settled == nil { self.head = head }
            return settled
        }
        if let known { head.resume(with: known) }
    }

    /// The first result wins; later ones are ignored.
    private func settleHead(_ result: Result<HTTPURLResponse, Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<HTTPURLResponse, Error>? in
            guard settled == nil else { return nil }
            settled = result
            defer { head = nil }
            return head
        }
        waiting?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            settleHead(.failure(URLError(.badServerResponse)))
            completionHandler(.cancel)
            return
        }
        settleHead(.success(http))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        body.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        settleHead(.failure(error ?? URLError(.badServerResponse)))
        body.finish(throwing: error)
    }
}
#endif

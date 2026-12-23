package com.nextlevelbuilder.dewee.network

import java.io.BufferedInputStream
import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient

/**
 * A real HTTP/1.1 socket on this machine, for what an interceptor double cannot show: how the HTTP
 * client itself redirects, repeats and cancels. [answer] returns the raw response, or null to hang
 * up without one. Every request is recorded as `METHOD path body`.
 */
class LocalServer(private val answer: (request: String) -> String?) : Closeable {
    private val server = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
    private val sockets = CopyOnWriteArrayList<Socket>()
    val requests = CopyOnWriteArrayList<String>()
    val port: Int = server.localPort

    init {
        thread(isDaemon = true) {
            try {
                while (true) {
                    val socket = server.accept()
                    sockets += socket
                    thread(isDaemon = true) { serve(socket) }
                }
            } catch (_: IOException) {
                // Closed.
            }
        }
    }

    private fun serve(socket: Socket) = try {
        socket.use {
            val input = BufferedInputStream(it.getInputStream())
            while (true) {
                val request = read(input) ?: break
                requests += request
                val response = answer(request) ?: break
                it.getOutputStream().apply { write(response.toByteArray()) }.flush()
            }
        }
    } catch (_: IOException) {
        // The client went away.
    }

    private fun read(input: BufferedInputStream): String? {
        val start = line(input) ?: return null
        var length = 0
        while (true) {
            val header = line(input) ?: return null
            if (header.isEmpty()) break
            if (header.startsWith("content-length:", ignoreCase = true)) length = header.substringAfter(':').trim().toInt()
        }
        val body = String(input.readNBytes(length))
        return "${start.substringBeforeLast(' ')} $body".trim()
    }

    private fun line(input: BufferedInputStream): String? {
        val text = StringBuilder()
        while (true) {
            when (val byte = input.read()) {
                -1 -> return null
                '\n'.code -> return text.toString().trimEnd('\r')
                else -> text.append(byte.toChar())
            }
        }
    }

    /** The production client, sent to this socket instead of the https origin it asks for. */
    fun transport(): RelayTransport = RelayTransport(
        FakeRelay.BASE_URL.toHttpUrl(),
        RelayTransport.defaultHttpClient().newBuilder().addInterceptor { chain ->
            val local = chain.request().url.newBuilder().scheme("http").host("127.0.0.1").port(port).build()
            chain.proceed(chain.request().newBuilder().url(local).build())
        }.build(),
    )

    fun client(): RelayClient = RelayClient(transport(), StaticTokens("dfa_SYNTHETIC_a"))

    override fun close() {
        server.close()
        sockets.forEach(Socket::close)
    }

    companion object {
        fun http(status: Int, body: String, vararg headers: String): String =
            (listOf("HTTP/1.1 $status Synthetic", "Content-Type: application/json", "Content-Length: ${body.toByteArray().size}") + headers)
                .joinToString("\r\n", postfix = "\r\n\r\n") + body
    }
}

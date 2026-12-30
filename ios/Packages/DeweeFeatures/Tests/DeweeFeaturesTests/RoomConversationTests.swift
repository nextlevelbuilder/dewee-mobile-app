import DeweeCore
@testable import DeweeFeatures
import XCTest

@MainActor
final class RoomConversationTests: XCTestCase {
    private func ids(_ room: RoomConversation) -> [String] { room.feed?.messages.map(\.id) ?? [] }

    func testOpeningReadsOldestFirstAndThenFollowsWithSync() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        let first = await room.step()
        XCTAssertEqual(first, 3)
        XCTAssertEqual(ids(room), ["m1", "m2"])
        transport.on("POST rooms/sync", .json(200, RoomSample.sync([RoomSample.message("m3", seq: 3)])))
        _ = await room.step()
        XCTAssertEqual(ids(room), ["m1", "m2", "m3"])
        XCTAssertEqual(transport.requests("POST rooms/sync").last?.jsonBody["cursor"] as? String, "snap-1")
        XCTAssertEqual(room.feed?.latestPublicSeq, 3)
    }

    func testAnOlderPageComesFirstAndNeverMovesTheLiveCursor() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        transport.on("POST rooms/messages", .json(200, RoomSample.page([RoomSample.message("m0")])))
        room.loadOlder()
        _ = await room.step()
        XCTAssertEqual(ids(room), ["m0", "m1", "m2"])
        XCTAssertEqual(room.feed?.hasOlder, false)
        _ = await room.step()
        XCTAssertEqual(transport.requests("POST rooms/sync").last?.jsonBody["cursor"] as? String, "snap-1")
    }

    func testARemovalReplacesTheMessageWhereItStood() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        transport.on("POST rooms/sync", .json(200, RoomSample.sync([RoomSample.message("m1", body: "")])))
        _ = await room.step()
        XCTAssertEqual(ids(room), ["m1", "m2"])
        XCTAssertEqual(room.feed?.messages.first?.isRemoved, true)
    }

    func testAChangedPolicyPurgesAndReadsAfreshWithoutTheOldRecipients() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "secret"
        room.setPrivate(true)
        room.toggleRecipient(RoomSample.lan)
        XCTAssertTrue(room.canSend)
        transport.on("POST rooms/sync", .json(200, RoomSample.sync(epoch: 2)))
        let delay = await room.step()
        XCTAssertEqual(delay, 0)
        XCTAssertNil(room.feed)
        XCTAssertEqual(room.draft, "secret")
        XCTAssertTrue(room.isPrivate)
        XCTAssertTrue(room.recipients.isEmpty)
        XCTAssertFalse(room.canSend, "a private message is never sent to everyone instead")
        transport.on("POST rooms/get", .json(200, RoomSample.details(epoch: 2)))
        transport.on("POST rooms/messages", .json(200, RoomSample.page([], epoch: 2)))
        _ = await room.step()
        XCTAssertEqual(room.feed?.room.policyEpoch, 2)
        XCTAssertEqual(ids(room), [])
    }

    func testAnExpiredCursorPurgesAndReadsAfresh() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        transport.on("POST rooms/sync", .json(410, refusal("cursor_expired")))
        let delay = await room.step()
        XCTAssertEqual(delay, 0)
        XCTAssertNil(room.feed)
        XCTAssertEqual(room.phase, .loading)
        _ = await room.step()
        XCTAssertEqual(ids(room), ["m1", "m2"])
    }

    func testLostAccessKeepsNothingAndStopsAsking() async throws {
        for (status, code) in [(403, "forbidden"), (404, "not_found"), (404, "client_unavailable")] {
            let transport = QueuedTransport()
            let (store, room) = try await openedRoom(transport)
            _ = await room.step()
            room.draft = "half written"
            transport.on("POST rooms/sync", .json(status, refusal(code)))
            transport.on("POST rooms/list", .json(200, ["rooms": [], "self_user_id": RoomSample.me]))
            let delay = await room.step()
            XCTAssertNil(delay, code)
            XCTAssertNil(room.feed, code)
            XCTAssertEqual(room.draft, "", code)
            XCTAssertTrue(store.rooms.isEmpty, code)
        }
    }

    func testAServerProblemKeepsTheMessagesAndBacksOffToThirtySeconds() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        transport.on("POST rooms/sync", .json(503, refusal("runtime_unavailable")))
        let delay = await room.step()
        XCTAssertEqual(delay, 4)
        XCTAssertEqual(ids(room), ["m1", "m2"])
        XCTAssertNotNil(room.staleFailure)
        XCTAssertFalse(room.canSend)
        transport.on("POST rooms/sync", .json(429, ["error": ["code": "rate_limited", "message": "m", "retry_after_seconds": 60]]))
        let limited = await room.step()
        XCTAssertEqual(limited, 60)
    }

    func testLeavingTheScreenDropsTheMessagesAndKeepsTheDraft() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "later"
        room.leave()
        XCTAssertNil(room.feed)
        XCTAssertEqual(room.draft, "later")
    }

    func testClosingTheWorkspaceWipesEverything() async throws {
        let transport = QueuedTransport()
        let (store, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "later"
        store.close()
        XCTAssertNil(room.feed)
        XCTAssertEqual(room.draft, "")
        XCTAssertTrue(store.rooms.isEmpty)
        XCTAssertNil(store.directory)
        let delay = await room.step()
        XCTAssertNil(delay)
    }

    func testSeeingTheNewestMessageMarksItReadOnce() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        transport.on("POST rooms/sync", .json(200, RoomSample.sync([RoomSample.message("m3", seq: 3)])))
        _ = await room.step()
        room.markSeen()
        _ = await room.step()
        XCTAssertEqual(transport.requests("POST rooms/read").last?.jsonBody["public_seq"] as? Int, 3)
        room.markSeen()
        _ = await room.step()
        XCTAssertEqual(transport.requests("POST rooms/read").count, 1)
    }

    // MARK: Sending

    func testAnUnconfirmedSendIsRetriedAsTheSameMessageAfterLooking() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "once"
        transport.on("POST rooms/send", .fail(.networkConnectionLost))
        await room.send()
        XCTAssertEqual(room.sendState, .unconfirmed)
        XCTAssertTrue(room.isComposerLocked)
        room.setPrivate(true)
        XCTAssertFalse(room.isPrivate)
        transport.on("POST rooms/send", .json(503, refusal("runtime_unavailable")))
        await room.send()
        let sent = transport.requests("POST rooms/send")
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0].jsonBody as NSDictionary, sent[1].jsonBody as NSDictionary)
    }

    func testARetryIsNotSentWhenTheMessageAlreadyArrived() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "once"
        transport.on("POST rooms/send", .fail(.timedOut))
        await room.send()
        let client = try XCTUnwrap(transport.requests("POST rooms/send").first?.jsonBody["client_message_id"] as? String)
        transport.on("POST rooms/messages", .json(200, RoomSample.page(
            [RoomSample.message("m3", seq: 3, body: "once", sender: RoomSample.me, client: client)])))
        await room.send()
        XCTAssertEqual(transport.requests("POST rooms/send").count, 1)
        XCTAssertEqual(room.sendState, .idle)
        XCTAssertEqual(room.draft, "")
    }

    func testAnUnconfirmedMessageThatShowsUpClearsTheComposer() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "once"
        transport.on("POST rooms/send", .fail(.timedOut))
        await room.send()
        let client = try XCTUnwrap(transport.requests("POST rooms/send").first?.jsonBody["client_message_id"] as? String)
        transport.on("POST rooms/sync", .json(200, RoomSample.sync(
            [RoomSample.message("m3", seq: 3, body: "once", sender: RoomSample.me, client: client)])))
        _ = await room.step()
        XCTAssertEqual(room.sendState, .idle)
        XCTAssertEqual(room.draft, "")
    }

    func testARefusedSendKeepsTheTextAndAConflictIsNeverSentAgain() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.draft = "once"
        transport.on("POST rooms/send", .json(400, refusal("invalid_request")))
        await room.send()
        guard case .failed = room.sendState else { return XCTFail("\(room.sendState)") }
        XCTAssertEqual(room.draft, "once")
        XCTAssertFalse(room.isComposerLocked)
        transport.on("POST rooms/send", .json(409, refusal("idempotency_conflict")))
        await room.send()
        XCTAssertEqual(room.sendState, .conflict)
        XCTAssertFalse(room.canSend)
        await room.send()
        XCTAssertEqual(transport.requests("POST rooms/send").count, 2)
        room.discard()
        XCTAssertEqual(room.draft, "")
        XCTAssertEqual(room.sendState, .idle)
    }

    func testAPrivateMessageNamesItsRecipientsAndAReplyItsTarget() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        room.reply(to: room.feed?.messages.first)
        room.draft = "only you"
        room.setPrivate(true)
        XCTAssertFalse(room.canSend, "nobody is chosen yet")
        room.toggleRecipient(RoomSample.me)
        XCTAssertFalse(room.canSend, "nobody writes privately to themselves")
        room.toggleRecipient(RoomSample.me)
        room.toggleRecipient(RoomSample.lan)
        transport.on("POST rooms/send", .fail(.timedOut))
        await room.send()
        let body = try XCTUnwrap(transport.requests("POST rooms/send").first?.jsonBody)
        XCTAssertEqual(body["visibility"] as? String, "addressed_private")
        XCTAssertEqual(body["recipient_user_ids"] as? [String], [RoomSample.lan])
        XCTAssertEqual(body["reply_to_message_id"] as? String, "m1")
    }

    func testAViewerCannotSend() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport, role: "viewer")
        _ = await room.step()
        room.draft = "hi"
        XCTAssertFalse(room.mayPost)
        XCTAssertFalse(room.canSend)
        XCTAssertFalse(room.mayManage)
        XCTAssertTrue(room.mayLeave)
    }

    // MARK: Results and members

    func testOnlyACompletedPrivateAgentResultIsAccepted() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        let result = RoomSample.message("m3", seq: 3, [
            "sender_kind": "agent", "visibility": "addressed_private", "phase": "completed", "task_id": "t1",
        ])
        transport.on("POST rooms/messages", .json(200, RoomSample.page([result, RoomSample.message("m1", ["task_id": "t2", "phase": "completed"])])))
        _ = await room.step()
        let messages = try XCTUnwrap(room.feed?.messages)
        XCTAssertFalse(room.mayAccept(messages[0]))
        XCTAssertTrue(room.mayAccept(messages[1]))
        transport.on("POST rooms/accept", .json(200, ["ok": true]))
        await room.accept(messages[1])
        XCTAssertEqual(transport.requests("POST rooms/accept").first?.jsonBody["task_id"] as? String, "t1")
        XCTAssertEqual(room.acceptStates["t1"], .accepted)
        XCTAssertFalse(room.mayAccept(messages[1]))
    }

    func testAgentsAreAskedAndAddedOnlyWithTheAdapter() async throws {
        for hasAdapter in [true, false] {
            let transport = QueuedTransport()
            let (_, room) = try await openedRoom(transport, agents: hasAdapter)
            transport.on("POST rooms/get", .json(200, RoomSample.details(agents: [["agent_key": "helper", "name": "Helper"]])))
            _ = await room.step()
            XCTAssertEqual(room.askableAgents.count, hasAdapter ? 1 : 0)
            XCTAssertEqual(room.mayAddAgents, hasAdapter)
            XCTAssertEqual(room.reachesAgents, hasAdapter)
            transport.on("POST rooms/add_agent", .json(200, ["ok": true]))
            await room.add(people: [], agents: ["other"], role: .member)
            XCTAssertEqual(transport.requests("POST rooms/add_agent").count, hasAdapter ? 1 : 0)
            if let agent = room.askableAgents.first {
                room.draft = "please "
                room.mention(agent)
                XCTAssertEqual(room.draft, "please @helper ")
            }
        }
    }

    // MARK: The list

    func testAFullyInvitedGroupAndAPartlyInvitedOne() async throws {
        let transport = QueuedTransport()
        let (store, _) = try await openedRoom(transport)
        transport.on("POST rooms/create", .json(200, ["room": RoomSample.room("r2")]))
        transport.on("POST rooms/add_member", .json(200, ["ok": true]), .json(403, refusal("forbidden")))
        let full = await store.createGroup(name: " Plans ", people: [RoomSample.lan], agents: [])
        XCTAssertEqual(full, .opened(roomID: "r2", isPartial: false))
        XCTAssertEqual(transport.requests("POST rooms/create").first?.jsonBody["name"] as? String, "Plans")
        let partial = await store.createGroup(name: "Plans", people: [RoomSample.lan], agents: [])
        XCTAssertEqual(partial, .opened(roomID: "r2", isPartial: true))
        transport.on("POST rooms/create", .fail(.timedOut))
        let lost = await store.createGroup(name: "Plans", people: [], agents: [])
        guard case .unknown = lost else { return XCTFail("\(String(describing: lost))") }
    }

    func testTheListIsPurgedWhenAccessEnds() async throws {
        let transport = QueuedTransport()
        let (store, room) = try await openedRoom(transport)
        _ = await room.step()
        XCTAssertEqual(store.rooms.map(\.id), ["r1"])
        XCTAssertEqual(store.title(of: store.rooms[0]), "Design")
        transport.on("POST rooms/list", .json(503, refusal("runtime_unavailable")))
        await store.refresh()
        XCTAssertEqual(store.rooms.count, 1)
        XCTAssertNotNil(store.staleFailure)
        transport.on("POST rooms/list", .json(403, refusal("scope_required")))
        await store.refresh()
        XCTAssertTrue(store.rooms.isEmpty)
        XCTAssertNil(store.directory)
        XCTAssertNil(room.feed, "the open room keeps nothing either")
        XCTAssertTrue(store.conversation("r1") === room)
        let delay = await room.step()
        XCTAssertNil(delay)
    }

    func testAChangedAIProcessorIsTakenOverWithoutClosingOpenRooms() async throws {
        let transport = QueuedTransport()
        let (store, room) = try await openedRoom(transport)
        func context(_ name: String) throws -> WorkspaceContext {
            var capabilities = roomCapabilities()
            capabilities = WorkspaceCapabilities(
                contractVersion: capabilities.contractVersion, features: capabilities.features,
                aiProcessor: AIProcessor(name: name))
            return try workspace(transport, capabilities: capabilities)
        }
        XCTAssertTrue(store.adopt(try context("Processor B")))
        XCTAssertEqual(store.context.capabilities.aiProcessor, AIProcessor(name: "Processor B"))
        XCTAssertTrue(store.conversation("r1") === room)
    }

    func testAGroupLeftAndJoinedAgainStartsOver() async throws {
        let transport = QueuedTransport()
        let (store, room) = try await openedRoom(transport, role: "member")
        _ = await room.step()
        transport.on("POST rooms/remove_member", .json(200, ["ok": true]))
        transport.on("POST rooms/list", .json(200, ["rooms": [], "self_user_id": RoomSample.me]))
        await room.leaveRoom()
        XCTAssertTrue(room.hasLeft)
        XCTAssertTrue(store.conversation("r1") === room, "the closing screen keeps what it shows")
        room.leave()
        let again = store.conversation("r1")
        XCTAssertFalse(again === room)
        again.enter()
        _ = await again.step()
        XCTAssertEqual(again.feed?.messages.map(\.id), ["m1", "m2"])
    }

    func testARetryAsksAgainWhenAIAccessWasWithdrawn() async throws {
        let transport = QueuedTransport()
        transport.on("POST rooms/send", .json(503, refusal("runtime_unavailable")))
        let (_, room) = try await openedRoom(transport)
        transport.on("POST rooms/get", .json(200, RoomSample.details(agents: [["agent_key": "helper", "name": "Helper"]])))
        _ = await room.step()
        let consent = ConsentAnswers()
        let workspaceID = "ws1"
        consent.setAllowed(true, workspaceID: workspaceID)
        room.draft = "@helper go"
        XCTAssertFalse(room.needsAIConsent(consent))
        await room.send()
        XCTAssertEqual(room.sendState, .unconfirmed)
        consent.setAllowed(false, workspaceID: workspaceID)
        XCTAssertTrue(room.needsAIConsent(consent))
    }

    func testNothingIsReadWhereRoomsAreNotOn() async throws {
        let transport = QueuedTransport()
        let store = RoomsStore(try workspace(transport, capabilities: roomCapabilities(state: .off)))
        await store.refresh()
        XCTAssertTrue(transport.requests("POST rooms/list").isEmpty)
    }
}

@MainActor
final class RoomDetailsUpdateTests: XCTestCase {
    func testOnlyWhatChangedIsSentAgainstTheVersionThatWasRead() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport, role: "admin")
        _ = await room.step()
        let base = try XCTUnwrap(room.feed?.room)
        transport.on("POST rooms/update", .json(200, ["room": RoomSample.room(role: "admin")]))
        XCTAssertTrue(room.mayEditDetails)

        _ = await room.updateDetails(from: base, name: " Design ", topic: "", visibility: base.visibility)
        XCTAssertEqual(transport.requests("POST rooms/update").count, 0, "nothing differs")

        _ = await room.updateDetails(from: base, name: "Studio", topic: "", visibility: base.visibility)
        let sent = try XCTUnwrap(transport.requests("POST rooms/update").first?.jsonBody)
        XCTAssertEqual(sent as NSDictionary, ["room_id": "r1", "expected_version": 1, "name": "Studio"] as NSDictionary)
        XCTAssertFalse(room.changeFailed)
    }

    func testAChangeMadeMeanwhileIsSaidAsSuch() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport)
        _ = await room.step()
        let base = try XCTUnwrap(room.feed?.room)
        transport.on("POST rooms/update", .json(409, ["error": ["code": "version_conflict", "message": "changed"]]))
        var changed = RoomSample.room()
        changed["version"] = 2
        changed["topic"] = "Theirs"
        var details = RoomSample.details()
        details["room"] = changed
        transport.on("POST rooms/get", .json(200, details))
        var draft = RoomDetailsDraft(base)
        draft.name = "Studio"

        let saved = await room.updateDetails(from: base, name: draft.name, topic: draft.topic, visibility: draft.visibility)
        XCTAssertFalse(saved, "the form stays open")
        XCTAssertTrue(room.changeWasStale)
        XCTAssertFalse(room.changeFailed)
        XCTAssertEqual(room.feed?.room.version, 2, "read again in place")

        draft.rebase(on: try XCTUnwrap(room.feed?.room))
        XCTAssertEqual(draft.name, "Studio", "what was typed stays")
        XCTAssertEqual(draft.topic, "Theirs", "what was not edited follows")
        XCTAssertEqual(draft.base.version, 2)
    }

    func testADirectMessageAndAPlainMemberCannotBeEdited() async throws {
        let transport = QueuedTransport()
        let (_, room) = try await openedRoom(transport, role: "member")
        _ = await room.step()
        let base = try XCTUnwrap(room.feed?.room)
        XCTAssertFalse(room.mayEditDetails)
        _ = await room.updateDetails(from: base, name: "Studio", topic: "", visibility: base.visibility)
        XCTAssertEqual(transport.requests("POST rooms/update").count, 0)
    }
}

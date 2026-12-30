package com.nextlevelbuilder.dewee.screens

import kotlinx.serialization.json.JsonObject

/** Invented rooms for the sample workspace; turned on only for the scenes that are about them. */
class RoomSample(private val sample: SampleWorkspace) {
    val group: String = sample.t("Workshop planning", "Kế hoạch xưởng")
    val person: String = sample.t("Delivery lead", "Trưởng nhóm giao hàng")
    val other: String = sample.t("Order clerk", "Nhân viên đơn hàng")
    val hello: String = sample.t("Can we ship the shelves on Friday?", "Thứ Sáu mình giao kệ được không?")
    val private: String = sample.t("The supplier list is ready for you.", "Danh sách nhà cung cấp đã sẵn sàng cho bạn.")

    private val now = sample.now.toString()

    private fun room(id: String, kind: String, name: String, peer: String? = null) = obj(
        "id" to id,
        "name" to name,
        "topic" to "",
        "visibility" to "private",
        "kind" to kind,
        "status" to "active",
        "role" to "owner",
        "dm_peer_user_id" to peer,
        "last_public_seq" to 2,
        "last_read_public_seq" to 0,
        "policy_epoch" to 1,
        "version" to 1,
        "new_member_history" to "none",
        "returning_member_history" to "last_20",
        "updated_at" to now,
    )

    var rooms: List<JsonObject> = listOf(room(GROUP, "room", group), room(DIRECT, "dm", "", PEER))

    private fun message(number: Int, sender: String, body: String, vararg more: Pair<String, Any?>): JsonObject = obj(
        "id" to "00000000-0000-4000-8000-00000000070$number",
        "room_id" to GROUP,
        "sender_kind" to sender,
        "visibility" to "public",
        "body_md" to body,
        "public_seq" to number,
        "anchor_public_seq" to number,
        "created_at" to now,
    ).with(*more)

    /** Newest first, as the server answers. */
    private val messages: List<JsonObject> = listOf(
        message(3, "agent", private, "visibility" to "addressed_private", "sender_agent_key" to "bookkeeper", "phase" to "completed", "task_id" to TASK),
        message(2, "human", sample.t("Yes, the truck is booked.", "Được, xe đã đặt."), "sender_user_id" to PEER),
        message(1, "human", hello, "sender_user_id" to SampleWorkspace.ME),
    )

    fun serve(server: FakeServer) = with(server) {
        on("POST rooms/directory") {
            Answer.ok(
                obj(
                    "users" to arr(
                        obj("user_id" to SampleWorkspace.ME, "name" to sample.t("Workshop owner", "Chủ xưởng")),
                        obj("user_id" to PEER, "name" to person),
                        obj("user_id" to CLERK, "name" to other),
                    ),
                    "self_user_id" to SampleWorkspace.ME,
                ),
            )
        }
        on("POST rooms/list") { Answer.ok(obj("rooms" to rooms, "self_user_id" to SampleWorkspace.ME)) }
        on("POST rooms/get") {
            Answer.ok(
                obj(
                    "room" to rooms.first(),
                    "members" to arr(
                        obj("user_id" to SampleWorkspace.ME, "role" to "owner", "joined_at" to now),
                        obj("user_id" to PEER, "role" to "member", "joined_at" to now),
                    ),
                    "agents" to arr(obj("agent_key" to "bookkeeper", "name" to sample.bookkeeper)),
                ),
            )
        }
        on("POST rooms/messages") {
            Answer.ok(obj("messages" to messages, "snapshot_cursor" to "live", "policy_epoch" to 1, "last_public_seq" to 2))
        }
        on("POST rooms/sync") { Answer.ok(obj("events" to arr(), "next_cursor" to "live", "has_more" to false, "policy_epoch" to 1)) }
        on("POST rooms/read") { Answer.ok(obj("ok" to true)) }
        on("POST rooms/accept") { Answer.ok(obj("ok" to true)) }
    }

    companion object {
        const val GROUP = "00000000-0000-4000-8000-000000000601"
        const val DIRECT = "00000000-0000-4000-8000-000000000602"
        const val TASK = "00000000-0000-4000-8000-000000000603"
        const val PEER = "usr_demo_0002"
        const val CLERK = "usr_demo_0003"
    }
}

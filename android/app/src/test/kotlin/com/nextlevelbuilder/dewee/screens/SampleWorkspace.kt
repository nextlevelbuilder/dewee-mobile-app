package com.nextlevelbuilder.dewee.screens

import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive

/**
 * An invented workspace with plausible work in it, in the language of the app under test. It holds
 * no person's name, no customer and no real address. What a test changes here the server answers
 * from then on, and a write changes it the way the real server would.
 */
class SampleWorkspace(private val vietnamese: Boolean) {
    val now: Instant = Instant.now().truncatedTo(ChronoUnit.SECONDS)

    fun t(en: String, vi: String): String = if (vietnamese) vi else en

    private fun at(ago: Duration): String = now.minus(ago).toString()

    private fun minutes(count: Long): Duration = Duration.ofMinutes(count)

    private fun hours(count: Long): Duration = Duration.ofHours(count)

    private fun days(count: Long): Duration = Duration.ofDays(count)

    val home: String = t("Harbor Woodworks", "Xưởng mộc Bến Cảng")
    val other: String = t("Night Market stall", "Gian hàng Chợ Đêm")
    val bookkeeper: String = t("Bookkeeper", "Kế toán")

    var workspaces: List<JsonObject> = listOf(
        workspace(HOME, home, "owner"),
        workspace(OTHER, other, "member"),
    )

    fun workspace(id: String, name: String, role: String, status: String = "active"): JsonObject =
        obj("id" to id, "name" to name, "role" to role, "status" to status)

    /** Whether `/meta` says this server lets a phone hold the rooms scope. */
    var collabMobile = false

    /** Feature states by group; a group left out is one the server does not know. */
    var features: Map<String, JsonObject> = mapOf(
        "chat" to on("attachments", "run_status"),
        "work" to on("task_stop", "teams"),
        "usage" to on(),
        "knowledge" to on(),
        "activity" to on(),
        "connectors" to on(),
        "devices" to on(),
        "search" to on(),
        "agents" to on(),
        "sources" to on("google"),
        "actions" to on(),
        "devbox" to on(),
        "devbox_control" to on(),
    )

    fun on(vararg children: String): JsonObject =
        obj("state" to "on", "children" to JsonObject(children.associateWith { obj("state" to "on") }))

    fun state(state: String): JsonObject =
        obj("state" to state, "reason" to if (state == "off") "client_unavailable" else state)

    val chat = "agent:super-agent:app:direct:usr_demo_0001-a1"

    val titles: List<String> = listOf(
        t("Weekly sales report", "Báo cáo doanh thu tuần"),
        t("Reply to the furniture fair about our booth size and the delivery times", "Trả lời hội chợ nội thất về kích thước gian hàng và giờ giao hàng"),
        "",
        t("Compare two timber suppliers", "So sánh hai nhà cung cấp gỗ"),
    )

    var sessions: List<JsonObject> = listOf(
        session(chat, titles[0], minutes(4)),
        session("$chat-2", titles[1], hours(3), "order-desk"),
        session("$chat-3", titles[2], days(1)),
        session("$chat-4", titles[3], days(12), "bookkeeper"),
    )

    private fun session(key: String, title: String, ago: Duration, agent: String = "super-agent"): JsonObject = obj(
        "key" to key,
        "agent_key" to agent,
        "title" to title,
        "updated_at" to at(ago),
        "message_count" to 4,
    )

    /** The setup cards of the first chat; none unless a test adds one. */
    var actions: List<JsonObject> = emptyList()

    fun choiceCard(status: String = "pending", owed: Boolean = false): JsonObject = card(
        "choice_request",
        status,
        t("Which tone should replies to customers use?", "Trả lời khách hàng nên dùng giọng nào?"),
        obj(
            "options" to arr(
                obj("id" to "friendly", "label" to t("Friendly", "Thân thiện")),
                obj("id" to "formal", "label" to t("Formal", "Trang trọng"), "description" to t("For business customers", "Cho khách doanh nghiệp")),
            ),
            "allow_free_text" to true,
        ),
    ).with("continuation_owed" to owed, "result" to if (status == "resolved") obj("selected" to arr("friendly")) else null)

    fun commandCard(): JsonObject = card(
        "command_preview",
        "pending",
        t("Allow this command?", "Cho phép chạy lệnh này?"),
        obj("command" to arr("python3", "tools/export_orders.py", "--week", "51", "--output", "orders week 51.xlsx"), "description" to t("Copies the report to the shared drive.", "Chép báo cáo vào ổ đĩa chung.")),
    )

    fun secretCard(): JsonObject = card("secret_request", "pending", t("Connect the accounting system", "Kết nối phần mềm kế toán"), obj())

    private fun card(kind: String, status: String, title: String, payload: JsonObject): JsonObject = obj(
        "schema" to "dewee.ui-action.v1",
        "id" to ACTION,
        "kind" to kind,
        "status" to status,
        "title" to title,
        "payload" to payload,
        "created_at" to at(minutes(3)),
        "expires_at" to now.plus(hours(1)).toString(),
        "session_key" to chat,
        "attempt_count" to 0,
    )

    /** The sessions the server says are replying right now. */
    var running: Set<String> = emptySet()

    val answer: String = t(
        """
        ## Week 51 in short

        Sales rose **12%** over the week before. Two things stand out:

        1. Oak shelves sold out on Thursday.
        2. Three orders are *late* because the varnish arrived a day later than planned.

        | Product | Sold | Change |
        | --- | ---: | ---: |
        | Oak shelf | 42 | +18% |
        | Side table | 17 | −4% |

        > [!WARNING]
        > Friday's figures are not final yet.

        ```sql
        SELECT product, SUM(quantity) AS sold, SUM(quantity * unit_price) AS revenue FROM orders WHERE week = 51 GROUP BY product;
        ```

        The full list is in the [order sheet](https://sheets.example.com/orders).
        """,
        """
        ## Tóm tắt tuần 51

        Doanh thu tăng **12%** so với tuần trước. Có hai điểm đáng chú ý:

        1. Kệ gỗ sồi đã bán hết vào thứ Năm.
        2. Ba đơn hàng bị *trễ* vì sơn về muộn hơn kế hoạch một ngày.

        | Sản phẩm | Đã bán | Thay đổi |
        | --- | ---: | ---: |
        | Kệ gỗ sồi | 42 | +18% |
        | Bàn góc | 17 | −4% |

        > [!WARNING]
        > Số liệu ngày thứ Sáu chưa phải số cuối cùng.

        ```sql
        SELECT product, SUM(quantity) AS sold, SUM(quantity * unit_price) AS revenue FROM orders WHERE week = 51 GROUP BY product;
        ```

        Danh sách đầy đủ nằm trong [bảng đơn hàng](https://sheets.example.com/orders).
        """,
    ).trimIndent()

    val lastWordsOfAnswer: String = t("The full list is in the", "Danh sách đầy đủ nằm trong")

    val reportFile: String = t("Sales report week 51.pdf", "Báo cáo doanh thu tuần 51.pdf")

    var messages: List<JsonObject> = listOf(
        obj(
            "id" to "m0",
            "role" to "user",
            "content" to t("Summarise last week's sales from this file.", "Tóm tắt doanh thu tuần trước từ tệp này."),
            "created_at" to at(minutes(6)),
            "attachments" to arr(
                obj(
                    "filename" to t("Orders week 51.csv", "Đơn hàng tuần 51.csv"),
                    "mime_type" to "text/csv",
                    "kind" to "document",
                    "size" to 48_200,
                ),
            ),
        ),
        obj(
            "id" to "m1",
            "role" to "assistant",
            "content" to answer,
            "created_at" to at(minutes(5)),
            "media_refs" to arr(
                obj(
                    "path" to "/v1/files/~ref/demo-sealed-reference/report.pdf",
                    "filename" to reportFile,
                    "mime_type" to "application/pdf",
                    "kind" to "document",
                ),
            ),
        ),
    )

    val agents: JsonObject = obj(
        "super_agent_key" to "super-agent",
        "agents" to arr(
            agent("super-agent", SUPER_AGENT_ID, "Super Agent", true),
            agent("bookkeeper", BOOKKEEPER_ID, bookkeeper, false),
            agent("order-desk", uuid(3), t("Order desk", "Chăm sóc đơn hàng"), false),
        ),
    )

    private fun agent(key: String, id: String, name: String, isSuper: Boolean): JsonObject = obj(
        "key" to key,
        "id" to id,
        "name" to name,
        "status" to "active",
        "model" to "sample-model",
        "provider" to "sample-provider",
        "is_super" to isSuper,
    )

    val exportSummary: String = t("Export the orders of week 51 and copy them to the shared drive", "Xuất đơn hàng tuần 51 và chép vào ổ đĩa chung")
    val publishSummary: String = t("Publish the catalogue package", "Phát hành gói danh mục sản phẩm")
    val noticeSummary: String = t("Send the delay notice to three customers", "Gửi thông báo giao trễ cho ba khách hàng")
    val questionSummary: String = t("Which delivery day should I offer the fair?", "Tôi nên đề xuất ngày giao hàng nào cho hội chợ?")
    val runningTask: String = t("Prepare the weekly sales report", "Chuẩn bị báo cáo doanh thu tuần")
    val teamTask: String = t("Review the draft", "Duyệt bản nháp")
    val searchWord: String = t("report", "báo cáo")
    val upload: JsonObject = obj("path" to "uploads/demo-1", "filename" to t("Price list.pdf", "Bảng giá.pdf"), "mime_type" to "application/pdf")

    val command: String = "python3 tools/export_orders.py --week 51 --format xlsx --output \"/workspace/reports/orders-week-51.xlsx\" " +
        "&& rclone copy /workspace/reports/orders-week-51.xlsx shared-drive:reports/2026/ --checksum"

    var approvals: List<JsonObject> = listOf(
        approval("apr_demo_0001"),
        approval("apr_demo_0002").with(
            "command" to "npm publish --access public",
            "command_summary" to publishSummary,
            "approve_allowed" to false,
            "approve_blocked_reason" to "requester_cannot_decide",
            "requester_user_id" to ME,
            "expires_at" to now.epochSecond + 7_000,
        ),
    )

    fun approval(id: String): JsonObject = obj(
        "id" to id,
        "external_id" to "ext_$id",
        "approval_type" to "exec_shell",
        "agent_id" to BOOKKEEPER_ID,
        "session_key" to chat,
        "requester_user_id" to "usr_demo_0002",
        "command_summary" to exportSummary,
        "command" to command,
        "command_hash" to HASH,
        "risk_class" to "shell_exec",
        "working_directory" to "/workspace",
        "matched_rule" to t("Commands that send files outside the workspace", "Lệnh gửi tệp ra ngoài không gian làm việc"),
        "request_reason" to t("The weekly report needs the final order list.", "Báo cáo tuần cần danh sách đơn hàng cuối cùng."),
        "expected_effects" to t("Writes one file and uploads a copy of it.", "Ghi một tệp và tải lên một bản sao của tệp đó."),
        "status" to "pending",
        "display_state" to "needs_human",
        "resolver_user_id" to "",
        "decision_reason" to "",
        "execution_outcome" to "",
        "created_at" to now.epochSecond - 180,
        "updated_at" to now.epochSecond - 180,
        "resolved_at" to 0,
        "executed_at" to 0,
        "expires_at" to now.epochSecond + 3_400,
        "expired" to false,
        "actionable" to true,
        "approve_allowed" to true,
        "evidence" to obj(),
    )

    fun expired(approval: JsonObject): JsonObject = approval.with(
        "status" to "expired",
        "display_state" to "expired",
        "expired" to true,
        "actionable" to false,
        "approve_allowed" to false,
        "expires_at" to now.epochSecond - 60,
    )

    fun decided(approval: JsonObject, status: String, reason: String = ""): JsonObject = approval.with(
        "status" to status,
        "display_state" to status,
        "actionable" to false,
        "approve_allowed" to false,
        "resolver_user_id" to ME,
        "decision_reason" to reason,
        "resolved_at" to now.epochSecond,
        "updated_at" to now.epochSecond,
    )

    /** Another person denies the first request just before this one's decision arrives. */
    fun decideElsewhere(server: FakeServer) {
        val id = approvals.first().getValue("id").jsonPrimitive.content
        server.on("POST approvals/$id/approve") {
            approvals = approvals.mapIndexed { index, approval -> if (index == 0) decided(approval, "denied").with("resolver_user_id" to "usr_demo_0003") else approval }
            Answer.Body(
                409,
                obj(
                    "error" to obj("code" to "approval_conflict", "message" to "Refused by the test server.", "details" to obj("reason" to "already_decided")),
                    "approval" to approvals.first(),
                ),
            )
        }
    }

    var cases: List<JsonObject> = listOf(
        case(uuid(11)).with(
            "kind" to "consultation",
            "action_kind" to "question",
            "action_summary" to questionSummary,
            "action_facts" to arr(),
            "risk" to "",
        ),
        case(uuid(12)),
    )

    private fun case(id: String): JsonObject = obj(
        "id" to id,
        "code" to "CASE-0012",
        "kind" to "approval",
        "state" to "pending",
        "agent_id" to uuid(3),
        "agent_key" to "order-desk",
        "agent_name" to t("Order desk", "Chăm sóc đơn hàng"),
        "action_kind" to "message.send",
        "action_hash" to HASH,
        "action_summary" to noticeSummary,
        "action_facts" to arr(
            obj("label" to t("Channel", "Kênh"), "value" to t("Shop inbox", "Hộp thư cửa hàng"), "withheld" to false),
            obj("label" to t("Message", "Tin nhắn"), "value" to t("Your order leaves one day later than planned.", "Đơn hàng của bạn được giao trễ một ngày so với dự kiến."), "withheld" to false),
        ),
        "risk" to "medium",
        "deadline" to now.plus(hours(5)).toString(),
        "decision" to "",
        "decided_by" to "",
        "decided_at" to "",
        "delivery" to obj("status" to "delivered", "reason" to ""),
        "can_decide" to true,
        "can_ask_more" to true,
        "trace_id" to "",
        "created_at" to at(minutes(25)),
        "updated_at" to at(minutes(25)),
        "command_execution" to null,
        "requester_user_id" to ME,
        "run_id" to RUN,
        "grant_expires_at" to "",
        "response" to "",
        "execution_result" to "",
        "executed_at" to "",
        "closed_reason" to "",
        "closed_at" to "",
    )

    var tasks: List<JsonObject> = listOf(
        task(RUNNING_TASK, runningTask, "running", 40, minutes(2))
            .with("progress_step" to t("Reading the order list", "Đang đọc danh sách đơn hàng"), "session_key" to chat, "run_id" to RUN),
        task(uuid(22), t("Send payment reminders", "Gửi nhắc thanh toán"), "needs_human", 70, minutes(18)),
        task(uuid(23), t("Translate the product catalogue into English and check every measurement against the drawings", "Dịch danh mục sản phẩm sang tiếng Anh và đối chiếu từng kích thước với bản vẽ"), "completed", 100, hours(5)),
        task(uuid(24), t("Back up the drawings", "Sao lưu bản vẽ"), "failed", 10, days(2)),
    )

    private fun task(id: String, subject: String, state: String, percent: Int, ago: Duration): JsonObject = obj(
        "id" to id,
        "subject" to subject,
        "status" to state,
        "display_state" to state,
        "agent_key" to "bookkeeper",
        "progress_percent" to percent,
        "created_at" to at(ago.plusMinutes(9)),
        "updated_at" to at(ago),
    )

    var timeline: JsonObject = obj(
        "run_id" to RUN,
        "items" to arr(
            step(1, "run.status", "started", null, null, 9),
            step(2, "tool.call", "running", t("Read the order sheet", "Đọc bảng đơn hàng"), "read_file", 8),
            step(3, "tool.result", "completed", null, "read_file", 7),
            step(4, "tool.call", "running", t("Open last year's archive", "Mở kho lưu trữ năm trước"), "read_file", 6),
            step(5, "tool.result", "failed", null, "read_file", 5),
            step(6, "tool.call", "running", t("Work out the totals by product", "Tính tổng theo từng sản phẩm"), "run_query", 2),
        ),
        "has_more" to false,
    )

    private fun step(seq: Int, type: String, status: String, title: String?, tool: String?, ago: Long): JsonObject = obj(
        *listOfNotNull(
            "id" to "evt_demo_$seq",
            "seq" to seq,
            "type" to type,
            "status" to status,
            title?.let { "title" to it },
            tool?.let { "tool_name" to it },
            "created_at" to at(minutes(ago)),
        ).toTypedArray(),
    )

    val teams: JsonObject = obj(
        "teams" to arr(
            obj(
                "id" to TEAM,
                "name" to t("Report team", "Đội báo cáo"),
                "description" to "",
                "status" to "active",
                "lead_agent_key" to "bookkeeper",
                "member_count" to 3,
                "updated_at" to at(hours(1)),
            ),
        ),
    )

    val teamTasks: JsonObject = obj(
        "tasks" to arr(
            obj(
                "id" to uuid(41),
                "number" to 1,
                "identifier" to "T-1",
                "subject" to teamTask,
                "description" to t("Check the totals.", "Kiểm tra các tổng số."),
                "status" to "in_review",
                "priority" to 1,
                "owner_agent_key" to "bookkeeper",
                "result" to t("Draft ready", "Bản nháp đã xong"),
                "progress_percent" to 90,
                "comment_count" to 0,
                "attachment_count" to 0,
                "created_at" to at(hours(6)),
                "updated_at" to at(hours(1)),
            ),
        ),
    )

    val usage: JsonObject = run {
        val counts = listOf(
            "input_tokens" to 1_284_300,
            "output_tokens" to 212_900,
            "cache_read_tokens" to 0,
            "cache_create_tokens" to 0,
            "request_count" to 418,
            "llm_call_count" to 655,
            "tool_call_count" to 240,
            "error_count" to 3,
            "avg_duration_ms" to 2_400,
        )
        obj(
            "from" to at(days(20)),
            "to" to at(Duration.ZERO),
            "currency" to "USD",
            "cost_provenance" to obj("status" to "estimated", "currency" to "USD"),
            "breakdown_group_by" to "agent",
            "data_through" to at(hours(1)),
            "total_input_tokens" to 1_284_300,
            "total_output_tokens" to 212_900,
            "total_cache_read_tokens" to 0,
            "total_cache_create_tokens" to 0,
            "total_thinking_tokens" to 0,
            "total_cost" to 18.42,
            "total_requests" to 418,
            "total_llm_calls" to 655,
            "total_tool_calls" to 240,
            "total_errors" to 3,
            "avg_duration_ms" to 2_400,
            "avg_ttft_ms" to 600,
            "ttft_count" to 418,
            "series" to arr(),
            "breakdown" to arr(
                obj(*counts.toTypedArray(), "key" to "super-agent", "total_cost" to 11.7),
                obj(*counts.toTypedArray(), "key" to "bookkeeper", "total_cost" to 6.12),
                obj(*counts.toTypedArray(), "key" to "", "total_cost" to 0.6),
            ),
        )
    }

    private val today = now.atOffset(ZoneOffset.UTC).truncatedTo(ChronoUnit.DAYS)
    private val tomorrow = today.plusDays(1).toInstant()
    private val nextMonth = today.withDayOfMonth(1).plusMonths(1).toInstant()

    val caps: JsonObject = obj(
        "policies" to arr(cap(uuid(61), "day", maxTokens = 2_000_000, maxMicros = null), cap(uuid(63), "month", maxTokens = null, maxMicros = 50_000_000)),
        "utilization" to arr(utilization(uuid(61), 1_497_200, 4_100_000, tomorrow), utilization(uuid(63), 0, 18_420_000, nextMonth)),
    )

    private fun cap(id: String, window: String, maxTokens: Long?, maxMicros: Long?): JsonObject = obj(
        "id" to id,
        "agent_id" to null,
        "provider_id" to null,
        "provider_type" to null,
        "model_id" to null,
        "run_origin" to null,
        "window" to window,
        "max_tokens" to maxTokens,
        "max_cost_micros" to maxMicros,
        "source" to "workspace",
        "enabled" to true,
        "priority" to 0,
        "created_at" to at(days(40)),
        "updated_at" to at(days(40)),
    )

    private fun utilization(id: String, tokens: Long, micros: Long, end: Instant): JsonObject = obj(
        "policy_id" to id,
        "window_start" to at(hours(8)),
        "window_end" to end.toString(),
        "used_tokens" to tokens,
        "reserved_tokens" to 0,
        "used_cost_micros" to micros,
        "reserved_cost_micros" to 0,
    )

    val quota: JsonObject = obj(
        "enabled" to true,
        "requests_today" to 24,
        "input_tokens_today" to 61_000,
        "output_tokens_today" to 9_800,
        "cost_today" to 0.91,
        "unique_users_today" to 1,
        "entries" to arr(
            obj(
                "ref" to uuid(62),
                "hour" to obj("used" to 3, "limit" to 20),
                "day" to obj("used" to 24, "limit" to 100),
                "week" to obj("used" to 96, "limit" to 500),
            ),
        ),
    )

    val buildBox: String = t("Report builder", "Máy dựng báo cáo")
    val designBox: String = t("Drawing workshop", "Máy xử lý bản vẽ")

    var devBoxes: List<JsonObject> = listOf(
        devBox(uuid(93), buildBox, "ready", "medium"),
        devBox(uuid(94), designBox, "sleeping", "large"),
    )

    private fun devBox(id: String, name: String, state: String, preset: String): JsonObject =
        obj("id" to id, "name" to name, "state" to state, "preset" to preset, "revision" to "demo-revision", "can_control" to true)

    private val devBoxTasks: JsonObject = obj(
        "tasks" to arr(
            obj(
                "id" to uuid(95),
                "runtime" to "codex",
                "state" to "running",
                "created_at" to at(minutes(9)),
                "started_at" to at(minutes(8)),
                "finished_at" to null,
            ),
            obj(
                "id" to uuid(96),
                "runtime" to "claude",
                "state" to "succeeded",
                "created_at" to at(hours(5)),
                "started_at" to at(hours(5)),
                "finished_at" to at(hours(4)),
            ),
        ),
    )

    val browser: String = t("Office browser", "Trình duyệt văn phòng")

    var devices: List<JsonObject> = listOf(
        device("browser", BROWSER, browser, "online", at(Duration.ZERO)),
        device("desktop", uuid(82), t("Workshop computer", "Máy tính ở xưởng"), "offline", at(days(3))),
    )

    private fun device(kind: String, id: String, name: String, state: String, seen: String): JsonObject =
        obj("kind" to kind, "id" to id, "name" to name, "platform" to "linux", "broker_version" to null, "last_seen_at" to seen, "state" to state)

    var grants: List<JsonObject> = listOf(
        obj(
            "kind" to "browser",
            "id" to GRANT,
            "device_id" to BROWSER,
            "scope_summary" to "Read one shared tab on reports.example.com",
            "expires_at" to now.plus(hours(20)).toString(),
            "state" to "active",
            "agents" to arr(obj("id" to BOOKKEEPER_ID, "name" to bookkeeper)),
            "access" to "read",
            "sites" to arr("reports.example.com"),
            "tab_only" to true,
        ),
    )

    fun found(query: String): JsonObject = obj(
        "sections" to arr(
            section(
                "knowledge",
                obj(
                    "id" to uuid(71),
                    "kind" to "knowledge",
                    "title" to segments(t("Weekly ", "Mẫu "), query, t(" template", " tuần")),
                    "snippet" to segments(t("How the numbers are put together, and who checks them.", "Cách tổng hợp số liệu và ai là người kiểm tra."), null, ""),
                    "updated_at" to at(days(6)),
                    "open" to obj("path" to "reports/weekly.md", "scope" to "workspace", "doc_type" to "note"),
                ),
            ),
            section(
                "tasks",
                obj(
                    "id" to RUNNING_TASK,
                    "kind" to "task",
                    "title" to segments(t("Prepare the weekly sales ", "Chuẩn bị "), query, t("", " doanh thu tuần")),
                    "updated_at" to at(minutes(2)),
                    "open" to obj(),
                ),
            ),
            obj("scope" to "team_tasks", "status" to "ok", "total" to 0, "total_capped" to false, "results" to arr()),
            obj("scope" to "agents", "status" to "forbidden", "total" to 0, "total_capped" to false, "results" to arr()),
        ),
    )

    private fun section(scope: String, hit: JsonObject): JsonObject =
        obj("scope" to scope, "status" to "ok", "total" to 1, "total_capped" to false, "results" to arr(hit))

    private fun segments(before: String, match: String?, after: String) = arr(
        listOf(before to false, match.orEmpty() to true, after to false)
            .filter { it.first.isNotEmpty() }
            .map { (text, isMatch) -> obj("text" to text, "match" to isMatch) },
    )

    val guide: String = t("How we pack fragile furniture", "Cách đóng gói đồ gỗ dễ vỡ")

    var documents: List<JsonObject> = listOf(
        document(72, guide, t("Corner guards first, then two layers of cardboard.", "Bọc góc trước, sau đó quấn hai lớp bìa cứng."), days(6)),
        document(73, t("Weekly report template", "Mẫu báo cáo tuần"), "", days(9)),
    )

    private fun document(number: Int, title: String, summary: String, ago: Duration): JsonObject = obj(
        "id" to uuid(number),
        "title" to title,
        "path" to "handbook/document-$number.md",
        "doc_type" to "note",
        "scope" to "workspace",
        "summary" to summary,
        "created_at" to at(days(60)),
        "updated_at" to at(ago),
    )

    val documentText: String = t(
        "## Before you start\n\n- Check that every joint is dry.\n- Take a photo of each side.\n\n## Packing\n\n1. Put guards on all corners.\n2. Wrap two layers of cardboard.\n3. Write **Fragile** on three sides.",
        "## Trước khi bắt đầu\n\n- Kiểm tra mọi mối ghép đã khô.\n- Chụp ảnh từng mặt.\n\n## Đóng gói\n\n1. Bọc tất cả các góc.\n2. Quấn hai lớp bìa cứng.\n3. Ghi **Dễ vỡ** ở ba mặt.",
    )

    val connector: String = t("Order sheets", "Bảng đơn hàng")

    private val connectors: List<JsonObject> = listOf(
        connector("mcp_${uuid(75)}", "mcp", connector, "http", "connected"),
        connector("channel_${uuid(76)}", "channel", t("Shop inbox", "Hộp thư cửa hàng"), "email", "enabled"),
        connector("mcp_${uuid(77)}", "mcp", t("Delivery calendar", "Lịch giao hàng"), "http", "reauthorization_required")
            .with("needs_reconnect" to true, "last_error_code" to "token_expired"),
        connector("mcp_${uuid(78)}", "mcp", t("Drawing archive", "Kho bản vẽ"), "http", "a_status_from_the_future"),
    )

    private fun connector(id: String, kind: String, name: String, transport: String, status: String): JsonObject =
        obj("id" to id, "kind" to kind, "name" to name, "transport" to transport, "enabled" to true, "status" to status, "needs_reconnect" to false, "last_error_code" to null)

    val skill: String = t("Weekly report", "Báo cáo tuần")
    val calendar: String = t("Workshop deliveries", "Lịch giao hàng của xưởng")
    val delivery: String = t("Deliver oak shelves", "Giao kệ gỗ sồi")
    val stockSheet: String = t("Timber stock", "Tồn kho gỗ")
    val timber: String = t("Oak boards", "Ván gỗ sồi")
    val supplier: String = t("Northern timber yard", "Bãi gỗ phía Bắc")
    val accountEmail: String = "owner@example.com"

    /** `connected`, `pending_confirmation` and the other states of the person's Google connection; null for none. */
    var googleStatus: String? = "connected"

    fun google(): JsonObject = obj(
        "connections" to arr(
            *listOfNotNull(googleStatus?.let { obj("scope" to "personal", "status" to it, "google_email" to accountEmail, "products" to arr("calendar", "sheets")) })
                .toTypedArray(),
        ),
        "enabled_products" to arr("calendar", "sheets"),
        "connectable_products" to arr("calendar", "sheets"),
        "handoff_available" to true,
        "picker_available" to true,
    )

    private fun FakeServer.serveAdmin() {
        on("POST agents") { Answer.ok(obj("ok" to true, "agentId" to uuid(4), "name" to it.text("name"))) }
        on("POST agents/bookkeeper/tools") {
            if (it.json()["validate_only"] != null) {
                Answer.ok(
                    obj(
                        "validateOnly" to true,
                        "agentId" to BOOKKEEPER_ID,
                        "version" to "v1",
                        "changed" to false,
                        "current" to obj("profile" to "coding", "allow" to arr(), "deny" to arr("group:web"), "also_allow" to arr()),
                    ),
                )
            } else {
                Answer.ok(obj("ok" to true, "agentId" to BOOKKEEPER_ID, "changed" to true))
            }
        }
        on("POST agents/bookkeeper/oversight") { Answer.ok(obj("agent_key" to "bookkeeper", "set" to true, "hash" to HASH)) }
        connectors.forEach { row ->
            val id = row.getValue("id").jsonPrimitive.content
            on("GET connectors/$id") { Answer.ok(obj("connector" to row, "tools_reported" to false)) }
            on("POST connectors/$id/reconnect") {
                Answer.ok(obj("handoff_url" to "https://console.example.com/connectors/reconnect", "expires_at" to now.plus(minutes(10)).toString()))
            }
        }
        on("GET installed") {
            Answer.ok(obj("items" to arr(obj("name" to skill, "version" to "1.2.0", "source" to "workspace", "status" to "active"))))
        }
        on("GET connectors/google") { Answer.ok(google()) }
        on("POST connectors/google/connect") {
            googleStatus = "pending_authorization"
            Answer.ok(
                obj(
                    "authorization_url" to "https://accounts.google.com/o/oauth2/v2/auth?state=sample",
                    "scope" to "personal",
                    "products" to arr("calendar", "sheets"),
                    "expires_at" to now.plus(minutes(10)).toString(),
                ),
            )
        }
        on("DELETE connectors/google") {
            googleStatus = null
            Answer.ok(obj("disconnected" to true))
        }
        on("POST connectors/google/sheets/pick") {
            Answer.ok(
                obj(
                    "pick_id" to uuid(91),
                    "picker_url" to "https://gateway.example.com/v1/integrations/google/picker#sample",
                    "expires_at" to now.plus(minutes(10)).toString(),
                ),
            )
        }
        on("GET connectors/google/sheets/pick/${uuid(91)}") { Answer.ok(obj("status" to "completed", "binding_id" to uuid(93))) }
        on("GET sources/bindings") {
            Answer.ok(
                obj(
                    "bindings" to arr(
                        binding(uuid(92), "deliveries", "calendar", "workspace", calendar),
                        binding(uuid(93), "stock", "table", "personal", stockSheet),
                    ),
                ),
            )
        }
        on("GET sources/events") {
            Answer.ok(
                obj(
                    "source" to obj("name" to "deliveries"),
                    "snapshot_at" to now.toString(),
                    "from" to now.toString(),
                    "to" to now.plus(days(30)).toString(),
                    "events" to arr(
                        obj("title" to delivery, "start" to now.plus(days(2)).toString(), "end" to now.plus(days(2)).plus(hours(1)).toString(), "all_day" to false, "attendees_count" to 2),
                    ),
                    "truncated" to false,
                ),
            )
        }
        on("GET sources/rows") {
            val product = t("Product", "Sản phẩm")
            val left = t("Left", "Còn lại")
            Answer.ok(
                obj(
                    "source" to obj("name" to "stock"),
                    "snapshot_at" to now.toString(),
                    "range" to "A1:B3",
                    "columns" to arr(obj("name" to product, "type" to "string"), obj("name" to left, "type" to "number")),
                    "rows" to arr(obj(product to timber, left to 42)),
                    "total_rows" to 1,
                    "offset" to 0,
                    "limit" to 100,
                ),
            )
        }
        on("GET activity") {
            Answer.ok(
                obj(
                    "rows" to arr(
                        activity("agent.run", "succeeded", uuid(94), minutes(5)),
                        activity("message.send", "denied", null, hours(2)),
                    ),
                    "next_cursor" to null,
                ),
            )
        }
        on("GET traces/${uuid(94)}") {
            Answer.ok(
                obj(
                    "trace" to obj(
                        "id" to uuid(94),
                        "name" to runningTask,
                        "status" to "completed",
                        "started_at" to at(minutes(5)),
                        "duration_ms" to 4_200,
                        "cost" to 0.04,
                        "tokens" to obj("input" to 12_400, "output" to 900),
                        "spans" to arr(
                            span("s1", null, "agent", bookkeeper, 4_200),
                            span("s2", "s1", "tool_call", "read_file", 320),
                        ),
                    ),
                ),
            )
        }
        on("GET knowledge/entities") {
            Answer.ok(
                obj(
                    "entities" to arr(
                        obj("id" to uuid(95), "name" to supplier, "entity_type" to "supplier", "description" to t("Delivers oak every second week.", "Giao gỗ sồi hai tuần một lần.")),
                    ),
                ),
            )
        }
    }

    private fun binding(id: String, name: String, kind: String, scope: String, title: String): JsonObject =
        obj("id" to id, "name" to name, "source" to "google", "kind" to kind, "scope" to scope, "title" to title, "owned" to true)

    private fun activity(action: String, outcome: String, trace: String?, ago: Duration): JsonObject = obj(
        *listOfNotNull(
            "at" to at(ago),
            "action" to action,
            "outcome" to outcome,
            "target" to obj("type" to "agent"),
            "actor_chain" to arr(obj("kind" to "agent", "name" to bookkeeper)),
            trace?.let { "trace_ref" to it },
        ).toTypedArray(),
    )

    private fun span(id: String, parent: String?, type: String, name: String, millis: Int): JsonObject = obj(
        *listOfNotNull(
            "id" to id,
            parent?.let { "parent_id" to it },
            "type" to type,
            "name" to name,
            "status" to "completed",
            "started_at" to at(minutes(5)),
            "duration_ms" to millis,
        ).toTypedArray(),
    )

    val feature: String = t("Agents may search the web", "Agent được tìm kiếm trên web")

    var flags: List<JsonObject> = listOf(
        flag("web_search", feature, isOn = true),
        flag("shared_browser", t("Agents may use a shared browser tab", "Agent được dùng tab trình duyệt được chia sẻ"), isOn = false)
            .with("system_effective" to false, "capped_by_system" to true),
    )

    private fun flag(id: String, description: String, isOn: Boolean): JsonObject = obj(
        "id" to id,
        "group" to t("Agent tools", "Công cụ của agent"),
        "scope" to "tenant",
        "description" to description,
        "risk_note" to t("Search words leave the workspace.", "Từ khóa tìm kiếm được gửi ra ngoài không gian làm việc."),
        "effective" to isOn,
        "override" to null,
        "source" to "system",
        "killed" to false,
        "system_effective" to isOn,
        "capped_by_system" to false,
        "parents" to arr(),
        "blocked_by" to arr(),
    )

    var deletion: JsonObject = obj(
        "grace_days" to 30,
        "pending" to null,
        "blocked" to false,
        "confirm_workspace_ids" to arr(HOME),
        "step_up_methods" to arr("email_code", "password"),
        "workspaces" to arr(
            leaving(HOME, home, "owner", 4, "close"),
            leaving(OTHER, other, "member", 6, "leave"),
        ),
        "retention" to obj("sign_out" to "", "account_data" to "", "closed_workspaces" to "", "audit_and_billing_records" to ""),
    )

    fun blockedDeletion(): JsonObject = deletion.with(
        "blocked" to true,
        "confirm_workspace_ids" to arr(),
        "workspaces" to arr(leaving(HOME, home, "owner", 4, "blocked_transfer_ownership")),
    )

    private fun leaving(id: String, name: String, role: String, members: Int, outcome: String): JsonObject = obj(
        "id" to id,
        "name" to name,
        "role" to role,
        "member_count" to members,
        "other_owner_count" to 0,
        "subscription_status" to null,
        "outcome" to outcome,
    )

    var automationsPaused = false

    private fun automations(): JsonObject = obj(
        "active" to automationsPaused,
        "paused_at" to if (automationsPaused) at(minutes(2)) else null,
        "partial_failure" to false,
        "can_manage" to true,
        "coverage" to arr("cron", "proactive"),
        "totals" to obj("paused" to if (automationsPaused) 3 else 0, "failed" to 0, "restored" to 0, "skipped_modified" to 0, "restore_failed" to 0),
        "categories" to obj(
            "cron" to obj("running" to if (automationsPaused) 0 else 2, "paused" to if (automationsPaused) 2 else 0, "cancelled" to 0),
            "proactive" to obj("running" to if (automationsPaused) 0 else 1, "paused" to if (automationsPaused) 1 else 0, "cancelled" to 0),
        ),
        "running" to if (automationsPaused) 0 else 3,
        "spend" to obj("today_usd" to 1.25, "daily_cap_usd" to 10, "cap_known" to true, "budget_paused" to false),
    )
    val rooms: RoomSample by lazy { RoomSample(this) }

    /** Puts the whole workspace behind [server]. */
    fun serve(server: FakeServer) = with(server) {
        on("GET meta") {
            Answer.ok(
                obj(
                    "contract_version" to "2026-12-03",
                    "sign_in" to obj("authorize_path" to "/oauth/client/authorize"),
                    "supports" to obj(
                        "session_run_status" to true,
                        "runs_continue_after_disconnect" to true,
                        "chat_attachments" to true,
                        "chat_files" to true,
                        "workspace_search" to true,
                        "setup_actions" to true,
                        "session_last_run" to true,
                        "devbox" to true,
                        "devbox_control" to true,
                        "automation_controls" to true,
                        "collab_mobile" to collabMobile,
                    ),
                    "console_origin" to "https://console.example.com",
                ),
            )
        }
        on("GET me") {
            Answer.ok(
                obj(
                    "user" to obj("id" to ME, "email" to "owner@example.com", "display_name" to t("Workshop owner", "Chủ xưởng")),
                    "auth" to obj("mode" to "oauth", "client_id" to "dewee-android", "scopes" to arr("workspaces", "chat"), "expires_at" to now.plus(hours(1)).toString()),
                ),
            )
        }
        on("POST auth/exchange") { Answer.ok(tokens()) }
        on("POST auth/refresh") { Answer.ok(tokens()) }
        on("POST auth/revoke") { Answer.ok(obj()) }
        on("GET workspaces") { Answer.ok(obj("workspaces" to workspaces)) }
        on("GET capabilities") {
            Answer.ok(
                obj(
                    "contract_version" to "2026-12-03",
                    "features" to JsonObject(features),
                    "computer_use" to state("unsupported"),
                    "feature_flags" to on(),
                    "ai_processor" to obj("name" to "Anthropic", "fallback_names" to arr("OpenAI")),
                ),
            )
        }
        serveChat()
        serveWork()
        serveAdmin()
        on("GET agents") { Answer.ok(agents) }
        on("GET automation/status") { Answer.ok(automations()) }
        on("POST automation/pause-all") {
            automationsPaused = true
            Answer.ok(automations())
        }
        on("POST automation/resume") {
            automationsPaused = false
            Answer.ok(automations())
        }
        on("GET usage") { Answer.ok(usage) }
        on("GET usage/caps") { Answer.ok(caps) }
        on("GET usage/quota") { Answer.ok(quota) }
        serveDevBoxes()
        on("GET devices") { Answer.ok(obj("devices" to devices)) }
        on("GET devices/grants") { Answer.ok(obj("grants" to grants)) }
        on("POST devices/grants/$GRANT/revoke") {
            val revoked = grants.first().with("state" to "revoked")
            grants = emptyList()
            Answer.ok(obj("grant" to revoked))
        }
        on("POST devices/$BROWSER/revoke") {
            val removed = devices.first()
            devices = devices.drop(1)
            grants = emptyList()
            Answer.ok(obj("device" to removed))
        }
        on("GET knowledge/documents") { Answer.ok(obj("documents" to documents, "next_cursor" to null)) }
        documents.forEach { document ->
            on("GET knowledge/documents/${document.getValue("id").jsonPrimitive.content}") {
                Answer.ok(obj("document" to document.with("content" to documentText)))
            }
        }
        on("GET connectors") { Answer.ok(obj("connectors" to connectors, "truncated" to false)) }
        on("GET feature-flags") { Answer.ok(obj("flags" to flags, "ignore_overrides" to false)) }
        on("POST search") { Answer.ok(found(checkNotNull(it.text("q")))) }
        on("GET account/deletion") { Answer.ok(deletion) }
        on("POST account/deletion/code") { Answer.ok(obj("sent" to true, "expires_at" to now.plus(minutes(10)).toString())) }
        on("POST account/deletion") {
            Answer.ok(
                obj(
                    "request" to obj(
                        "id" to uuid(51),
                        "status" to "pending",
                        "requested_at" to now.toString(),
                        "scheduled_for" to now.plus(days(30)).toString(),
                        "cancelled_at" to null,
                        "source" to "client:dewee-android",
                    ),
                    "signed_out_everywhere" to true,
                ),
            )
        }
    }

    private fun tokens(): JsonObject = obj(
        "access_token" to "sample-access",
        "token_type" to "Bearer",
        "expires_in" to 900,
        "refresh_token" to "sample-refresh",
        "refresh_expires_in" to 2_592_000,
        "scope" to "workspaces chat",
    )

    private fun FakeServer.serveChat() {
        on("GET sessions") {
            val shown = if (it.workspaceId == HOME) sessions else emptyList()
            Answer.ok(obj("sessions" to shown, "total" to shown.size, "limit" to 20, "offset" to 0))
        }
        sessions.map { it.getValue("key").jsonPrimitive.content }.forEach { key ->
            on("GET sessions/$key/status") { Answer.ok(obj("running" to (key in running), "run_id" to if (key in running) RUN else "")) }
        }
        on("POST chat/history") {
            Answer.ok(
                obj(
                    "session_key" to it.text("session_key"),
                    "cursor" to "0",
                    "next_cursor" to messages.size.toString(),
                    "reset" to false,
                    "messages" to if (it.text("cursor").let { cursor -> cursor == null || cursor == "0" }) messages else emptyList(),
                ),
            )
        }
        on("GET actions") { Answer.ok(obj("actions" to if (it.query("session_key") == chat) actions else emptyList())) }
        on("POST chat/abort") { Answer.ok(obj("aborted" to true)) }
        on("POST chat/media") {
            Answer.ok(upload)
        }
    }

    /** A reply that starts, writes [words] and then ends as [end] says. */
    fun reply(words: String, end: Answer.Events.End = Answer.Events.End.CLOSED): Answer.Events {
        val started = event("chat.started", "run_id" to RUN, "session_key" to chat, "agent_key" to "super-agent") +
            event("message.delta", "delta" to words)
        val completed = event(
            "message.completed",
            "message" to obj("role" to "assistant", "content" to words, "created_at" to now.toString()),
            "usage" to obj("input_tokens" to 10, "output_tokens" to 5, "total_tokens" to 15),
        )
        return Answer.Events(if (end == Answer.Events.End.CLOSED) started + completed else started, end)
    }

    /** The server answers the next message with [words] and keeps both in the chat, as the real one does. */
    fun answerWith(server: FakeServer, words: String) = server.on("POST chat/stream") { asked ->
        messages = messages + obj("id" to "m${messages.size}", "role" to "user", "content" to asked.text("message"), "created_at" to now.toString())
        messages = messages + obj("id" to "m${messages.size}", "role" to "assistant", "content" to words, "created_at" to now.toString())
        reply(words)
    }

    private fun FakeServer.serveDevBoxes() {
        on("GET devboxes") { Answer.ok(obj("devboxes" to devBoxes, "truncated" to false)) }
        devBoxes.map { it.getValue("id").jsonPrimitive.content }.forEach { id ->
            fun read() = devBoxes.first { it.getValue("id").jsonPrimitive.content == id }
            fun moveTo(state: String): Answer {
                devBoxes = devBoxes.map { if (it == read()) it.with("state" to state) else it }
                return Answer.ok(obj("devbox" to read()))
            }
            on("GET devboxes/$id") { Answer.ok(obj("devbox" to read())) }
            on("GET devboxes/$id/tasks") { Answer.ok(devBoxTasks) }
            on("POST devboxes/$id/wake") { moveTo("ready") }
            on("POST devboxes/$id/sleep") { moveTo("sleeping") }
            on("POST devboxes/$id/stop") { moveTo("stopped") }
        }
    }

    private fun FakeServer.serveWork() {
        on("GET approvals") { asked ->
            val status = asked.query("status")
            val shown = approvals.filter { status == null || it.getValue("status").jsonPrimitive.content == status }
            Answer.ok(obj("approvals" to shown, "total" to shown.size, "contract_version" to "2026-12-16"))
        }
        approvals.map { it.getValue("id").jsonPrimitive.content }.forEach { id ->
            fun read() = approvals.first { it.getValue("id").jsonPrimitive.content == id }
            fun store(next: JsonObject) { approvals = approvals.map { if (it.getValue("id") == next.getValue("id")) next else it } }
            on("GET approvals/$id") { Answer.ok(obj("approval" to read())) }
            on("POST approvals/$id/approve") {
                store(decided(read(), "approved"))
                Answer.ok(obj("approval" to read()))
            }
            on("POST approvals/$id/deny") { asked ->
                store(decided(read(), "denied", asked.text("reason").orEmpty()))
                Answer.ok(obj("approval" to read()))
            }
        }
        on("GET interactions") { Answer.ok(obj("cases" to cases, "next_cursor" to "")) }
        cases.forEach { case -> on("GET interactions/${case.getValue("id").jsonPrimitive.content}") { Answer.ok(obj("case" to case)) } }
        on("GET tasks") { Answer.ok(obj("tasks" to tasks, "has_more" to false)) }
        tasks.map { it.getValue("id").jsonPrimitive.content }.forEach { id ->
            fun read() = tasks.first { it.getValue("id").jsonPrimitive.content == id }
            on("GET tasks/$id") { Answer.ok(obj("task" to read())) }
            on("POST tasks/$id/stop") {
                val stopped = read().with("status" to "cancelled", "display_state" to "cancelled", "completed_at" to now.toString())
                tasks = tasks.map { if (it.getValue("id") == stopped.getValue("id")) stopped else it }
                Answer.ok(obj("task" to stopped))
            }
        }
        on("GET runs/$RUN/timeline") { Answer.ok(timeline) }
        on("GET teams") { Answer.ok(teams) }
        on("GET teams/$TEAM/tasks") { Answer.ok(teamTasks) }
        on("GET teams/$TEAM/tasks/${uuid(41)}") { Answer.ok(obj("task" to teamTasks.getValue("tasks").jsonArray.first())) }
    }

    companion object {
        const val HOME = "wsp_demo_0001"
        const val OTHER = "wsp_demo_0002"
        const val ME = "usr_demo_0001"
        const val RUN = "run_demo_0001"
        const val HASH = "sha256:9f2c4d1b7a6e5f30812d4c6b9a7e5f3021d4c6b8a9e7f5d3c1b2a4968778695a"
        val SUPER_AGENT_ID = uuid(1)
        val BOOKKEEPER_ID = uuid(2)
        val RUNNING_TASK = uuid(21)
        val TEAM = uuid(31)
        val BROWSER = uuid(81)
        val GRANT = uuid(91)
        val ACTION = uuid(99)

        fun uuid(number: Int): String = "00000000-0000-4000-8000-%012d".format(number)
    }
}

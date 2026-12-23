import Foundation

/// An invented workspace with plausible work in it, in the language of the app under test. It holds
/// no person's name, no customer and no real address. What a test changes here the fake relay answers
/// from then on, and a write changes it the way the real server would. Test-only.
final class SampleWorkspace {
    static let home = "wsp_demo_0001"
    static let other = "wsp_demo_0002"
    static let me = "usr_demo_0001"
    static let run = "run_demo_0001"
    static let hash = "sha256:9f2c4d1b7a6e5f30812d4c6b9a7e5f3021d4c6b8a9e7f5d3c1b2a4968778695a"
    static let bookkeeperID = uuid(2)
    static let question = uuid(11)
    static let notice = uuid(12)
    static let runningTask = uuid(21)
    static let team = uuid(31)
    static let teamTask = uuid(41)
    static let document = uuid(71)
    static let browser = uuid(81)
    static let grant = uuid(91)
    static let export = "apr_demo_0001"
    static let publish = "apr_demo_0002"
    static let chat = "agent:super-agent:app:direct:usr_demo_0001-a1"

    static func uuid(_ number: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", number) }

    private let vietnamese: Bool
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))

    init(vietnamese: Bool) {
        self.vietnamese = vietnamese
    }

    func t(_ en: String, _ vi: String) -> String { vietnamese ? vi : en }

    private func at(minutes: Double = 0, hours: Double = 0, days: Double = 0) -> String {
        now.addingTimeInterval(-(minutes * 60 + hours * 3_600 + days * 86_400)).ISO8601Format()
    }

    private var epoch: Int { Int(now.timeIntervalSince1970) }

    // MARK: Workspaces and features

    lazy var homeName = t("Harbor Woodworks", "Xưởng mộc Bến Cảng")
    lazy var otherName = t("Night Market stall", "Gian hàng Chợ Đêm")
    lazy var bookkeeper = t("Bookkeeper", "Kế toán")

    lazy var workspaces: [JSONObject] = [
        ["id": Self.home, "name": homeName, "role": "owner", "status": "active"],
        ["id": Self.other, "name": otherName, "role": "member", "status": "active"],
    ]

    /// Feature states by group; a group left out is one the server does not know.
    lazy var features: [String: JSONObject] = [
        "chat": on("attachments", "run_status"), "work": on("task_stop", "teams"), "usage": on(), "knowledge": on(),
        "activity": on(), "connectors": on(), "devices": on(), "search": on(), "agents": on(),
        "sources": state("unsupported"),
    ]

    func on(_ children: String...) -> JSONObject {
        ["state": "on", "children": Dictionary(uniqueKeysWithValues: children.map { ($0, ["state": "on"]) })]
    }

    func state(_ state: String) -> JSONObject {
        ["state": state, "reason": state == "off" ? "client_unavailable" : state]
    }

    // MARK: Chats

    lazy var titles = [
        t("Weekly sales report", "Báo cáo doanh thu tuần"),
        t("Reply to the furniture fair about our booth size and the delivery times",
          "Trả lời hội chợ nội thất về kích thước gian hàng và giờ giao hàng"),
        "",
        t("Compare two timber suppliers", "So sánh hai nhà cung cấp gỗ"),
    ]

    lazy var sessions: [JSONObject] = [
        session(Self.chat, titles[0], at(minutes: 4)),
        session(Self.chat + "-2", titles[1], at(hours: 3)),
        session(Self.chat + "-3", titles[2], at(days: 1)),
        session(Self.chat + "-4", titles[3], at(days: 12)),
    ]

    private func session(_ key: String, _ title: String, _ updated: String) -> JSONObject {
        ["key": key, "agent_key": "super-agent", "title": title, "updated_at": updated, "message_count": 4]
    }

    lazy var askedInChat = t("Compare the two suppliers for me", "So sánh giúp tôi hai nhà cung cấp")
    /// The answer to it, as far as it is written.
    lazy var unfinishedAnswer = t(
        "The first supplier sells oak 8% cheaper but delivers five days later. For the fair I would choose",
        "Nhà cung cấp thứ nhất bán gỗ sồi rẻ hơn 8% nhưng giao chậm hơn năm ngày. Cho kịp hội chợ, tôi sẽ chọn")

    lazy var answer = t(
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
        """
    )

    lazy var messages: [JSONObject] = [
        [
            "id": "m0", "role": "user", "created_at": at(minutes: 6),
            "content": t("Summarise last week's sales from this file.", "Tóm tắt doanh thu tuần trước từ tệp này."),
            "attachments": [[
                "filename": t("Orders week 51.csv", "Đơn hàng tuần 51.csv"), "mime_type": "text/csv", "kind": "document",
                "size": 48_200,
            ] as JSONObject],
        ],
        [
            "id": "m1", "role": "assistant", "content": answer, "created_at": at(minutes: 5),
            "media_refs": [[
                "path": "/v1/files/~ref/demo-sealed-reference/report.pdf",
                "filename": t("Sales report week 51.pdf", "Báo cáo doanh thu tuần 51.pdf"),
                "mime_type": "application/pdf", "kind": "document",
            ]],
        ],
    ]

    /// A reply that starts, writes `words` and then ends as `end` says.
    func reply(_ words: String, end: RelayAnswer.StreamEnd) -> RelayAnswer {
        var text = event("chat.started", ["run_id": Self.run, "session_key": Self.chat, "agent_key": "super-agent"])
            + event("message.delta", ["delta": words])
        if end == .closed {
            text += event("message.completed", [
                "message": ["role": "assistant", "content": words, "created_at": at()],
                "usage": ["input_tokens": 10, "output_tokens": 5, "total_tokens": 15],
            ])
        }
        return .events(text, end: end)
    }

    private func event(_ name: String, _ data: JSONObject) -> String {
        let json = try! JSONSerialization.data(withJSONObject: data)
        return "event: \(name)\ndata: \(String(decoding: json, as: UTF8.self))\n\n"
    }

    private var agents: [JSONObject] {
        [
            agent("super-agent", 1, t("Main assistant", "Trợ lý chính"), isSuper: true),
            agent("bookkeeper", 2, bookkeeper, isSuper: false),
            agent("order-desk", 3, t("Order desk", "Chăm sóc đơn hàng"), isSuper: false),
        ]
    }

    private func agent(_ key: String, _ number: Int, _ name: String, isSuper: Bool) -> JSONObject {
        [
            "key": key, "id": Self.uuid(number), "name": name, "status": "active", "model": "sample-model",
            "provider": "sample-provider", "is_super": isSuper,
        ]
    }

    // MARK: Approvals and requests

    lazy var exportSummary = t("Export the orders of week 51 and copy them to the shared drive",
                               "Xuất đơn hàng tuần 51 và chép vào ổ đĩa chung")
    lazy var publishSummary = t("Publish the catalogue package", "Phát hành gói danh mục sản phẩm")
    lazy var noticeSummary = t("Send the delay notice to three customers", "Gửi thông báo giao trễ cho ba khách hàng")
    lazy var consultation = t("Which delivery day should I offer the fair?", "Tôi nên đề xuất ngày giao hàng nào cho hội chợ?")

    lazy var approvals: [JSONObject] = [
        approval(Self.export),
        approval(Self.publish).merging([
            "command": "npm publish --access public", "command_summary": publishSummary, "approve_allowed": false,
            "approve_blocked_reason": "requester_cannot_decide", "requester_user_id": Self.me, "expires_at": epoch + 7_000,
        ]) { $1 },
        decided(approval("apr_demo_0003").merging([
            "command": "python3 tools/close_month.py --month 11",
            "command_summary": t("Close the books for November", "Khóa sổ tháng 11"),
        ]) { $1 }, "approved", secondsAgo: 7_300),
        decided(approval("apr_demo_0004").merging([
            "command": "rm -rf /workspace/drawings/old", "command_summary": t("Delete the old drawings", "Xóa các bản vẽ cũ"),
        ]) { $1 }, "denied", reason: t("We still need them.", "Chúng ta vẫn còn cần."), secondsAgo: 90_000),
    ]

    private func approval(_ id: String) -> JSONObject {
        [
            "id": id, "external_id": "ext_" + id, "approval_type": "exec_shell", "agent_id": Self.bookkeeperID,
            "session_key": Self.chat, "requester_user_id": "usr_demo_0002", "command_summary": exportSummary,
            "command": "python3 tools/export_orders.py --week 51 --format xlsx --output \"/workspace/reports/orders-week-51.xlsx\" "
                + "&& rclone copy /workspace/reports/orders-week-51.xlsx shared-drive:reports/2026/ --checksum",
            "command_hash": Self.hash, "risk_class": "shell_exec", "working_directory": "/workspace",
            "matched_rule": t("Commands that send files outside the workspace", "Lệnh gửi tệp ra ngoài không gian làm việc"),
            "request_reason": t("The weekly report needs the final order list.",
                                "Báo cáo tuần cần danh sách đơn hàng cuối cùng."),
            "expected_effects": t("Writes one file and uploads a copy of it.", "Ghi một tệp và tải lên một bản sao của tệp đó."),
            "status": "pending", "display_state": "needs_human", "resolver_user_id": "", "decision_reason": "",
            "execution_outcome": "", "created_at": epoch - 180, "updated_at": epoch - 180, "resolved_at": 0,
            "executed_at": 0, "expires_at": epoch + 3_400, "expired": false, "actionable": true, "approve_allowed": true,
            "evidence": JSONObject(),
        ]
    }

    func expired(_ approval: JSONObject) -> JSONObject {
        approval.merging([
            "status": "expired", "display_state": "expired", "expired": true, "actionable": false, "approve_allowed": false,
            "expires_at": epoch - 60,
        ]) { $1 }
    }

    func decided(
        _ approval: JSONObject, _ status: String, reason: String = "", secondsAgo: Int = 30
    ) -> JSONObject {
        approval.merging([
            "status": status, "display_state": status, "actionable": false, "approve_allowed": false,
            "resolver_user_id": Self.me, "decision_reason": reason, "resolved_at": epoch - secondsAgo,
            "updated_at": epoch - secondsAgo,
        ]) { $1 }
    }

    /// Another person denies the first request just before this one's decision arrives.
    func decideElsewhere(_ relay: FakeRelay) {
        relay.on("POST approvals/\(Self.export)/approve") { [self] _ in
            approvals[0] = decided(approvals[0], "denied").merging(["resolver_user_id": "usr_demo_0003"]) { $1 }
            return .error(409, "approval_conflict", details: ["reason": "already_decided"], more: ["approval": approvals[0]])
        }
    }

    lazy var cases: [JSONObject] = [
        interaction(Self.question).merging([
            "kind": "consultation", "action_kind": "question", "action_summary": consultation,
            "action_facts": [JSONObject](), "risk": "",
        ]) { $1 },
        interaction(Self.notice),
    ]

    private func interaction(_ id: String) -> JSONObject {
        [
            "id": id, "code": "CASE-0012", "kind": "approval", "state": "pending", "agent_id": Self.uuid(3),
            "agent_key": "order-desk", "agent_name": t("Order desk", "Chăm sóc đơn hàng"), "action_kind": "message.send",
            "action_hash": Self.hash, "action_summary": noticeSummary,
            "action_facts": [
                ["label": t("Channel", "Kênh"), "value": t("Shop inbox", "Hộp thư cửa hàng"), "withheld": false] as JSONObject,
                ["label": t("Message", "Tin nhắn"),
                 "value": t("Your order leaves one day later than planned.",
                            "Đơn hàng của bạn được giao trễ một ngày so với dự kiến."),
                 "withheld": false],
            ],
            "risk": "medium", "deadline": at(hours: -5), "decision": "", "decided_by": "", "decided_at": "",
            "delivery": ["status": "delivered", "reason": ""], "can_decide": true, "can_ask_more": true, "trace_id": "",
            "created_at": at(minutes: 25), "updated_at": at(minutes: 25), "command_execution": NSNull(),
            "requester_user_id": Self.me, "run_id": Self.run, "grant_expires_at": "", "response": "",
            "execution_result": "", "executed_at": "", "closed_reason": "", "closed_at": "",
        ]
    }

    // MARK: Tasks

    lazy var runningTaskSubject = t("Prepare the weekly sales report", "Chuẩn bị báo cáo doanh thu tuần")
    lazy var teamTaskSubject = t("Review the draft", "Duyệt bản nháp")

    lazy var tasks: [JSONObject] = [
        task(Self.runningTask, runningTaskSubject, "running", 40, 2).merging([
            "progress_step": t("Reading the order list", "Đang đọc danh sách đơn hàng"), "session_key": Self.chat,
            "run_id": Self.run,
        ]) { $1 },
        task(Self.uuid(22), t("Send payment reminders", "Gửi nhắc thanh toán"), "needs_human", 70, 18),
        task(Self.uuid(23), t("Translate the product catalogue into English and check every measurement against the drawings",
                              "Dịch danh mục sản phẩm sang tiếng Anh và đối chiếu từng kích thước với bản vẽ"),
             "completed", 100, 300),
        task(Self.uuid(24), t("Back up the drawings", "Sao lưu bản vẽ"), "failed", 10, 2_880),
    ]

    private func task(_ id: String, _ subject: String, _ state: String, _ percent: Int, _ minutes: Double) -> JSONObject {
        [
            "id": id, "subject": subject, "status": state, "display_state": state, "agent_key": "bookkeeper",
            "progress_percent": percent, "created_at": at(minutes: minutes + 9), "updated_at": at(minutes: minutes),
        ]
    }

    private var timeline: JSONObject {
        [
            "run_id": Self.run, "has_more": false,
            "items": [
                step(1, "run.status", "started", nil, nil, 9),
                step(2, "tool.call", "running", t("Read the order sheet", "Đọc bảng đơn hàng"), "read_file", 8),
                step(3, "tool.result", "completed", nil, "read_file", 7),
                step(4, "tool.call", "running", t("Open last year's archive", "Mở kho lưu trữ năm trước"), "list_files", 6),
                step(5, "tool.result", "failed", nil, "list_files", 5),
                step(6, "tool.call", "running", t("Work out the totals by product", "Tính tổng theo từng sản phẩm"), "run_query", 2),
            ],
        ]
    }

    private func step(_ seq: Int, _ type: String, _ status: String, _ title: String?, _ tool: String?, _ ago: Double) -> JSONObject {
        var step: JSONObject = [
            "id": "evt_demo_\(seq)", "seq": seq, "type": type, "status": status, "created_at": at(minutes: ago),
        ]
        step["title"] = title
        step["tool_name"] = tool
        return step
    }

    private var teams: [JSONObject] {
        [[
            "id": Self.team, "name": t("Report team", "Đội báo cáo"), "description": "", "status": "active",
            "lead_agent_key": "bookkeeper", "member_count": 3, "updated_at": at(hours: 1),
        ]]
    }

    lazy var teamTasks: [JSONObject] = [[
        "id": Self.teamTask, "number": 1, "identifier": "T-1", "subject": teamTaskSubject,
        "description": t("Check the totals.", "Kiểm tra các tổng số."), "status": "in_review", "priority": 1,
        "owner_agent_key": "bookkeeper", "result": t("Draft ready", "Bản nháp đã xong"), "progress_percent": 90,
        "comment_count": 0, "attachment_count": 0, "created_at": at(hours: 6), "updated_at": at(hours: 1),
    ]]

    // MARK: Usage

    private var usage: JSONObject {
        let counts: JSONObject = [
            "input_tokens": 1_284_300, "output_tokens": 212_900, "cache_read_tokens": 0, "cache_create_tokens": 0,
            "llm_call_count": 655, "tool_call_count": 240, "error_count": 3, "avg_duration_ms": 2_400,
        ]
        return [
            "from": at(days: 20), "to": at(), "currency": "USD",
            "cost_provenance": ["status": "estimated", "currency": "USD"], "breakdown_group_by": "agent",
            "data_through": at(hours: 1), "total_input_tokens": 1_284_300, "total_output_tokens": 212_900,
            "total_cache_read_tokens": 0, "total_cache_create_tokens": 0, "total_thinking_tokens": 0, "total_cost": 18.42,
            "total_requests": 418, "total_llm_calls": 655, "total_tool_calls": 240, "total_errors": 3,
            "avg_duration_ms": 2_400, "avg_ttft_ms": 600, "ttft_count": 418, "series": [JSONObject](),
            "breakdown": [(Self.uuid(1), 11.7, 251), (Self.bookkeeperID, 6.12, 143), ("", 0.6, 24)].map { key, cost, requests in
                counts.merging(["key": key, "total_cost": cost, "request_count": requests]) { $1 }
            },
        ]
    }

    private var caps: JSONObject {
        [
            "policies": [
                cap(61, "day", tokens: 2_000_000, micros: nil), cap(63, "month", tokens: nil, micros: 50_000_000),
            ],
            "utilization": [
                spent(61, tokens: 1_497_200, micros: 4_100_000, endsInDays: 1),
                spent(63, tokens: 0, micros: 18_420_000, endsInDays: 11),
            ],
        ]
    }

    private func cap(_ number: Int, _ window: String, tokens: Int?, micros: Int?) -> JSONObject {
        [
            "id": Self.uuid(number), "agent_id": NSNull(), "provider_id": NSNull(), "provider_type": NSNull(),
            "model_id": NSNull(), "run_origin": NSNull(), "window": window, "max_tokens": tokens as Any? ?? NSNull(),
            "max_cost_micros": micros as Any? ?? NSNull(), "source": "workspace", "enabled": true, "priority": 0,
            "created_at": at(days: 40), "updated_at": at(days: 40),
        ]
    }

    private func spent(_ number: Int, tokens: Int, micros: Int, endsInDays: Double) -> JSONObject {
        [
            "policy_id": Self.uuid(number), "window_start": at(hours: 8), "window_end": at(days: -endsInDays),
            "used_tokens": tokens, "reserved_tokens": 0, "used_cost_micros": micros, "reserved_cost_micros": 0,
        ]
    }

    private var quota: JSONObject {
        [
            "enabled": true, "requests_today": 24, "input_tokens_today": 61_000, "output_tokens_today": 9_800,
            "cost_today": 0.91, "unique_users_today": 1,
            "entries": [[
                "ref": Self.uuid(62), "hour": ["used": 3, "limit": 20], "day": ["used": 24, "limit": 100],
                "week": ["used": 96, "limit": 500],
            ] as JSONObject],
        ]
    }

    // MARK: Devices, connectors, knowledge, features, search

    lazy var browserName = t("Office browser", "Trình duyệt văn phòng")

    lazy var devices: [JSONObject] = [
        device("browser", Self.browser, browserName, "online", at()),
        device("desktop", Self.uuid(82), t("Workshop computer", "Máy tính ở xưởng"), "offline", at(days: 3)),
    ]

    private func device(_ kind: String, _ id: String, _ name: String, _ state: String, _ seen: String) -> JSONObject {
        [
            "kind": kind, "id": id, "name": name, "platform": "linux", "broker_version": NSNull(), "last_seen_at": seen,
            "state": state,
        ]
    }

    lazy var grants: [JSONObject] = [[
        "kind": "browser", "id": Self.grant, "device_id": Self.browser,
        "scope_summary": "Read one shared tab on reports.example.com", "expires_at": at(hours: -20), "state": "active",
        "agents": [["id": Self.bookkeeperID, "name": bookkeeper]], "access": "read", "sites": ["reports.example.com"],
        "tab_only": true,
    ]]

    private var connectors: [JSONObject] {
        [
            connector(65, "mail", t("Shop mailbox", "Hộp thư cửa hàng"), "connected", needsReconnect: false),
            connector(66, "calendar", t("Delivery calendar", "Lịch giao hàng"), "reauthorization_required", needsReconnect: true),
        ]
    }

    private func connector(_ number: Int, _ kind: String, _ name: String, _ status: String, needsReconnect: Bool) -> JSONObject {
        [
            "id": Self.uuid(number), "kind": kind, "name": name, "transport": "http", "enabled": true, "status": status,
            "needs_reconnect": needsReconnect, "last_error_code": NSNull(),
        ]
    }

    lazy var documentTitle = t("Weekly report template", "Mẫu báo cáo tuần")

    private var documents: [JSONObject] {
        [
            [
                "id": Self.document, "title": documentTitle, "path": "reports/weekly.md", "doc_type": "note",
                "scope": "workspace", "created_at": at(days: 40), "updated_at": at(days: 6),
                "summary": t("How the numbers are put together, and who checks them.",
                             "Cách tổng hợp số liệu và ai là người kiểm tra."),
                "content": t(
                    "# Weekly report\n\nUse the **final** order list.\n\n- Totals by product\n- Late orders and why\n- What changed since last week",
                    "# Báo cáo tuần\n\nDùng danh sách đơn hàng **cuối cùng**.\n\n- Tổng theo sản phẩm\n- Đơn hàng trễ và lý do\n- Thay đổi so với tuần trước"
                ),
            ],
            [
                "id": Self.uuid(72), "title": t("Delivery zones and prices", "Khu vực giao hàng và phí giao"),
                "path": "sales/delivery.md", "doc_type": "note", "scope": "workspace", "created_at": at(days: 90),
                "updated_at": at(days: 20),
                "summary": t("What a delivery costs by district.", "Phí giao hàng theo từng quận."),
            ],
        ]
    }

    private var flags: [JSONObject] {
        [
            flag("knowledge_search", t("Knowledge", "Tri thức"),
                 t("Agents look things up in the workspace's documents.", "Agent tra cứu trong tài liệu của không gian làm việc.")),
            flag("web_browsing", t("Browser", "Trình duyệt"),
                 t("Agents open web pages in a paired browser.", "Agent mở trang web trong trình duyệt đã ghép nối."))
                .merging(["effective": false, "override": false, "source": "override"]) { $1 },
        ]
    }

    private func flag(_ id: String, _ group: String, _ description: String) -> JSONObject {
        [
            "id": id, "group": group, "scope": "workspace", "description": description, "risk_note": "", "effective": true,
            "override": NSNull(), "source": "system", "killed": false, "system_effective": true, "capped_by_system": false,
            "parents": [String](), "blocked_by": [String](),
        ]
    }

    lazy var searchWord = t("report", "báo cáo")

    private func found(_ query: String) -> JSONObject {
        func section(_ scope: String, _ status: String, _ hits: [JSONObject]) -> JSONObject {
            ["scope": scope, "status": status, "total": hits.count, "total_capped": false, "results": hits]
        }
        func segments(_ before: String, _ match: String, _ after: String) -> [JSONObject] {
            [(before, false), (match, true), (after, false)].filter { !$0.0.isEmpty }.map { ["text": $0.0, "match": $0.1] }
        }
        return ["sections": [
            section("knowledge", "ok", [[
                "id": Self.document, "kind": "knowledge_document",
                "title": segments(t("Weekly ", "Mẫu "), query, t(" template", " tuần")),
                "snippet": segments(t("How the numbers are put together, and who checks them.",
                                      "Cách tổng hợp số liệu và ai là người kiểm tra."), "", ""),
                "updated_at": at(days: 6),
                "open": ["path": "reports/weekly.md", "scope": "workspace", "doc_type": "note"],
            ]]),
            section("tasks", "ok", [[
                "id": Self.runningTask, "kind": "task",
                "title": segments(t("Prepare the weekly sales ", "Chuẩn bị "), query, t("", " doanh thu tuần")),
                "updated_at": at(minutes: 2), "open": JSONObject(),
            ]]),
            section("team_tasks", "ok", []),
            section("agents", "forbidden", []),
        ]]
    }

    // MARK: Account deletion

    lazy var deletion: JSONObject = [
        "grace_days": 30, "pending": NSNull(), "blocked": false, "confirm_workspace_ids": [Self.home],
        "step_up_methods": ["email_code", "password"],
        "workspaces": [
            leaving(Self.home, homeName, "owner", 4, "close"), leaving(Self.other, otherName, "member", 6, "leave"),
        ],
        "retention": ["sign_out": "", "account_data": "", "closed_workspaces": "", "audit_and_billing_records": ""],
    ]

    /// The person is the only owner of a workspace others still use.
    func blockDeletion() {
        deletion = deletion.merging([
            "blocked": true, "confirm_workspace_ids": [String](),
            "workspaces": [leaving(Self.home, homeName, "owner", 4, "blocked_transfer_ownership")],
        ]) { $1 }
    }

    private func leaving(_ id: String, _ name: String, _ role: String, _ members: Int, _ outcome: String) -> JSONObject {
        [
            "id": id, "name": name, "role": role, "member_count": members, "other_owner_count": 0,
            "subscription_status": NSNull(), "outcome": outcome,
        ]
    }
}

// MARK: Answers

extension SampleWorkspace {
    /// Puts the whole workspace behind `relay`.
    func serve(_ relay: FakeRelay) {
        relay.on("GET meta") { _ in
            .json([
                "contract_version": "2026-12-03", "sign_in": ["authorize_path": "/oauth/client/authorize"],
                "supports": [
                    "session_run_status": true, "runs_continue_after_disconnect": true, "chat_attachments": true,
                    "chat_files": true, "workspace_search": true,
                ],
                "console_origin": "https://console.example.com",
            ])
        }
        relay.on("GET me") { [self] _ in
            .json([
                "user": ["id": Self.me, "email": "owner@example.com", "display_name": t("Workshop owner", "Chủ xưởng")],
                "auth": [
                    "mode": "oauth", "client_id": "dewee-ios", "scopes": ["workspaces", "chat", "work"],
                    "expires_at": at(hours: -1),
                ] as JSONObject,
            ])
        }
        relay.on("GET workspaces") { [self] _ in .json(["workspaces": workspaces]) }
        relay.on("GET capabilities") { [self] _ in
            .json([
                "contract_version": "2026-12-03", "features": features, "computer_use": state("unsupported"),
                "feature_flags": on(),
            ])
        }
        serveChat(relay)
        serveWork(relay)
        serveMore(relay)
    }

    private func serveChat(_ relay: FakeRelay) {
        relay.on("GET sessions") { [self] asked in
            let shown = asked.workspaceID == Self.home ? sessions : []
            return .json(["sessions": shown, "total": shown.count, "limit": 20, "offset": 0])
        }
        for session in sessions {
            guard let key = session["key"] as? String else { continue }
            relay.on("GET sessions/\(key)/status") { _ in .json(["running": false, "run_id": ""]) }
        }
        relay.on("POST chat/history") { [self] asked in
            let isFirstPage = ["", "0"].contains(asked.text("cursor") ?? "")
            return .json([
                "session_key": asked.text("session_key") ?? "", "cursor": "0", "next_cursor": String(messages.count),
                "reset": false, "messages": isFirstPage ? messages : [],
            ])
        }
        relay.on("POST chat/abort") { _ in .json(["aborted": true]) }
        relay.on("GET agents") { [self] _ in .json(["super_agent_key": "super-agent", "agents": agents]) }
    }

    private func serveWork(_ relay: FakeRelay) {
        relay.on("GET approvals") { [self] _ in
            .json(["approvals": approvals, "total": approvals.count, "contract_version": "2026-12-16"])
        }
        for (index, approval) in approvals.enumerated() {
            guard let id = approval["id"] as? String else { continue }
            relay.on("GET approvals/\(id)") { [self] _ in .json(["approval": approvals[index]]) }
            relay.on("POST approvals/\(id)/approve") { [self] _ in
                approvals[index] = decided(approvals[index], "approved")
                return .json(["approval": approvals[index]])
            }
            relay.on("POST approvals/\(id)/deny") { [self] asked in
                approvals[index] = decided(approvals[index], "denied", reason: asked.text("reason") ?? "")
                return .json(["approval": approvals[index]])
            }
        }
        relay.on("GET interactions") { [self] _ in .json(["cases": cases, "next_cursor": ""]) }
        for (index, item) in cases.enumerated() {
            guard let id = item["id"] as? String else { continue }
            relay.on("GET interactions/\(id)") { [self] _ in .json(["case": cases[index]]) }
        }
        relay.on("GET tasks") { [self] _ in .json(["tasks": tasks, "has_more": false]) }
        for (index, task) in tasks.enumerated() {
            guard let id = task["id"] as? String else { continue }
            relay.on("GET tasks/\(id)") { [self] _ in .json(["task": tasks[index]]) }
        }
        relay.on("GET runs/\(Self.run)/timeline") { [self] _ in .json(timeline) }
        relay.on("GET teams") { [self] _ in .json(["teams": teams]) }
        relay.on("GET teams/\(Self.team)/tasks") { [self] _ in .json(["tasks": teamTasks]) }
        relay.on("GET teams/\(Self.team)/tasks/\(Self.teamTask)") { [self] _ in .json(["task": teamTasks[0]]) }
    }

    private func serveMore(_ relay: FakeRelay) {
        relay.on("GET usage") { [self] _ in .json(usage) }
        relay.on("GET usage/caps") { [self] _ in .json(caps) }
        relay.on("GET usage/quota") { [self] _ in .json(quota) }
        relay.on("GET devices") { [self] _ in .json(["devices": devices]) }
        relay.on("GET devices/grants") { [self] _ in .json(["grants": grants]) }
        relay.on("GET connectors") { [self] _ in .json(["connectors": connectors, "truncated": false]) }
        relay.on("GET knowledge/documents") { [self] _ in .json(["documents": documents, "next_cursor": ""]) }
        relay.on("GET knowledge/documents/\(Self.document)") { [self] _ in .json(["document": documents[0]]) }
        relay.on("GET knowledge/entities") { [self] _ in
            .json(["entities": [["id": Self.uuid(75), "name": t("Oak shelf", "Kệ gỗ sồi"), "type": "product"]]])
        }
        relay.on("GET feature-flags") { [self] _ in .json(["flags": flags, "ignore_overrides": false]) }
        relay.on("POST search") { [self] asked in .json(found(asked.text("q") ?? "")) }
        relay.on("GET account/deletion") { [self] _ in .json(deletion) }
        relay.on("POST account/deletion/code") { [self] _ in .json(["sent": true, "expires_at": at(minutes: -10)]) }
    }
}

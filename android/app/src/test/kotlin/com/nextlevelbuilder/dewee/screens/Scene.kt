package com.nextlevelbuilder.dewee.screens

import com.nextlevelbuilder.dewee.BuildConfig
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.more.formatMoney
import com.nextlevelbuilder.dewee.ui.ShellTab
import java.util.Locale

/** One state of the app worth asserting and worth looking at, reached the way a person gets there. */
enum class Scene(val run: ScreenRobot.() -> Unit) {
    SIGN_IN({
        launch(signedIn = false)
        sees(R.string.signin_button)
    }),
    SIGN_IN_REFUSED({
        launch(signedIn = false)
        val state = startInBrowser().getQueryParameter("state")
        openLink("${BuildConfig.OAUTH_REDIRECT_URI}?error=access_denied&state=$state")
        sees(R.string.signin_refused)
    }),
    NO_WORKSPACE({
        sample.workspaces = emptyList()
        launch()
        waitUntilGone(R.string.state_loading)
    }),
    CHATS({
        launch()
        sees(sample.titles.last())
    }),
    WORKSPACE_MENU({
        launch()
        sees(sample.titles.last())
        tap(R.string.workspace_switch, sample.home)
        sees(sample.other)
    }),
    CHATS_EMPTY({
        sample.sessions = emptyList()
        launch()
        sees(R.string.chats_empty_title)
    }),
    NEW_CHAT({
        launch()
        tap(R.string.chat_new)
        sees(R.string.chat_suggest_plan_my_day)
    }),
    AI_CONSENT({
        launch()
        writeFirstMessage()
        tap(R.string.chat_send)
        sees(R.string.chat_consent_title)
    }),
    CONVERSATION({
        openConversation()
    }),
    SETUP_CHOICE({
        sample.actions = listOf(sample.choiceCard())
        openChatWithCard()
        sees(R.string.setup_send_answer)
    }),
    SETUP_COMMAND({
        sample.actions = listOf(sample.commandCard())
        openChatWithCard()
        sees(R.string.setup_run_command)
    }),
    SETUP_SECRET({
        sample.actions = listOf(sample.secretCard())
        openChatWithCard()
        sees(R.string.setup_open_console)
    }),
    SETUP_OWED({
        sample.actions = listOf(sample.choiceCard(status = "resolved", owed = true))
        openChatWithCard()
        sees(R.string.setup_send_to_agent)
    }),
    RUN_ENDED({
        server.on("POST chat/stream") { sample.reply(t("The two suppliers", "Hai nhà cung cấp"), Answer.Events.End.BROKEN) }
        openConversation()
        server.on("GET sessions/${sample.chat}/status") {
            Answer.ok(
                obj(
                    "running" to false,
                    "run_id" to "",
                    "last_run" to obj("run_id" to SampleWorkspace.RUN, "outcome" to "failed", "recovery_action" to "retry"),
                ),
            )
        }
        send(question)
        tap(R.string.chat_retry_check)
        sees(R.string.setup_run_failed_retry)
    }),
    REPORT_ANSWER({
        openConversation()
        tap(R.string.chat_report_answer)
        sees(R.string.chat_report_question)
    }),
    MISLEADING_LINK({
        sample.messages += obj(
            "id" to "m2",
            "role" to "assistant",
            "content" to "[bank.example.com](https://sign-in.example.net/account)",
            "created_at" to sample.now.toString(),
        )
        launch()
        onActivity { graph.aiConsent.setAllowed(SampleWorkspace.HOME, true) }
        tapRow(sample.titles.first())
        tapLink("bank.example.com")
        sees(R.string.chat_link_title)
    }),
    REPLYING({
        server.on("POST chat/stream") { sample.reply(t("I will check the order sheet first.", "Tôi sẽ kiểm tra bảng đơn hàng trước."), Answer.Events.End.OPEN) }
        openConversation()
        send(question)
        sees(R.string.chat_stop)
        sees(t("I will check", "Tôi sẽ kiểm tra"))
    }),
    ATTACHMENTS({
        server.on("POST chat/media") {
            if (server.sent("POST chat/media").size > 1) Answer.error(415, "media_type_refused") else Answer.ok(sample.upload)
        }
        openConversation()
        attachFiles(t("Price list.pdf", "Bảng giá.pdf"), t("Workshop drawings, second floor.cad", "Bản vẽ xưởng, tầng hai.cad"))
        sees(R.string.chat_attach_type_refused)
        type(R.string.chat_message_label, question)
    }),
    SEND_FAILED({
        server.on("POST chat/stream") { Answer.NotSent }
        openConversation()
        send(question)
        sees(R.string.chat_failure_offline)
    }),
    SEND_UNCONFIRMED({
        server.on("POST chat/stream") { sample.reply(t("The two suppliers", "Hai nhà cung cấp"), Answer.Events.End.BROKEN) }
        openConversation()
        server.on("POST chat/history") { Answer.Lost }
        send(question)
        sees(R.string.chat_failure_unknown_outcome)
    }),
    MESSAGES_RETURNED({
        server.on("POST chat/stream") { Answer.NotSent }
        openConversation()
        listOf(question, secondQuestion).forEach {
            send(it)
            sees(R.string.chat_failure_offline)
            type(R.string.chat_message_label, thirdQuestion)
            tap(R.string.chat_dismiss)
            sees(it)
        }
    }),
    INBOX({
        launch()
        tapTab(ShellTab.INBOX)
        sees(sample.exportSummary)
    }),
    INBOX_EMPTY({
        sample.approvals = emptyList()
        sample.cases = emptyList()
        launch()
        tapTab(ShellTab.INBOX)
        sees(R.string.inbox_empty_title)
    }),
    DECIDED_APPROVALS({
        sample.approvals = sample.approvals.map { sample.decided(it, "approved") }
        launch()
        tapTab(ShellTab.INBOX)
        tap(R.string.inbox_decided_open)
        sees(sample.publishSummary)
    }),
    APPROVAL({
        openApproval(sample.exportSummary)
        sees(R.string.approval_approve)
    }),
    APPROVE_CONFIRM({
        openApproval(sample.exportSummary)
        tap(R.string.approval_approve)
        sees(R.string.approval_confirm_title)
    }),
    APPROVAL_APPROVED({
        openApproval(sample.exportSummary)
        tap(R.string.approval_approve)
        tap(R.string.approval_confirm_button)
        sees(R.string.approval_done_approved)
    }),
    APPROVAL_UNCONFIRMED({
        openApproval(sample.exportSummary)
        tap(R.string.approval_approve)
        server.on("POST approvals/apr_demo_0001/approve") {
            server.on("GET approvals/apr_demo_0001") { Answer.Lost }
            Answer.Lost
        }
        tap(R.string.approval_confirm_button)
        sees(R.string.decision_unknown)
    }),
    DENY_CONFIRM({
        openApproval(sample.exportSummary)
        tap(R.string.approval_deny)
        sees(R.string.approval_deny_title)
    }),
    APPROVAL_OWN_REQUEST({
        openApproval(sample.publishSummary)
        sees(R.string.approval_off_requester)
    }),
    APPROVAL_EXPIRED({
        openApproval(sample.exportSummary) { sample.approvals = sample.approvals.map(sample::expired) }
        sees(R.string.approval_expired_note)
    }),
    APPROVAL_CONFLICT({
        openApproval(sample.exportSummary)
        tap(R.string.approval_approve)
        sample.decideElsewhere(server)
        tap(R.string.approval_confirm_button)
        sees(R.string.decision_elsewhere)
    }),
    AGENT_REQUEST({
        launch()
        tapTab(ShellTab.INBOX)
        tapRow(sample.noticeSummary)
        sees(R.string.case_approve)
    }),
    AGENT_QUESTION({
        openQuestion()
    }),
    ANSWER_CONFIRM({
        openQuestion()
        type(R.string.case_answer, t("Thursday", "Thứ Năm"))
        tap(R.string.case_send)
        sees(R.string.case_confirm_answer_title)
    }),
    TASKS({
        launch()
        tapTab(ShellTab.TASKS)
        sees(sample.runningTask)
    }),
    TEAM_TASKS({
        launch()
        tapTab(ShellTab.TASKS)
        tap(R.string.tasks_team)
        sees(sample.teamTask)
    }),
    TEAM_TASK({
        openTeamTask()
        sees(R.string.team_approve)
    }),
    TEAM_REJECT_CONFIRM({
        openTeamTask()
        tap(R.string.team_reject)
        sees(R.string.team_reject_title)
    }),
    TASKS_EMPTY({
        sample.tasks = emptyList()
        launch()
        tapTab(ShellTab.TASKS)
        sees(R.string.tasks_empty_title)
    }),
    TASK({
        openTask()
        sees(R.string.task_stop)
    }),
    TASK_STOP_CONFIRM({
        openTask()
        tap(R.string.task_stop)
        sees(R.string.task_stop_title)
    }),
    RUN({
        openTask()
        tap(R.string.task_open_run)
        sees(R.string.run_state_running)
    }),
    MORE({
        launch()
        tapTab(ShellTab.MORE)
        sees(R.string.more_usage)
    }),
    SEARCH({
        openMore(R.string.more_search)
        search(sample.searchWord)
        sees(R.string.more_search_forbidden)
    }),
    AGENTS({
        openMore(R.string.more_agents)
        sees(sample.bookkeeper)
    }),
    AGENT({
        openMore(R.string.more_agents)
        tapRow(sample.bookkeeper)
        sees(R.string.agent_start_chat)
    }),
    KNOWLEDGE({
        openMore(R.string.more_knowledge)
        sees(sample.guide)
    }),
    DOCUMENT({
        openMore(R.string.more_knowledge)
        tapRow(sample.guide)
        sees(R.string.more_technical_details)
    }),
    CONNECTORS({
        openMore(R.string.more_connectors)
        sees(sample.connector)
    }),
    NEW_AGENT({
        openMore(R.string.more_agents)
        tap(R.string.agent_new_title)
        sees(R.string.agent_new_note)
    }),
    AGENT_TOOLS({
        openAgentScreen(R.string.agent_tools_title)
        sees(R.string.agent_tools_note)
    }),
    AGENT_OVERSIGHT({
        openAgentScreen(R.string.agent_oversight_title)
        sees(R.string.agent_oversight_unread)
    }),
    AGENT_CHANGE_WAITING({
        server.on("POST agents/bookkeeper/oversight") {
            Answer.Body(
                202,
                obj(
                    "approval" to obj(
                        "status" to "pending",
                        "approval_id" to SampleWorkspace.uuid(11),
                        "decision_deadline" to sample.now.plusSeconds(3_600).toString(),
                        "self_decided" to true,
                        "interaction_path" to "interactions/${SampleWorkspace.uuid(11)}",
                    ),
                ),
            )
        }
        openAgentScreen(R.string.agent_oversight_title)
        tap(R.string.agent_oversight_ask)
        sees(R.string.agent_oversight_ask_title)
        tap(R.string.agent_oversight_ask)
        sees(R.string.agent_approval_finish)
    }),
    CONNECTOR({
        openMore(R.string.more_connectors)
        tapRow(sample.t("Delivery calendar", "Lịch giao hàng"))
        sees(R.string.connector_reconnect)
    }),
    SKILLS({
        openMore(R.string.more_connectors)
        tapRow(string(R.string.skills_title))
        sees(sample.skill)
    }),
    SOURCES({
        openMore(R.string.sources_title)
        sees(sample.calendar)
    }),
    SOURCE_EVENTS({
        openMore(R.string.sources_title)
        tapRow(sample.calendar)
        sees(sample.delivery)
    }),
    SOURCE_ROWS({
        openMore(R.string.sources_title)
        tapRow(sample.stockSheet)
        sees(sample.timber)
    }),
    ACTIVITY({
        openMore(R.string.activity_title)
        sees(R.string.activity_see_trace)
    }),
    TRACE({
        openMore(R.string.activity_title)
        tapRow(string(R.string.activity_see_trace))
        sees(R.string.trace_steps)
    }),
    ENTITIES({
        openMore(R.string.more_knowledge)
        tap(R.string.entities_title)
        sees(sample.supplier)
    }),
    FEATURES({
        openMore(R.string.more_features)
        sees(sample.feature)
    }),
    FEATURE_CONFIRM({
        openMore(R.string.more_features)
        tap(R.string.more_feature_off)
        sees(R.string.more_feature_turn_off_title)
    }),
    USAGE({
        openMore(R.string.more_usage)
        waitUntilGone(R.string.state_loading)
        sees(R.string.more_caps)
        sees(R.string.more_quota)
    }),
    DEVICES({
        openMore(R.string.more_devices)
        sees(sample.browser)
    }),
    DEVBOXES({
        openMore(R.string.devbox_title)
        sees(sample.designBox)
    }),
    DEVBOX({
        openMore(R.string.devbox_title)
        tapRow(sample.buildBox)
        sees(R.string.devbox_task_succeeded)
    }),
    DEVBOX_ASLEEP({
        openMore(R.string.devbox_title)
        tapRow(sample.designBox)
        sees(R.string.devbox_wake)
    }),
    DEVBOX_INTERRUPT_CONFIRM({
        server.on("POST devboxes/${SampleWorkspace.uuid(93)}/stop") { Answer.error(409, "devbox_tasks_running") }
        openMore(R.string.devbox_title)
        tapRow(sample.buildBox)
        tap(R.string.devbox_stop)
        sees(R.string.devbox_keep_running)
    }),
    REVOKE_CONFIRM({
        openMore(R.string.more_devices)
        tap(R.string.more_grant_revoke_named, sample.bookkeeper, sample.browser)
        sees(R.string.more_revoke_title)
    }),
    PRIVACY({
        openMore(R.string.more_privacy)
        sees(R.string.more_ai_title)
    }),
    SUPPORT({
        openMore(R.string.more_support)
        sees(R.string.more_diagnostics_copy)
    }),
    ABOUT({
        openMore(R.string.more_about)
        sees(R.string.more_licences)
    }),
    LICENCES({
        openMore(R.string.more_about)
        tapRow(string(R.string.more_licences))
        sees("OkHttp")
    }),
    ACCOUNT_DELETION({
        openMore(R.string.more_delete_account)
        sees(R.string.more_deletion_proof_title)
    }),
    ACCOUNT_DELETION_BLOCKED({
        sample.deletion = sample.blockedDeletion()
        openMore(R.string.more_delete_account)
        sees(R.string.more_deletion_blocked_title)
    }),
    AUTOMATIONS({
        openAutomations()
        sees(R.string.automation_pause)
    }),
    AUTOMATION_PAUSE_CONFIRM({
        openAutomations()
        tap(R.string.automation_pause)
        sees(R.string.automation_pause_title)
    }),
    AUTOMATIONS_PAUSED({
        sample.automationsPaused = true
        openAutomations()
        sees(R.string.automation_resume)
    }),
    AUTOMATION_UNCONFIRMED({
        openAutomations()
        server.on("POST automation/pause-all") { Answer.Lost }
        tap(R.string.automation_pause)
        tap(R.string.automation_pause)
        sees(R.string.automation_problem_unconfirmed)
    }),
    CAPABILITY_OFF({
        sample.features += "work" to sample.state("off")
        launch()
        tapTab(ShellTab.INBOX)
        sees(R.string.feature_reason_off)
    }),
    ROOMS({
        openRooms()
        sees(sample.rooms.person)
    }),
    ROOMS_EMPTY({
        sample.rooms.rooms = emptyList()
        openRooms()
        sees(R.string.rooms_empty_body)
    }),
    ROOM({
        openRoom()
        sees(sample.rooms.private)
    }),
    ROOM_CONSENT({
        openRoom()
        type(R.string.rooms_message, question)
        tap(R.string.rooms_send)
        sees(R.string.chat_consent_title)
    }),
    ROOM_READERS({
        openRoom()
        tap(R.string.rooms_to_everyone)
        tap(R.string.rooms_to_some)
        sees(sample.rooms.person)
    }),
    ROOM_SEND_UNCONFIRMED({
        openRoom()
        onActivity { graph.aiConsent.setAllowed(SampleWorkspace.HOME, true) }
        server.on("POST rooms/send") { Answer.Lost }
        type(R.string.rooms_message, question)
        tap(R.string.rooms_send)
        sees(R.string.rooms_send_unknown)
    }),
    ROOM_MEMBERS({
        openRoom()
        tap(R.string.rooms_members)
        sees(R.string.rooms_add)
    }),
    ROOM_LEAVE_CONFIRM({
        openRoom()
        tap(R.string.rooms_members)
        tap(R.string.rooms_remove, sample.rooms.person)
        sees(R.string.rooms_remove_title, sample.rooms.person)
    }),
    NEW_GROUP({
        openRooms()
        tap(R.string.rooms_new_group)
        sees(sample.rooms.other)
    }),
    NEW_DIRECT({
        openRooms()
        tap(R.string.rooms_new_direct)
        sees(sample.rooms.other)
    }),
    ROOM_DETAILS({
        openRoom()
        tap(R.string.rooms_members)
        tap(R.string.rooms_details)
        sees(R.string.rooms_visibility_hint)
    }),
    SPEND_CAPS_EDITABLE({
        allow("usage", "caps_write")
        openMore(R.string.more_usage)
        waitUntilGone(R.string.state_loading)
        sees(R.string.cap_add)
    }),
    SPEND_CAP_NEW({
        allow("usage", "caps_write")
        openMore(R.string.more_usage)
        waitUntilGone(R.string.state_loading)
        tap(R.string.cap_add)
        sees(R.string.cap_save)
    }),
    SPEND_CAP_REMOVE_CONFIRM({
        allow("usage", "caps_write")
        openMore(R.string.more_usage)
        waitUntilGone(R.string.state_loading)
        tap(firstCapRemoval())
        sees(R.string.cap_remove_title)
    }),
    NEW_DOCUMENT({
        openNewDocument()
    }),
    DOCUMENT_CONSENT({
        openNewDocument()
        type(R.string.document_title_label, t("Opening hours", "Giờ mở cửa"))
        type(R.string.document_text_label, t("Monday to Saturday, 8 to 17.", "Thứ Hai đến thứ Bảy, 8 đến 17 giờ."))
        tap(R.string.document_save)
        sees(R.string.chat_consent_title)
    }),
    PRIVATE_CHOICE({
        servePrivateChoice()
        openPrivateChoice()
    }),
    RUN_WITH_TRACE({
        sample.timeline = sample.timeline.with("trace_id" to SampleWorkspace.uuid(31))
        openTask()
        tap(R.string.task_open_run)
        sees(R.string.run_open_trace)
    }),
    OFFLINE({
        server.isOffline = true
        launch()
        sees(R.string.state_offline_title)
    }),
    OFFLINE_WITH_CONTENT({
        launch()
        tapTab(ShellTab.TASKS)
        sees(sample.runningTask)
        server.isOffline = true
        reopenApp()
        sees(R.string.state_offline_body)
    }),
}

internal val ScreenRobot.question: String get() = t("Compare the two suppliers for me", "So sánh giúp tôi hai nhà cung cấp")

internal val ScreenRobot.secondQuestion: String get() = t("Also ask them about delivery to Da Nang", "Hỏi thêm họ về việc giao hàng tới Đà Nẵng")

private val ScreenRobot.thirdQuestion: String get() = t("Who is cheaper for ten shelves?", "Bên nào rẻ hơn nếu mua mười cái kệ?")

/** Turns on one part of a group, the way the server names a write it offers. */
internal fun ScreenRobot.allow(group: String, child: String) {
    sample.features = sample.features + (group to obj("state" to "on", "children" to obj(child to obj("state" to "on", "reason" to null))))
}

/** The button that removes the first spend cap, named by the cap. */
internal fun ScreenRobot.firstCapRemoval(): String {
    val cap = string(R.string.more_cap_title, string(R.string.more_window_day), string(R.string.more_cap_workspace))
    val tokens = java.text.NumberFormat.getIntegerInstance(Locale.forLanguageTag(string(R.string.language_tag))).format(2_000_000)
    return "${string(R.string.cap_remove)}: $cap · ${string(R.string.more_tokens, tokens)}"
}

internal fun ScreenRobot.openNewDocument() {
    allow("knowledge", "document_create")
    openMore(R.string.more_knowledge)
    tap(R.string.document_add)
    sees(R.string.document_title_label)
}

/** The first waiting question, asked as a private choice between two tones. */
internal fun ScreenRobot.servePrivateChoice() {
    val id = SampleWorkspace.uuid(11)
    val choice = sample.cases.first().with(
        "action_kind" to "ui_action.choice",
        "choice" to obj(
            "title" to t("Which tone?", "Giọng điệu nào?"),
            "body" to "",
            "multi" to false,
            "options" to arr(
                obj("id" to "opt_a", "label" to t("Friendly", "Thân thiện"), "description" to ""),
                obj("id" to "opt_b", "label" to t("Formal", "Trang trọng"), "description" to t("For business customers", "Cho khách doanh nghiệp")),
            ),
        ),
    )
    server.on("GET interactions/$id") { Answer.ok(obj("case" to choice)) }
    server.on("POST interactions/$id/resolve") { Answer.ok(obj("case" to choice.with("state" to "responded", "response" to "opt_b"))) }
}

internal fun ScreenRobot.openPrivateChoice() {
    launch()
    tapTab(ShellTab.INBOX)
    tapRow(sample.questionSummary)
    sees(t("For business customers", "Cho khách doanh nghiệp"))
}

internal fun ScreenRobot.openRooms() {
    sample.features += "collab" to sample.on("agent_adapter")
    sample.rooms.serve(server)
    launch()
    tap(R.string.rooms_title)
}

internal fun ScreenRobot.openRoom() {
    openRooms()
    tapRow(sample.rooms.group)
    sees(sample.rooms.hello)
}

internal fun ScreenRobot.writeFirstMessage() {
    tap(R.string.chat_new)
    type(R.string.chat_message_label, question)
}

/** Opens a chat in which the person already agreed to what is sent to the model. */
internal fun ScreenRobot.openConversation() {
    launch()
    onActivity { graph.aiConsent.setAllowed(SampleWorkspace.HOME, true) }
    tapRow(sample.titles.first())
    sees(sample.lastWordsOfAnswer)
}

/** A card below the answer can push it off the screen, so this waits for nothing in particular. */
private fun ScreenRobot.openChatWithCard() {
    launch()
    onActivity { graph.aiConsent.setAllowed(SampleWorkspace.HOME, true) }
    tapRow(sample.titles.first())
}

internal fun ScreenRobot.send(message: String) {
    type(R.string.chat_message_label, message)
    tap(R.string.chat_send)
}

internal fun ScreenRobot.openApproval(summary: String, beforeOpening: () -> Unit = {}) {
    launch()
    tapTab(ShellTab.INBOX)
    sees(summary)
    beforeOpening()
    tapRow(summary)
    sees(R.string.approval_command)
}

private fun ScreenRobot.openQuestion() {
    launch()
    tapTab(ShellTab.INBOX)
    tapRow(sample.questionSummary)
    sees(R.string.case_answer)
}

private fun ScreenRobot.openTeamTask() {
    launch()
    tapTab(ShellTab.TASKS)
    tap(R.string.tasks_team)
    tapRow(sample.teamTask)
}

internal fun ScreenRobot.openTask() {
    launch()
    tapTab(ShellTab.TASKS)
    tapRow(sample.runningTask)
}

internal fun ScreenRobot.openMore(entry: Int) {
    launch()
    tapTab(ShellTab.MORE)
    tapRowTitled(string(entry))
}

private fun ScreenRobot.openAgentScreen(button: Int) {
    openMore(R.string.more_agents)
    tapRow(sample.bookkeeper)
    tap(button)
}

private fun ScreenRobot.openAutomations() {
    launch()
    if (sample.automationsPaused) {
        tap(R.string.automation_entry_paused)
    } else {
        tap(R.string.automation_entry_spend, formatMoney(1.25, "USD", Locale.forLanguageTag(string(R.string.language_tag))))
    }
    sees(R.string.automation_daily_limit)
}

internal fun ScreenRobot.search(words: String) {
    type(R.string.more_search_label, words)
    submit(R.string.more_search_label)
}

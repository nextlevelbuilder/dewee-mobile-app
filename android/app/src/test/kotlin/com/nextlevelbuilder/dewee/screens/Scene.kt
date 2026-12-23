package com.nextlevelbuilder.dewee.screens

import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab

/** One state of the app worth asserting and worth looking at, reached the way a person gets there. */
enum class Scene(val run: ScreenRobot.() -> Unit) {
    SIGN_IN({
        launch(signedIn = false)
        sees(R.string.signin_button)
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
    INBOX({
        launch()
        tapTab(ShellTab.INBOX)
        sees(sample.exportSummary)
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
    USAGE({
        openMore(R.string.more_usage)
        sees(R.string.more_caps)
        sees(R.string.more_quota)
        waitUntilGone(R.string.state_loading)
    }),
    DEVICES({
        openMore(R.string.more_devices)
        sees(sample.browser)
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
    ACCOUNT_DELETION({
        openMore(R.string.more_delete_account)
        sees(R.string.more_deletion_proof_title)
    }),
    ACCOUNT_DELETION_BLOCKED({
        sample.deletion = sample.blockedDeletion()
        openMore(R.string.more_delete_account)
        sees(R.string.more_deletion_blocked_title)
    }),
    CAPABILITY_OFF({
        sample.features += "work" to sample.state("off")
        launch()
        tapTab(ShellTab.INBOX)
        sees(R.string.feature_reason_off)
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

internal fun ScreenRobot.openTask() {
    launch()
    tapTab(ShellTab.TASKS)
    tapRow(sample.runningTask)
}

internal fun ScreenRobot.openMore(entry: Int) {
    launch()
    tapTab(ShellTab.MORE)
    tapRow(string(entry))
}

internal fun ScreenRobot.search(words: String) {
    type(R.string.more_search_label, words)
    submit(R.string.more_search_label)
}

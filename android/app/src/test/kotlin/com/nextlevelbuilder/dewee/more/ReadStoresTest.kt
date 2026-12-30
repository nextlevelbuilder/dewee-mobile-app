package com.nextlevelbuilder.dewee.more

import kotlinx.coroutines.test.runCurrent
import com.nextlevelbuilder.dewee.core.ReadableRows
import com.nextlevelbuilder.dewee.core.ActivityPage
import com.nextlevelbuilder.dewee.core.ActivityTarget
import com.nextlevelbuilder.dewee.core.ActivityOutcome
import com.nextlevelbuilder.dewee.core.ActivityRow
import com.nextlevelbuilder.dewee.core.KnowledgeDocument
import com.nextlevelbuilder.dewee.core.KnowledgeDocumentList
import com.nextlevelbuilder.dewee.core.KnowledgeFilter
import com.nextlevelbuilder.dewee.core.SearchHit
import com.nextlevelbuilder.dewee.core.SearchScope
import com.nextlevelbuilder.dewee.core.SearchSection
import com.nextlevelbuilder.dewee.core.SearchSectionStatus
import com.nextlevelbuilder.dewee.core.SearchSegment
import com.nextlevelbuilder.dewee.core.SearchTarget
import com.nextlevelbuilder.dewee.core.Usage
import com.nextlevelbuilder.dewee.core.UsageCaps
import com.nextlevelbuilder.dewee.core.UsageGroupBy
import com.nextlevelbuilder.dewee.core.UsageRange
import com.nextlevelbuilder.dewee.core.WorkspaceSearchQuery
import com.nextlevelbuilder.dewee.core.WorkspaceSearchResults
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ReadStoresTest {
    private class FakeData : WorkspaceDataRelay by unexpected() {
        val ranges = mutableListOf<UsageRange?>()
        val queries = mutableListOf<WorkspaceSearchQuery>()
        val pages = mutableListOf<Pair<KnowledgeFilter?, String?>>()
        var search: (WorkspaceSearchQuery) -> WorkspaceSearchResults = { fixture("search-ok.json", WorkspaceSearchResults.serializer()) }
        var documents: suspend (KnowledgeFilter?, String?) -> KnowledgeDocumentList = { _, _ -> KnowledgeDocumentList(emptyList()) }

        override suspend fun usage(workspaceId: String, range: UsageRange?, groupBy: UsageGroupBy?, agentId: String?): Usage {
            ranges += range
            return fixture("usage-ok.json", Usage.serializer())
        }

        override suspend fun search(workspaceId: String, query: WorkspaceSearchQuery): WorkspaceSearchResults {
            queries += query
            return search(query)
        }

        override suspend fun knowledgeDocuments(workspaceId: String, filter: KnowledgeFilter?, limit: Int, cursor: String?): KnowledgeDocumentList {
            pages += filter to cursor
            return documents(filter, cursor)
        }
    }

    private val relay = FakeData()

    private fun TestScope.scope() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    private fun document(id: String) = KnowledgeDocument(id = id, title = "Title of $id")

    private fun hit(id: String) = SearchHit(id, "knowledge", listOf(SearchSegment("Hit $id", false)), "2026-12-19T00:00:00Z")

    private fun section(ids: IntRange, next: String?, status: SearchSectionStatus = SearchSectionStatus.OK) =
        WorkspaceSearchResults(listOf(SearchSection(SearchScope.KNOWLEDGE, status, 40, false, ids.map { hit("$it") }, next)))

    private fun <T> content(state: LoadState<T>?): T = (state as LoadState.Content<T>).value

    @Test
    fun lastMonthIsAWholeUtcMonthAndThisMonthIsTheServersOwnRange() = runTest {
        assertNull(UsagePeriod.THIS_MONTH.range(Instant.parse("2027-01-01T00:30:00Z")))
        assertEquals(
            UsageRange(Instant.parse("2026-12-01T00:00:00Z"), Instant.parse("2027-01-01T00:00:00Z")),
            UsagePeriod.LAST_MONTH.range(Instant.parse("2027-01-01T00:30:00Z")),
        )
        val store = UsageStore(session(scope()), relay) { Instant.parse("2026-12-19T00:00:00Z") }
        store.spend.choose(UsageChoice())
        store.spend.choose(UsageChoice(UsagePeriod.LAST_MONTH))
        advanceUntilIdle()
        // The first choice was closed before it was even sent.
        assertEquals(Instant.parse("2026-11-01T00:00:00Z"), relay.ranges.single()?.from)
    }

    @Test
    fun anUnusedPeriodIsToldFromOneWithUse() {
        assertTrue(fixture("usage-empty.json", Usage.serializer()).isUnused)
        assertFalse(fixture("usage-ok.json", Usage.serializer()).isUnused)
    }

    @Test
    fun aCapShowsItsOwnWindowAndZeroRefuses() {
        val caps = fixture("usage-caps-ok.json", UsageCaps.serializer())
        val policy = caps.policies.single()
        assertEquals(1500L, caps.windowOf(policy)?.usedTokens)
        assertNull(caps.windowOf(policy.copy(id = "another")))
        assertFalse(policy.refusesEveryRun)
        assertTrue(policy.copy(maxTokens = 0).refusesEveryRun)
        assertFalse(policy.copy(maxTokens = 0, enabled = false).refusesEveryRun)
        assertEquals(0.5f, usedShare(50, 100))
        assertEquals(1f, usedShare(300, 100))
        assertEquals(1f, usedShare(0, 0))
    }

    @Test
    fun aLateAnswerNeverShowsUnderTheNextChoice() = runTest {
        val gate = CompletableDeferred<Unit>()
        relay.documents = { filter, _ ->
            if (filter == null) withContext(NonCancellable) { gate.await() }
            KnowledgeDocumentList(listOf(document(filter?.wire ?: "all")))
        }
        val store = KnowledgeStore(session(scope()), relay)
        store.show(KnowledgeScope())
        testScheduler.runCurrent()
        val first = store.list.shown.value
        store.show(KnowledgeScope(KnowledgeFilter.TEAM))
        advanceUntilIdle()
        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(LoadState.Loading, first?.live?.state?.value)
        assertEquals("team", content(store.list.shown.value?.live?.state?.value).documents.single().id)
    }

    @Test
    fun moreDocumentsAreReadFromTheStartAndTheChoiceResetsThem() = runTest {
        relay.documents = { _, cursor -> if (cursor == null) KnowledgeDocumentList(listOf(document("a")), "c1") else KnowledgeDocumentList(listOf(document("a"), document("b"))) }
        val store = KnowledgeStore(session(scope()), relay)
        store.show(KnowledgeScope())
        advanceUntilIdle()
        assertTrue(content(store.list.shown.value?.live?.state?.value).hasMore)
        store.loadMore()
        advanceUntilIdle()
        val pages = content(store.list.shown.value?.live?.state?.value)
        assertEquals(listOf("a", "b"), pages.documents.map { it.id })
        assertFalse(pages.hasMore)
        assertEquals(listOf(null, null, "c1"), relay.pages.map { it.second })
        store.show(KnowledgeScope(KnowledgeFilter.SHARED))
        advanceUntilIdle()
        assertEquals(4, relay.pages.size)
    }

    @Test
    fun aSearchThatIsTooShortSendsNothingAndKeepsWhatIsShown() = runTest {
        val store = SearchStore(session(scope()), relay)
        assertFalse(store.search(" a "))
        assertNull(store.results.shown.value)
        assertTrue(store.search("báo cáo"))
        advanceUntilIdle()
        assertEquals("báo cáo", relay.queries.single().q)
        assertFalse(store.search("b"))
        assertEquals("báo cáo", store.results.shown.value?.choice?.q)
    }

    @Test
    fun showingMoreFollowsOnlyThatSectionsCursor() = runTest {
        relay.search = { if (it.cursor == null) section(1..10, "c1") else section(10..19, "c2") }
        val store = SearchStore(session(scope()), relay)
        store.search("report")
        advanceUntilIdle()
        val shown = content(store.results.shown.value?.live?.state?.value).single()
        assertTrue(store.canShowMore(shown))
        assertEquals(1, relay.queries.size)
        store.showMore(SearchScope.KNOWLEDGE)
        advanceUntilIdle()
        assertEquals(listOf(SearchScope.KNOWLEDGE), relay.queries[2].scopes)
        assertEquals("c1", relay.queries[2].cursor)
        // A result on both pages shows once.
        assertEquals((1..19).map { "$it" }, content(store.results.shown.value?.live?.state?.value).single().results.map { it.id }.take(19))
    }

    @Test
    fun aCursorThatDoesNotMoveEndsTheReading() = runTest {
        relay.search = { if (it.cursor == null) section(1..10, "c1") else section(11..12, "c1") }
        val store = SearchStore(session(scope()), relay)
        store.search("report")
        advanceUntilIdle()
        store.showMore(SearchScope.KNOWLEDGE)
        advanceUntilIdle()
        assertEquals(3, relay.queries.size)
        assertFalse(store.canShowMore(content(store.results.shown.value?.live?.state?.value).single()))
    }

    @Test
    fun aFailedSearchSaysSoAndCanBeReadAgain() = runTest {
        relay.search = { throw offline }
        val store = SearchStore(session(scope()), relay)
        store.search("report")
        advanceUntilIdle()
        val live = store.results.shown.value!!.live
        assertTrue(live.state.value is LoadState.Offline)
        relay.search = { section(1..1, null) }
        live.refresh()
        advanceUntilIdle()
        assertEquals(1, content(live.state.value).single().results.size)
    }

    @Test
    fun everyResultOpensItsScreenAndAnUnknownKindOpensNone() {
        val id = "00000000-0000-4000-8000-000000000071"
        assertEquals(MoreRoute.Document(id), SearchTarget.Document(id).route)
        assertEquals(AppRoute.Agent("assistant"), SearchTarget.Agent("assistant").route)
        assertEquals(AppRoute.Task(id), SearchTarget.Task(id).route)
        val team = "00000000-0000-4000-8000-000000000072"
        assertEquals(AppRoute.TeamTask(team, id), SearchTarget.TeamTask(team, id).route)
        val unknown = fixture("search-unknown-status-and-kind.json", WorkspaceSearchResults.serializer()).shown()
        assertTrue(unknown.flatMap { it.results }.all { it.target == null })
    }

    @Test
    fun aRefreshOfTheActivityLogReadsTheNewestPageOnly() = runTest {
        fun row(n: Int) = ActivityRow("2026-12-28T0$n:00:00Z", "a$n", ActivityOutcome.entries.first(), ActivityTarget("t", null), emptyList(), null)
        var newest = listOf(row(3), row(2))
        val cursors = mutableListOf<String?>()
        val data = object : WorkspaceDataRelay by unexpected<WorkspaceDataRelay>() {
            override suspend fun activity(workspaceId: String, outcome: ActivityOutcome?, limit: Int, cursor: String?): ActivityPage {
                cursors += cursor
                val rows = if (cursor == null) newest else listOf(row(1))
                return ActivityPage(ReadableRows(rows, 0), "older".takeIf { cursor == null }, emptyList())
            }
        }
        val account = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        val store = ActivityStore(session(account), data)
        store.log.ensureLoaded()
        runCurrent()
        store.older()
        runCurrent()
        cursors.clear()
        newest = listOf(row(4), row(3))
        store.log.refresh()
        runCurrent()
        assertEquals(listOf<String?>(null), cursors)
        assertEquals(listOf("a4", "a3", "a2", "a1"), (store.log.state.value as LoadState.Content).value.rows.map { it.action })
    }
}

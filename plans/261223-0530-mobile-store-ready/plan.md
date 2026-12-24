# Mobile store-ready run

Status: everything under "Build now" is merged to `main` in #64. Device proof stays open in `plans/EVIDENCE.md`; signing,
the production server and submission stay open in `docs/store/checklist.md`. Gateway reference: `nextlevelbuilder/dewee@807df9f8`
(`dev`, client relay contract `2026-12-16`). Desktop reference: `nextlevelbuilder/dewee-desktop-app@d88bc1d` (`dev`).

Outcome: both native apps are feature-complete against what the client relay really serves today,
and everything the two stores need is prepared in the repository. Nothing is signed, uploaded or submitted.

Done when: every item under "Build now" works on iOS and Android with tests; every other item names
the exact missing dependency; the store checklist in `docs/store/` has only owner actions left.

## Triage of the 30 open issues

| Issue | Verdict | What this run does |
|---|---|---|
| #46 | Build now | Repin `2026-12-16`, settle the four divergences (below) |
| #3, #30 | Build now + device proof | Workspace switch, role and readiness, account switch and purge. Physical-device proof stays open |
| #4 | Partly | Agent choice, attachments, opening files, run status. Rooms and DM wait for dewee#3230 |
| #5 | Mostly | Inbox, trusted approval, interactions, Tasks, stop. Push waits for dewee#3345; Pause all has no relay route |
| #32 | Build now + device proof | Run status on foreground, reconcile before resend. Force-quit proof needs devices |
| #33 | Build now + owner | Privacy manifest, consent, deletion, metadata. Reviewer account and labels are entered by the owner |
| #34, #7 | Prepare | Release configuration, notes and checklists. Signing, TestFlight and submission are owner gates |
| #2, #11, #12 | Code done | Device baselines remain |
| #8 | Partly | Read-only usage, limits, knowledge, agents, feature flags. Sign-up and member admin have no relay route |
| #9 | Partly | List devices and grants, revoke. Remote control waits for the upstream device protocol |
| #21 | Partly | Callouts, spoilers, code copy, link safety, quote and copy. Threads, edit, unsend and read state need dewee#3230 |
| #24 | Partly | Search. Draft sync, bookmarks, forward and polls need dewee#3230 |
| #27, #26 | Partly | Local deterministic suggestions only. Gateway rerank waits for dewee#3907 |
| #20, #18 | Blocked | Upstream has not published these schemas; nothing to pin |
| #22, #23, #25, #19 | Blocked | Rooms, reactions, presence and whispers need dewee#3230, #3231, #3463 |
| #6, #16 | Blocked | MCP Apps and the signed catalog have no mobile relay contract (dewee#3232) |
| #10, #14, #15 | Blocked | Live and voice have no relay route |
| #1, #29, #43 | Tracking | Updated from the results |

## Decisions

- Contract divergences (#46): follow the published schema. An unknown `recovery_action` is accepted, means no
  special action, and the frame stays terminal. History cursors are opaque strings, bounded by the published
  schema (or 512 characters when it sets no bound) and sent back unchanged. The two tolerance fixtures stay.
  Upstream golden fixtures are mirrored for every route the apps call. The Gateway repository is private, so its
  schema is pinned by digest and never copied; checking fixtures against the OpenAPI document is an optional
  argument of the validator, run locally.
- Unknown capability state or reason means not usable on both platforms; it never fails the whole answer.
- Four tabs on both platforms: Chats, Inbox, Tasks, More. A tab whose capability is not `on` says why in one sentence.
- Approvals: the full served command and requester are shown. Approve needs `approve_allowed` and `actionable`.
  The `command_hash` the person read is sent with the decision, and the state is read again right before deciding.
  Deny needs a reason. No swipe or lock-screen decision. The screen is hidden in the app switcher (`FLAG_SECURE`
  on Android, a cover on iOS). A sole owner is never sent to another admin.
- Unknown outcome of a decision, stop or revoke: retry only with the same idempotency key, otherwise read the
  live state. The app never says it succeeded without the server saying so.
- Plan and usage are read-only, with no checkout or top-up link (App Store 3.1.1).
- Support and privacy pages: `https://dewee.sh/contact` and `https://dewee.sh/privacy`.

## Lanes

1. Foundation: contracts and fixtures; iOS core and networking; Android core and network.
2. Features, per platform: work (shell, Inbox, Tasks); chat; More, settings and account.
3. Store: icons, privacy manifest, release build, metadata, screenshots, checklists.
4. Independent review of each pull request before merge.

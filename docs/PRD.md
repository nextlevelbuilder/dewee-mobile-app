# Product requirements

Coordinate humans and agents from a phone/tablet, progressively becoming a standalone workspace. V1 existing entitled account and ready workspace; no desktop needs to be running. V2 complete signup/create/join/setup and workspace administration. Semantic parity, platform-appropriate UX.

| Requirement | Gate | Outcome |
|---|---|---|
| MR01 | M0 | Native phone/tablet shell, accessible theme, English/Vietnamese, physical-device baseline |
| MR02 | M1 | Verified login, workspace/cell switch, revoke/logout and scoped sync |
| MR03 | M2 | Super Agent, rooms/DM, native incremental Markdown/code, pagination and durable ACK |
| MR04 | M2 | Camera/files/share sheet/voice messages, explicit permission and safe media gate |
| MR05 | M3 | Agent delegation, task progress/results/cancel, authoritative inbox and trusted approvals |
| MR06 | M3 | APNs/FCM, preferences, mute/quiet hours, links and missed push recovery |
| MR07 | M4 | MCP Forms/MRTR, isolated Apps, portable package capability report; independent |
| MR08 | M5 | Signed pilot, physical devices, performance/accessibility/security/store gates |
| MR09 | M6 | Signup/create/join, Setup Concierge, agents, members, permissions, integrations, knowledge/memory/vault |
| MR10 | M7 | Remote DevBox/Computer Use, scheduling/workflows/analytics/federation as available |
| MR11 | M8 | Evidence-led realtime voice, App Intents/Shortcuts, widgets, sharing, wearables |
| MR12 | All | Cross-client continuity, canonical contracts and explicit unsupported capability |

V1: sign in or join existing ready workspace -> delegate -> leave app -> receive push -> authenticate/fetch live approval -> decide -> inspect result -> resume another client. Full signup, new workspace and setup are V2; existing authorized invitation entry in V1 only if the owning contract supports it without new provisioning. Unready users get a verified setup/support path. No fake onboarding.

Proposed tabs Chats, Inbox, Tasks, More. Inbox prioritizes blockers. Tablet split navigation, native back, safe areas, keyboard, accessible font scale. Do not copy desktop/CCP layout. Gate unsafe media/MCP independently. Measure accepted task, approval resolution, recovery and retention. See [UX/AX standards](UX-AX-STANDARDS.md) for complete mobile journeys and accessibility evidence.

## Approved multimodal expansion (MD15–MD17)

See [native live design](MULTIMODAL-LIVE-WORKSPACE.md), #14/#15/#16. MR03/MR04 gain typed @ / # $ references and multimodal assets under #4. MR07 retains MCP and gains independent native A2UI #16. MR11 realtime scope is owned by #15 L0–L6, not an M8 duplicate. Live voice/control/camera/screen/group/translation, adaptive roles and E3 knowledge review are target features, not claims; M5 independent.

# Native mobile roadmap

[EPIC #1](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/1). Parallel iOS/Android lanes ([#11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11), [#12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12) under #2) and pinned upstream fixtures; no automatic dispatch. Re-estimate after M0 actual evidence; no calendar commitment.

| Gate | Issue | Dependency and exit |
|---|---|---|
| M0 | [#2](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/2) | Both native child gates #11/#12, shared physical-device fixture, tooling/licenses, baseline |
| M1 | [#3](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/3) | M0 + upstream #3228; real SSO/sync/revoke |
| M2 | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | M1 + #3230/#3234; real chat/rooms/durable ACK, optional media |
| M3 | [#5](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/5) | M1/M2 + upstream #3231/#3345; task/approval survives app death |
| M4 | [#6](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/6) | M1/M3 + #3232/#3233; isolated MCP, independent |
| M5 | [#7](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/7) | M0–M3 + owner/review; signed V1 pilot; M4/media optional if unsafe |
| M6 | [#8](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/8) | M5 + #3229; V2 standalone, owner scope |
| M7 | [#9](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/9) | M5 + owning gates; V3 remote operations |
| M8 | [#10](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/10) | Evidence/owner choice; V4 native capabilities |

Stop or disable capability for tenant/auth isolation, privacy, lifecycle, license or signing failure. No second backend. Independent review and owner release approval. See [implementation handoff](IMPLEMENTATION.md) and [evidence](EVIDENCE.md).

## Independent interaction/live lanes

[Mobile #14](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/14) coordinates #4 typed composer/media, #6 MCP and #16 native A2UI; #15 L0–L6 live with upstream dewee#3463/#3455/#3465/#3466. See [design](../docs/MULTIMODAL-LIVE-WORKSPACE.md). No change to M0–M5 gates; optional live does not block core pilot.

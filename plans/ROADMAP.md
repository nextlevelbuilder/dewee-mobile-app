# Native mobile roadmap

[EPIC #1](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/1). Parallel iOS/Android lanes ([#11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11), [#12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12) under #2) and pinned upstream fixtures; no automatic dispatch. Re-estimate after M0 physical-device evidence; no calendar commitment.

## Dependency graph (M0–M8)

```mermaid
flowchart LR
 OG0["OG-0: OS, Devices, Licenses, IDs"] --> M0["M0: Native Foundations (#2, #11, #12)"]
 U3228["Dewee #3228: Mobile OIDC Session"] --> M1["M1: Auth, Isolation & Sync Core (#3)"]
 M0 --> M1
 M1 --> M2a["M2a: Super Agent & Sessions Chat (#4a)"]
 U3230["Dewee #3230: Native Rooms"] --> M2b["M2b: Native Rooms/DM (#4b)"]
 U3234["Dewee #3234: Scoped Media"] -.-> M2c["M2c: Media & Share (Optional)"]
 M2a --> M2b
 M1 --> M3["M3: Work Center, Approvals & Push (#5)"]
 M2a --> M3
 U3231["Dewee #3231/#3328/#1440"] --> M3
 U3345["Dewee #3345: Shared Push"] --> M3
 M3 --> M5["M5: Signed V1 Pilot (#7)"]
 M2b -. "When live" .-> M5
 M2c -. "Optional / Gated" .-> M5
 M3 -.-> M4["M4: Isolated MCP (#6 Optional)"]
 M4 -. "Optional / Gated" .-> M5
 M5 --> M6["M6: V2 Standalone + Account Deletion (#8)"]
 M5 --> M7["M7: V3 Remote Ops & Federation (#9)"]
 M5 --> M8["M8: V4 Native Enhancements (#10)"]
```

## Milestone gates

| Gate | Issue | Dependency & exit criteria |
|---|---|---|
| **M0** | [#2](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/2) | OG-0 + both native child gates `#11`/`#12`, W3C tokens (`dewee-tokens.json`), shared 10k/streaming synthetic fixture, conformance harness, CI, physical-device baselines on 4 devices |
| **M1** | [#3](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/3) | M0 + OG-1 (OAuth/AASA) + upstream `#3228`; Cloud & Self-hosted discovery/OIDC, single-flight refresh, `SessionScope` isolation, offline logout, capability bootstrap, sync core |
| **M2a** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | M1 + existing Gateway chat contracts; real Super Agent & sessions chat, block-level Markdown/code streaming, composer, durable ACK & unknown reconciliation (unblocked from `#3230`) |
| **M2b** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | M2a + upstream `#3230`; Native Rooms/DM, threads, subscribe-before-catchup sync, member removal purge |
| **M2c** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | Optional gate (`#3234`); explicit permissions, destination review, voice capture, background upload, scan/quarantine, iOS Share Extension staging handoff |
| **M3** | [#5](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/5) | M1 + M2a + OG-1 (APNs/FCM) + upstream `#3231/#3328/#1440/#3345`; tasks, actionable inbox, trusted native approvals, agent self-check acceptance, generic lock-screen push surviving app death |
| **M4** | [#6](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/6) | Optional gate (`#3232/#3233`); native MCP Forms/MRTR, isolated WebView Apps, permission-diff install review; does not block M5 |
| **M5** | [#7](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/7) | M0–M3 (M2a required; M2b/M2c/M4 optional/gated) + OG-2 + independent security review; signed V1 pilot on reference devices, store compliance, kill-switch & rollback verified |
| **M6** | [#8](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/8) | M5 + `#3229`; V2 standalone signup/create/join, Setup Concierge, knowledge/admin, and **mandatory in-app account deletion** |
| **M7** | [#9](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/9) | M5 + owning upstream gates (`#3235/#3236/#3258/#3259`); V3 remote DevBox, Computer Use Emergency Stop, partner shared rooms |
| **M8** | [#10](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/10) | Post-pilot demand & privacy review; V4 Live Activities (lock-screen redacted), Widgets, App Intents/Shortcuts, realtime voice |

Stop or disable capability for any tenant/auth isolation, privacy, refresh-family race, lifecycle, license, or signing failure. No second backend. Independent review and owner release approval. See [implementation handoff](IMPLEMENTATION.md), [screen map](../docs/SCREEN-MAP.md), and [evidence ledger](EVIDENCE.md).

## Independent post-MVP Adaptive Intelligence lane

[Epic #26](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/26) / [design](../docs/ADAPTIVE-INTELLIGENCE.md): V0 baseline; V1 suggestions #27 and existing editor/timeline owners; V2 Gateway loop; V3/V5 #9 remote control; V4 approved catalog/renderer; V6 Gateway cache experiment; V7 outcomes/learning. M5 unaffected. Gate each measured outcome independently.

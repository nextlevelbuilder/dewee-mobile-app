# Performance

Measure release builds only on named physical iPhone/iPad and low/mid/high Android reference devices. Record OS/build, display refresh rate, thermal state, network profile, workload revision, sample count, p50/p95, frame/jank metrics, CPU, peak RAM, and energy. Simulators and emulators validate correctness only and never pass performance gates.

## Proposed budgets (calibrate at M0)

| Proposed target (not yet measured) | Measurement scope |
|---|---|
| Cold start `< 1 s` | Interactive shell render; measure auth/network/first-page data separately |
| Local response `p95 < 100 ms` | Input-to-visible frame excluding network round-trip |
| Smooth `60 / 120 Hz` on capable displays | Frame budget `~16.7 ms` / `~8.3 ms`, measured jank %; no fixed 120 Hz promise |
| `10k+` message conversation | Paginated pinned fixture, bounded peak memory, zero scroll-anchor jump |
| `>= 99.9%` crash-free sessions | Post-pilot metric via MetricKit / Play Vitals with declared cohort/sample |
| Zero committed ACK loss | Under declared fault model; zero duplicate logical effects or unauthorized disclosure |

## Rendering architecture for streaming AI chat

To prevent layout jank and scroll jumping on `LazyVStack` / `LazyColumn` during long AI responses:

1. **Block-level Markdown AST flattening:** Parse Markdown off the main thread into fine-grained render blocks (paragraph, heading, code block with horizontal scroll, quote, list item, table, attachment/widget card) with stable deterministic IDs (`"<messageId>#<blockIndex>"`). During streaming, completed blocks stay immutable while only the trailing active block updates.
2. **Coalesced streaming cadence:** Batch incoming text deltas at a measured cadence (default `33–50 ms` / `20–30 Hz` for incremental Markdown re-parse) while preserving `60/120 Hz` scroll responsiveness. Never re-render the entire conversation per token.
3. **Scroll anchor preservation:** Track `isPinnedToBottom`. Once the user scrolls upward to read history, pause auto-scroll and surface a floating **"Jump to latest"** pill with unread count.
4. **Off-main execution:** Keep JSON decoding, Markdown parsing, image decoding (downsampled to display bounds), crypto, and storage I/O off the UI thread. Drop into UIKit / Android Views only when Instruments / Perfetto profiling demonstrates a concrete hotspot.

## M0 Synthetic Benchmark Fixture & reference matrix

M0 parent [#2](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/2) pins one shared synthetic fixture under `tests/benchmarks/fixtures/` executed identically by iOS [#11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11) and Android [#12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12):

- **Timeline corpus (`10,000` messages):**
  - `55%` short human/agent turns (mixed English + Vietnamese with complex diacritics),
  - `20%` multi-level Markdown (headings, lists, links, tables),
  - `15%` fenced code blocks (`30–150` lines across multiple languages),
  - `10%` structured task, approval, and attachment cards.
- **Concurrent streaming stress:** One `2,000`-word Markdown/code response streamed at `40 tokens/sec` (`50 s`) while scrolling backward through history and typing with Vietnamese IME (Telex/VNI).
- **Required benchmark scenarios:** Cold start, warm start, cached vs uncached first page, sustained 60 s fling scroll + concurrent stream, reconnect/catch-up burst, peak RAM, and session energy drain.
- **Reference physical devices (4 minimum, named in M0 OG-0):**
  - **iOS (2):** 1 mid/older 60 Hz iPhone (e.g., iPhone 13/14 class) + 1 ProMotion 120 Hz iPhone or iPad (also validates split view).
  - **Android (2):** 1 low/mid-range 60 Hz phone (4–6 GB RAM) + 1 mid/high 120 Hz device (or tablet/foldable).

Test Vietnamese IME composition, VoiceOver/TalkBack, Dynamic Type / Font Scale up to 200%, adaptive tablet split layout, suspend/kill/network transitions, and battery impact using Instruments/MetricKit and Macrobenchmark/Perfetto. Make no benchmark claims before recorded physical-device evidence.

## Adaptive suggestions and continuity evidence

[Design](ADAPTIVE-INTELLIGENCE.md): calibrate on physical devices, compare local-only/hybrid/no-suggestion, measure latency, energy, memory, thermal and frame stability, draft/anchor invariants and accepted-task outcomes. Proposed budgets are not measurements.

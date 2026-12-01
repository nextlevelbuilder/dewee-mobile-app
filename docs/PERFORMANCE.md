# Performance

Real release builds on named iPhone/iPad and low/mid/high Android references. Record OS/build, refresh rate, network/workload/sample, p50/p95, frame/jank, CPU/RAM/energy; simulator correctness only.

| Proposed target (not measured) | Measurement |
|---|---|
| Cold start under 1s | Interactive cached shell; auth/network/real data separately |
| Local response p95 under 100ms | Input-to-visible excluding network |
| Smooth 60/120Hz on capable displays | Frame budget ~16.7/8.3ms, measured jank; no fixed 120Hz promise |
| 10k+ message conversation | Paginated fixture, bounded memory |
| >=99.9% crash-free sessions | Post-pilot hypothesis with sample/cohort |
| Zero committed ACK loss | Declared fault model; no duplicate effect/unauthorized disclosure |

M0 calibrates. [iOS #11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11) and [Android #12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12) run equivalent synthetic fixture workloads, report build configuration and device thermal/network conditions, and use M0 parent #2 to agree accepted baselines. Include cold and warm startup, cached vs uncached first page, sustained scroll plus concurrent stream, reconnect/catch-up, memory peak and energy over a declared session. Record sample counts and distribution; do not compare simulator timing to device timing. Stable item identity, incremental Markdown/code, coalesced streaming, native list reuse, off-main parse/DB, bounded image decoding. UIKit/Views only if profiling warrants. No full rerender per token or perpetual polling. Instruments/MetricKit, Perfetto/Macrobenchmark; test Vietnamese IME, accessibility, adaptive tablet layout, suspend/kill/network and battery. No benchmark claims.

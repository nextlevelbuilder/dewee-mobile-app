# ADR 0001: Independent native iOS and Android clients

- **Status:** Accepted (2026-12-01, refined 2026-12-05)
- **Decisions:** MD01, MD02, MD06

## Context

Dewee Mobile must feel instantaneous during long-running AI streaming, large paginated timelines (10k+ messages), Vietnamese IME composition, dynamic font scaling, biometric authentication, system share extensions, and OS-managed background transitions. Desktop and Web/PWA share a React core in `nextlevelbuilder/dewee-desktop-app`, which must not be slowed down by mobile native release gates.

## Decision

1. Maintain a separate public Apache-2.0 repository (`nextlevelbuilder/dewee-mobile-app`) housing both native clients:
   - **iOS / iPadOS:** Swift, SwiftUI, with UIKit only for profiled hotspots.
   - **Android:** Kotlin, Jetpack Compose, with Android Views only for profiled hotspots.
2. Share **versioned Gateway schemas, golden conformance fixtures, W3C design tokens, and localization semantics** — never React UI or a hybrid WebView shell for primary screens.
3. Keep client logic native and independent per platform using a symmetric layered architecture (ADR 0005) rather than introducing KMP or Rust FFI up front.

## Alternatives considered

- **React Native / Flutter hybrid UI:** Rejected for primary UI due to bridge/rendering overhead on streaming Markdown + Vietnamese IME hotspots, non-idiomatic OS chrome/navigation, and risk of compromising native platform conventions and App Review native-value expectations.
- **Immediate KMP or Rust FFI shared core:** Deferred. Adds cross-compilation, toolchain, debugging, and binary-size complexity before M0–M3 contracts stabilize.

## Consequences

- Both platforms achieve first-class OS integration (`ASWebAuthenticationSession`, Keychain, `BiometricPrompt`, `Keystore`, VoiceOver/TalkBack, Instruments/Perfetto).
- Dual native codebases introduce a logic-drift risk in auth refresh, session isolation, and sync state machines. Mitigated by symmetric layering, generated contract bindings, and shared golden conformance tests (`tests/conformance/`).

## Revisit triggers

Re-evaluate KMP or Rust FFI **only** after M3/M5 with measured evidence showing:
- Recurring cross-platform defect parity regressions in sync/reconciliation/parsing logic despite shared golden fixtures, **and**
- Proven net benefit across build time, binary size, crash diagnostics, license compliance, and physical-device performance.

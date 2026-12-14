# ADR 0002: Gateway authority, typed contracts, and isolated capabilities

- **Status:** Accepted (2026-12-01, refined 2026-12-05)
- **Decisions:** MD05, MD07, MD10, MD11

## Context

Mobile clients operate on untrusted networks, lose connectivity abruptly, and live on devices that may be lost, locked, or switched between multiple accounts and self-hosted servers. Duplicating authorization, task execution, or credential handling on the client would create split-brain state and tenant-isolation vulnerabilities.

## Decision

1. **Single business authority:** Dewee Gateway remains authoritative for identity, tenants, workspace ACLs, rooms, tasks, approvals, attachments, and audit traces. Local state and UI visibility never grant authority.
2. **Typed generated contracts and capability negotiation:** Consume pinned language-neutral schemas and fixtures published from Dewee. Negotiate server capabilities (`on | off | scope_required | forbidden | unsupported`) and minimum supported client version via bootstrap. Unknown optional presentation fields degrade safely; unknown security/action fields fail closed.
3. **Separate mobile auth audience:** Use first-party native OIDC Authorization Code + PKCE S256 via trusted OS auth surfaces (`ASWebAuthenticationSession` / Custom Tabs) with rotating refresh token families stored in OS secure storage. Never reuse browser cookies, desktop credentials, or master tokens.
4. **Isolated untrusted HTML and remote-only automation:** Render gated MCP HTML/artifacts only inside isolated WebViews with no secrets and no general native IPC bridge. Keep auth, secret entry, and approval confirmations strictly in trusted native UI. Remote DevBox and Computer Use execute only through Gateway + trusted target broker consent/stop; no phone-wide automation or local agent runtime.

## Alternatives considered

- **Mobile-specific BFF / second state backend:** Rejected; duplicates policy and creates divergence from Desktop/Web/CLI/MCP parity.
- **Embedded WebView login / direct token paste:** Rejected per RFC 8252 and credential threat model.

## Consequences

- Every privileged flow depends on upstream Gateway contract readiness (`#3228`–`#3236`, `#3345`).
- Client features remain unavailable (state not `on`) when a server is older or a capability is disabled, enabling graceful compatibility despite App Store / Play Store update delays.

## Revisit triggers

Any breaking Gateway protocol version change, new self-hosted auth mechanism, or new MCP/plugin runtime capability requires a reviewed contract version bump and negative security test suite before enablement.

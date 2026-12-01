# Security architecture

Design, not certification. Gateway authoritative. Model output, push, HTML, media, links, plugins and guest execution untrusted.

| Threat | Mandatory control |
|---|---|
| Cross-tenant/stale role | Verified actor and current ACL at effect, replay, attach |
| Session interception | External auth/PKCE/state/nonce, exact issuer/audience/redirect, secure storage/rotation/revoke |
| Device loss/cache | OS key store, optional biometric lock, scoped memory-first cache, reviewed encryption/backup/purge |
| Push/link abuse | Minimal payload, scoped registration, allowlisted link, current fetch, no direct approval |
| HTML bridge | Isolated origin/profile, CSP/navigation/network restrictions, exact instance/source/schema, bounded typed bridge, no secrets/native IPC |
| Replay/unknown effect | Stable IDs, distinct ACK/result, reconcile |
| Remote operations | Scoped Gateway grants and trusted broker consent/stop; no phone-wide control |
| Media | Explicit OS permission, scoped scan/quarantine/upload/download ACL |
| Supply chain | Reviewed pins/licenses, SBOM, protected signing, signed builds |

Trusted auth/secret/approval UI outside WebViews; disable unsafe capability. No shell/raw driver bridge, generic proxy or self-approval. Redacted opt-in diagnostics; no raw conversation/audio/screenshot/credentials. Cannot recall all delivered copies. Independent review; unresolved critical/high findings block release.

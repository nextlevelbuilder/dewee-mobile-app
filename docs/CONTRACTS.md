# Shared contracts

Requirements, not existing route names. Publish approved language-neutral API/event schemas from Dewee, pin source commit/digest and generator version; generate Swift/Kotlin bindings; no manual forks. Shared golden conformance across all clients. Unknown optional presentation fields degrade; unknown security fields deny; explicit unsupported capabilities.

Reuse upstream #3227 coordination, #3228 session, #3229 provisioning, #3230 rooms/sync, #3231 tasks/interaction, #3232 MCP, #3233 plugins, #3234 attachments, #3235 device protocol, #3236 federation; #3258/#3259 Computer Use and existing DevBox authority. [Upstream epic](https://github.com/nextlevelbuilder/dewee/issues/3227). Reconcile notification/session gaps before new work.

Verified principal/workspace/current ACL; scoped typed requests, stable ID/idempotency key, deadline and durable ACK after commit. Separate accepted/pending/denied/failed/cancelled/unknown. Reconcile unknown effects, no blind replay. Opaque cursor, authorized snapshot/replay, event/version dedup. Push hint never authority. API/RPC, scoped CLI/MCP, CCP/RGD/ACP, traces and conversation parity or N/A. Tests wrong tenant/resource, removed member, expired ticket, stale approval, lost ACK, duplicates, private result, cross-client resume.

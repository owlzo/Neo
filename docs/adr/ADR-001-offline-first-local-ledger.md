# ADR-001: Offline-first Local Ledger Replica

- Status: Accepted (approved by owlzo, repository owner, 2026-06-24)
- Owner / named approver: owlzo
- Expiry: 2027-06-24 (auto re-review on expiry)
- Affected rules: `BASE-5`, `BASE-6`, `CONF-7`, `COMPAT-1`, `GOV-2`
- date: 2026-06-24

## Context

`AGENTS.md` `BASE-5` forbids process-local authoritative state and `BASE-6` requires durable state to live in an external backing service. The product requirement for Neo is different: the Android/Desktop Flutter client MUST work fully offline, keeps data on the device by default, and only syncs to a cloud server when the user explicitly taps "sync". The cloud server is currently an optional, reserved entry point, not a mandatory dependency.

This is a real conflict with a `MUST` rule and therefore, per `GOV-2`, requires an ADR with risk, blast radius, rollback plan, named approver, and expiry. Conversation alone cannot waive it.

## Decision (narrowest correct behaviour)

We adopt a **local-first replica with a cloud authority that is optional at runtime**:

1. The local SQLite database is an **offline input buffer and local working replica**. It is the only writable store when cloud sync is disabled.
2. When cloud sync is enabled, the cloud PostgreSQL store becomes the **eventual authoritative ledger**. Local data is a replica of it.
3. Every local mutation carries a stable `change_id` (UUID), `device_id`, `revision`, and `schema_version`. Local writes append to a durable **outbox** table in the same transaction as the business row (no fire-and-forget).
4. Sync is **manual** by default and **idempotent** (`change_id` is unique server-side). Replaying a batch never produces a second ledger entry.
5. A posted transaction is **immutable** on the client. Corrections are made with a compensating/reversing transaction, never an in-place overwrite.
6. Conflicts (same `change_id` different payload, or stale `revision`) are never silently resolved. They produce a `conflict` record surfaced to the user; the server never overwrites the client and the client never overwrites the server without an explicit user decision.
7. Backups are a first-class export so that the user, not the platform, owns durability while offline. The app warns clearly that offline-only mode places backup responsibility on the user.

## Risk accepted

- **Durability risk:** while offline-only, a device loss without a backup loses data. Mitigated by mandatory backup export prompts and a visible offline-mode banner. `# ASSUMPTION: the user accepts device-local durability risk while cloud is disabled — because the requirement explicitly says data stays local for now.`
- **Divergence risk:** a long-offline device may accumulate changes that conflict. Mitigated by append-only change log, idempotency, and explicit conflict records.
- **Consistency risk:** cloud and local may temporarily disagree. Mitigated by defining cloud as eventual authority and requiring sync before cross-device decisions.

## Blast radius

Single-user personal ledger data on one device; when enabled, one cloud account. No multi-tenant or financial-institution integration in scope.

## Rollback plan

1. Disable cloud sync in configuration; the local replica continues to operate standalone.
2. Export a full JSON/CSV backup from the client before any destructive change.
3. To retire this ADR, migrate to a cloud-authoritative mode: make the client require a successful sync POST before marking a transaction posted, and remove offline write acceptance. That reverses this decision.

## Compliance notes

- This ADR does **not** waive `GOV-4` (no fake success): an offline write is reported as `locally_committed, not_synced`, never as "synced".
- This ADR does **not** waive `COMPAT-1`: schema changes to local records follow add-field → default → migrate sequence; unknown fields are preserved.
- Observability (`GOV-1`): the client exposes `pending_changes`, `last_sync_at`, `conflict_count`, and `schema_version` as structured fields.

## Approval

Approved by owlzo (repository owner) on 2026-06-24. On expiry this exception lapses to the restrictive default (cloud-authoritative) and enters automatic re-review. The offline-first behaviour is therefore authorized only until 2027-06-24.

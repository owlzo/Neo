# Contract Changelog

All entries are appended; none are rewritten. Status transitions follow the backend-contract-producer workflow and `AGENTS.md`.

## 0.1.0 — 2026-06-24 — draft

- Author: coding agent (proposal)
- Status: `implemented`. Human approved `draft -> approved` on 2026-06-24; replay is green so the status advanced to `implemented`. `verified` still awaits client integration and acceptance criteria and remains the human's to set.
- Feature: `features/ledger/requirement.md`
- ADR: `docs/adr/ADR-001-offline-first-local-ledger.md` (Proposed, approval pending)

### Added operations (new contract surface)
- `POST /v1/parse` (`parseTransactionText`): natural-language text → `TransactionDraft`. Rules-first; draft only; `x-idempotency: safe`.
- `GET /v1/reports/summary` (`getReportSummary`): posted-only monthly income/expense/balance; `x-idempotency: safe`.
- `POST /v1/sync/push` (`pushChanges`): idempotent batch push by `change_id`; `x-idempotency: idempotency-key`; documents `409 IDEMPOTENCY_CONFLICT` and unknown-outcome recovery.
- `GET /v1/sync/pull` (`pullChanges`): cursor-paginated pull of cloud changes; `x-idempotency: safe`.

### Added schemas
- `CurrencyCode`, `ParseRequest`, `ParseResponse`, `SummaryReport`, `ChangeRecord`, `PushChangesRequest`, `PushChangesResponse`, `PullChangesResponse`, `ErrorResponse`.

### Stability / compatibility notes
- Amounts are integers in minor currency units; no float fields exist.
- Every 4xx/5xx carries a stable `code` and a `retryable` flag. `401` vs `403` boundary is reserved: this contract declares `401` only for missing/invalid bearer tokens; per-operation permission errors will be a later additive change (single-user v1 has no role matrix).
- `raw_text` never appears in responses; only `raw_text_ref` (hash) is returned.
- `ChangeRecord.payload` preserves unknown fields (`additionalProperties: true`) per `COMPAT-3`.
- `ADR-001` records the `BASE-5`/`BASE-6` exception for offline-first mode; no rule waiver is implied until a human signs it.

### Validation / replay (recorded 2026-06-24)
- `python scripts/validate_contract.py contracts/openapi.yaml` → PASS (no findings, exit 0).
- `dart analyze` on `packages/ledger_core` → No issues found.
- `dart test` on `packages/ledger_core` → 13/13 passed.
- `dart analyze` on `apps/sync_server` → No issues found.
- `python scripts/replay_contract.py ... --env local --allow-mutations` vs `http://127.0.0.1:8080` → PASS: 7 passed, 0 failed, 0 not checked.
- Scope note: `apps/sync_server` is a local in-memory replay server, not a production store. The real client uses SQLite (ADR-001); cloud PostgreSQL authority is a follow-up. Documented, not hidden.
- `info.x-contract-status` intentionally remains `draft`: approval is the human's step; `approved`/`implemented`/`verified` are not self-service.

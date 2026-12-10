# Acceptance Criteria: Personal Ledger (Neo)

These criteria are the verifiable definition of done for the backend/contract slice. They map to `AGENTS.md` rule IDs.

## AC-1 Contract first (`backend-contract-producer`, `CONF-4`)
- [ ] `contracts/openapi.yaml` is OpenAPI 3.1, status `draft`, every operation has a unique `operationId`.
- [ ] `scripts/validate_contract.py contracts/openapi.yaml` returns `PASS` (0 errors, no NOT CHECKED).
- [ ] Every mutating operation declares `x-idempotency`; non-safe ones declare `x-unknown-outcome`.
- [ ] Every documented failure has an example case under `contracts/examples/`.

## AC-2 Money correctness (`COMPAT-1`, `GOV-4`)
- [ ] Amounts are integers in minor units; no `double`/`float` used for storage (`dart test` covers CNY 15 → 1500, JPY 15 → 15, KWD 1.500 → 1500).
- [ ] CNY/USD/EUR exponent 2, JPY exponent 0, KWD exponent 3.
- [ ] A posted transaction cannot be mutated; correction creates a reversing entry (`dart test`).
- [ ] Imbalanced entries are rejected (`dart test`).

## AC-3 Natural-language draft (`RES-6`, no fake success)
- [ ] `吃饭15` → expense 1500 minor, CNY, category food, confidence ≥ 0.9, source `rule`.
- [ ] `咖啡9.9` → expense 990 minor, CNY, category coffee.
- [ ] Parser NEVER returns a posted transaction, only a draft (`dart test`).
- [ ] Low-confidence input returns `needs_clarification`, not a guessed post (`dart test`).
- [ ] `parser_version` is present on every result.

## AC-4 Offline outbox (`ADR-001`, `BASE-5` exception)
- [ ] Every local change writes an outbox row in the same transaction as the entity (`dart test` with an in-memory fake store).
- [ ] Replaying the same `change_id` twice yields one entity (`dart test` idempotency).
- [ ] Offline write is reported as `locally_committed, not_synced`, never `synced` (`dart test`).
- [ ] ADR-001 has a named approver and expiry before being marked Accepted.

## AC-5 Sync contract (`TRACE-1`, `RES-4`)
- [ ] `change_id` is a UUID and is unique server-side (contract `409 CONFLICT` case).
- [ ] `trace_id` is present on sync/reports responses (`contract examples`).
- [ ] Retry of `pushChanges` after timeout is safe (`x-idempotency: idempotency-key` + `x-unknown-outcome`).

## AC-6 Schema compatibility (`COMPAT-3`, `COMPAT-4`)
- [ ] A payload with an unknown field is preserved, not dropped (`dart test`).
- [ ] A payload missing a required field is quarantined with a recorded reason (`dart test`).
- [ ] `schema_version` is carried on change records and backups.

## AC-7 Runtime proof (`GOV-1`, §10)
- [ ] `dart analyze` passes on `packages/ledger_core`.
- [ ] `dart test` passes on `packages/ledger_core`.
- [ ] Contract validate passes; replay is attempted against a local Dart server, and any unrun case is reported as `NOT CHECKED`, not passed.

## AC-8 Non-goals are absent
- [ ] No Redis, no MQ, no vector DB dependency in `pubspec.yaml`.
- [ ] No LLM call on the default path; optional adapter is behind configuration.

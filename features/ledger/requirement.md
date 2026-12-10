# Requirement: Personal Ledger (Neo)

## 1. Goal

Build a personal bookkeeping system whose primary input surface is an Android Flutter app used offline, and whose reporting surface is a Flutter Desktop app. A reserved cloud sync service allows manual, explicit synchronization later. Natural-language input is a fast entry aid, not an authority.

## 2. Users and modes

- Single user, no collaboration in v1.
- Two clients: Android (entry-focused) and Desktop (report-focused).
- Runtime modes:
  - `offline` (default): no network required; local SQLite is the only writable store.
  - `cloud-enabled`: cloud sync available, still manual; cloud PostgreSQL becomes eventual authority.

`# ASSUMPTION: "personal use" means one human owner, no shared books, no approvals — because the user explicitly described a personal software.`

## 3. Functional requirements

### FR-1 Capture
- FR-1.1 Manual entry of expense, income, transfer.
- FR-1.2 Natural-language entry producing a **draft**, never an immediate post.
- FR-1.3 Supported examples: `吃饭15`, `咖啡9.9`, `午饭25`, `昨天打车32`.
- FR-1.4 Draft requires user confirmation before becoming a posted transaction.
- FR-1.5 Parser returns `confidence`, `needs_clarification`, `parser_version`, and `raw_text` reference.

### FR-2 Ledger
- FR-2.1 Every posted transaction has balanced entries (double-entry internally).
- FR-2.2 Posted transactions are immutable; correction uses a reversing transaction.
- FR-2.3 Amounts are integers in minor currency units. No float storage.
- FR-2.4主流货币 supported by ISO 4217 code + minor-unit exponent; JPY exponent 0, KWD exponent 3, CNY/USD/EUR exponent 2.
- FR-2.5 Exchange rates, when used, are immutable snapshots with source and date.

### FR-3 Categories and accounts
- FR-3.1 Hierarchical categories with alias table for natural-language mapping.
- FR-3.2 Accounts: cash, bank, card, e-wallet, other.
- FR-3.3 Alias-to-category mapping is controlled; a parser may only suggest an existing category or propose a new one for user confirmation.

### FR-4 Offline and sync
- FR-4.1 Offline mode is the default. Manual sync button triggers synchronization.
- FR-4.2 Every local change writes to a durable outbox in the same transaction.
- FR-4.3 Sync is idempotent via `change_id`.
- FR-4.4 Conflicts are recorded and surfaced, never silently resolved.
- FR-4.5 Cloud, when enabled, is eventual authority; local data is a replica.

### FR-5 Reports
- FR-5.1 Month summary: income, expense, balance.
- FR-5.2 Category breakdown.
- FR-5.3 Daily trend.
- FR-5.4 Account balances.
- FR-5.5 CSV export.
- FR-5.6 Reports are computed from posted transactions only; drafts never affect totals.

### FR-6 Natural-language parsing strategy
- FR-6.1 Rules first (regex + alias dictionary + date words), zero network, zero cost.
- FR-6.2 LLM fallback is optional, user-enabled, time-bounded, budget-capped, and produces only drafts.
- FR-6.3 A model cannot choose the user identity, cannot execute writes, and cannot generate SQL.
- FR-6.4 Parser output must be schema-validated; validation failure routes to manual confirmation.

### FR-7 Data protection
- FR-7.1 Full JSON backup export and import.
- FR-7.2 Schema version recorded with every backup and every record that changes shape.
- FR-7.3 Missing required fields in historical data are quarantined, not silently defaulted.

## 4. Non-goals (v1)

- No Redis, no message queue, no vector database.
- No multi-user, no family sharing, no approvals.
- No bank auto-sync, no investment accounts, no tax reporting.
- No automatic LLM posting.
- No automatic background sync.

## 5. Acceptance criteria summary

See `features/ledger/acceptance-criteria.md`.

## 6. Assumptions

- `# ASSUMPTION: the user accepts device-local durability risk while offline — ADR-001 records the risk and rollback.`
- `# ASSUMPTION: "mainstream currencies" means ISO 4217 codes with correct minor-unit exponents; no historic currency redenomination logic in v1.`
- `# ASSUMPTION: Chinese and English natural-language input are both in scope; other languages only through optional LLM fallback.`

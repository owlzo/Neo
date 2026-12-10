# AGENTS.md — System Design & Engineering Constraints

> **Status:** Strictly binding (normative).
> **Applies to:** every module design, code change, refactor, review, and AI-assisted development task in this repository.
> **Primary reader:** a coding agent that must decide, without further interpretation, whether a change is compliant. Humans read it second.
> **Objective:** no toy-grade code. Ship systems that are cohesive, loosely coupled, deterministic under asynchronous concurrency, and engineered with taste.

---

## 0. How to read and apply this document

**0.1 Keyword semantics (RFC 2119).**
`MUST` / `MUST NOT` = hard gate. Violation fails review and CI.
`SHOULD` / `SHOULD NOT` = default. Deviation requires a stated reason in the PR description.
`MAY` = optional, no justification needed.

**0.2 Rule IDs are stable.** Each rule carries an ID (`CONF-2`, `RES-4`, …). Cite IDs in commit messages, PR descriptions, review comments, and code comments where a rule is implemented. Do not renumber or reuse IDs.

**0.3 Precedence when rules conflict.** In descending order:
1. Safety / fail-closed requirements
2. Consistency and data-integrity requirements
3. This document
4. Repository-local conventions
5. Your own defaults or preferences

If a higher tier overrides a lower tier, apply the higher tier and record the conflict in the PR.

**0.4 When the specification is silent or ambiguous.** Implement the narrowest correct behaviour, mark it in code with `# ASSUMPTION: <what> — <why>`, and surface the assumption in your completion report. Never silently choose a more permissive default. Never widen a trust boundary to make a test pass.

**0.5 Truthfulness over completion.** Do not claim work you did not verify. If you did not run a test, say so explicitly. Fabricated success is the most damaging defect class in this repository — worse than an honestly reported failure.

**0.6 Compliance is self-checked before "done".** Run §10 before reporting a task complete. A task is not complete because code was written; it is complete when §10 passes or its gaps are named.

---

## 1. Core articles (non-negotiable)

**GOV-1 — Testable, observable, drillable.**
A constraint that exists only in prose does not exist. Every hard rule MUST have (a) an automated test, (b) a metric, log, or trace field that proves it at runtime, and (c) a rehearsal path (drill, fault injection) that exercises it. If you cannot test, observe, and drill a rule, the design is incomplete, not the rule.

**GOV-2 — Every exception goes through an ADR/RFC.**
No rule is waived by conversation, tribal knowledge, or "just this once". An exception MUST be recorded as an ADR/RFC containing: the risk accepted, the rollback plan, a named owner's approval, and an expiry date. On expiry the exception lapses to the **restrictive** default, never the permissive one, and is queued for automatic re-review.

**GOV-3 — Runtime code is immutable.**
Safety caps, timeouts, retry counts, and budget thresholds are **controlled configuration**: versioned, shipped with the release, and audited. They MUST NOT be mutated at runtime by request handlers, admin endpoints, agents, or environment drift. Changing them is a release, with review.

**GOV-4 — Failures are isolated; success is never faked.**
Failure of one task MUST be contained to that task; the main process MUST NOT crash because a single task raised. Isolation is never an excuse for lying: a failed or partially completed task MUST be reported as failed. Safety- and consistency-critical paths MUST fail closed — deny, stop, and report, rather than proceed optimistically.

**GOV-5 — Gates enforce this document.**
CI and the release gate MUST verify that the key constraints in this document are present and structurally valid in the codebase — not merely that a linter passed. A rule with no gate is a suggestion.

---

## 2. Background: why 12-factor matters here (non-normative)

The Twelve-Factor App is the reference model for deployable, scalable, host-independent services. This project adopts its core discipline from day one so the system is born with sound engineering genetics and is unusually friendly to human–AI co-development. Section mapping:

| Factor | Concern | Section |
|---|---|---|
| I. Codebase | one repo, many deploys | §3 |
| II. Dependencies | explicit, isolated | §6 |
| III. Config | config in the environment | §5, §8 |
| IV. Backing services | pluggable attached resources | §6 |
| VI. Processes | stateless, share-nothing | §3, §9 |
| VIII. Concurrency | controlled horizontal scaling | §7, §8 |
| IX. Disposability | fast start, graceful stop | §4, §8 |
| X. Dev/prod parity | small environment gap | §5 |
| XI. Logs | event streams, not files | §4, §7 |

---

## 3. Layered architecture & single codebase (Factors I, VI)

**BASE-1 — One codebase, many deploys.** One repository, one service tree, one build artifact per deployable. MUST NOT fork a module by copy-paste between services; extract a shared package instead. Divergent copies of the same logic are a defect, not a convenience.

**BASE-2 — One-way dependency direction.** Interfaces/entrypoints → application/use-cases → domain → infrastructure adapters. The domain layer MUST NOT import infrastructure, frameworks, ORM models, or transport types. Enforce mechanically with an import-linter or equivalent in CI; do not rely on review.

**BASE-3 — Explicit module boundaries.** Each module exposes a public surface (its package `__init__` / index). Everything else is private. Cross-module access to internals, or reaching through one module to another module's dependencies, MUST NOT happen.

**BASE-4 — Layer skipping is forbidden.** A transport handler MUST NOT call infrastructure directly to bypass the use-case layer "for speed". If the use-case layer is in the way, fix the layer, not the rule.

**BASE-5 — Stateless, share-nothing processes.** No in-memory state that another replica needs. No authoritative state on local disk. No filesystem locks or local files as a coordination mechanism between processes.

**BASE-6 — Durable state is external.** All persistent data lives in backing services (database, object store, queue), addressed by configuration (§5). A process can be killed and restarted at any moment without losing more than the documented RPO.

---

## 4. Lifecycle & disposability (Factor IX, plus XI flush)

**Premise.** `SIGKILL` cannot be caught. Never promise "zero loss on force kill". Bound the loss instead: transactions, idempotency keys, durable queues/outbox so that the worst case is *recoverable*, not *corrupt*.

**LIFE-1 — One lifecycle contract for every stateful component.**
Every component that holds state, an external connection, or background work — connection pools, resident workers, agent memory stores, timers, thread/coroutine pools, HTTP clients, message consumers, cache clients — MUST implement a single lifecycle contract (a shared base class where the language supports it) and register with the container/registry. It MUST provide `on_init()` and `on_destroy()`, both idempotent, timeout-bounded, and exception-isolated, and MUST expose the states `INITIALIZING / READY / DRAINING / DESTROYING / DESTROYED`.

**LIFE-2 — Init failure rolls back; destroy never allocates.**
If `on_init()` fails, release every already-acquired resource in reverse order. `on_destroy()` MUST NOT acquire new resources; its failures MUST be logged and alerted but MUST NOT block the destruction of other components. Releasing critical resources via GC, finalizers, or `__del__` is forbidden.

**LIFE-3 — Signal handling is trivial by design.**
The main entrypoint MUST register handlers for `SIGTERM` and `SIGINT` (plus `SIGBREAK` where available). A handler MUST only set a shutdown flag/event — no blocking IO, no complex cleanup, no non-async-safe calls. The shutdown sequence runs in the main loop. A second signal arriving mid-shutdown MUST be logged and terminate immediately. Exit code `0` for graceful shutdown, non-zero for timeout or error.

**LIFE-4 — Ordered graceful shutdown.**
Execute in this order under a single total shutdown timeout that is **shorter than the platform grace period** (e.g. Kubernetes `terminationGracePeriodSeconds`):

1. **Stop accepting work.** Fail readiness / cooperate with `preStop`; stop HTTP accept, pause queue consumers, stop workers claiming tasks, return retryable rejections for new work.
2. **Drain.** Wait up to `DRAIN_TIMEOUT` for in-flight agent reasoning/requests to finish; propagate cancellation and deadline; on timeout, cancel/interrupt and record unfinished task IDs and the resulting RPO.
3. **Settle state.** Commit or roll back open write transactions; flush agent memory/checkpoints; stop timers; stop producers and consumers; stop pool lending, wait for returns, force-close on timeout.
4. **Destroy in reverse topological order.** Call `on_destroy()` per component with individual timeouts and exception isolation. Flush and close log/metric sinks last.
5. **Never wait forever.** After the total timeout, force exit and alert.

**LIFE-5 — Fast, clean startup.**
Startup MUST be timeout-bounded. A failed or timed-out startup MUST release acquired resources in reverse order. Liveness and readiness MUST be separate probes; readiness becomes true only after dependencies are warm; no business work is accepted before readiness.

**LIFE-6 — Observability and drills.**
Expose: in-flight task count, shutdown duration, per-component destroy failures, unfinished task count, deserialization failure rate. Run a periodic `SIGTERM` graceful-shutdown drill and fault injection. Acceptance: tests cover init-failure rollback, the `SIGTERM` path, drain-timeout cancellation, and destroy-exception isolation.

---

## 5. Configuration separation (Factors III, X)

**CONF-1 — Zero hardcoding.** No IP addresses, ports, API keys, model names, endpoints, or business control switches (max retries, batch sizes, feature flags) in source code.

**CONF-2 — Single configuration source.** All configuration MUST be read from environment variables. Local development uses a `.env` file, which MUST be listed in `.gitignore`.

**CONF-3 — Committed template.** The repository MUST contain `.env.example` declaring every required key with a safe placeholder or documented default. It MUST NOT contain real credentials.

**CONF-4 — Validate at boot, fail fast.** Configuration is parsed once at startup into a typed, schema-validated object. Missing required keys fail startup with a precise, actionable message naming the key and the environment. Do not fail lazily at first use.

**CONF-5 — Read config at the edge.** Configuration enters the system at the composition root and is passed down as typed values. Scattered `os.environ` / `process.env` reads deep inside domain or business code are forbidden.

**CONF-6 — Secrets never leak.** Secrets MUST NOT appear in logs, error messages, traces, metrics labels, exception reprs, or crash dumps. Redaction happens at the logging boundary, not at each call site.

**CONF-7 — Dev/prod parity.** Every environment uses the same *kind* of adapter (same database engine family, same queue semantics). Using an in-memory stand-in is allowed only for a stub explicitly selected by configuration, and any behavioural divergence MUST be documented.

**CONF-8 — Config changes are releases.** Changing a safety cap, timeout, retry budget, or budget threshold follows GOV-3. No ad-hoc runtime mutation, no editing production environment variables as an operational shortcut.

---

## 6. Dependencies & constructor injection (Factors II, IV)

**DEP-1 — Exact versions, locked.** Every third-party dependency MUST be declared with an exact version and locked in a committed lockfile. Floating ranges (`^`, `~`, `*`, `>=`) in application dependency declarations are forbidden. One package manager per project.

**DEP-2 — No implicit system dependencies.** The application MUST NOT rely on globally installed binaries, OS packages, or paths present only on a developer's machine. The contract is the container image or a documented, idempotent setup script.

**DEP-3 — Backing services are attached resources.** LLM APIs, databases, caches, queues, and object stores are pluggable resources addressed by configuration. Business classes MUST NOT instantiate clients themselves.

**DEP-4 — Constructor injection.** Any class that reads or writes external resources MUST receive its clients through the constructor (`__init__`). No self-instantiation, no module-level singletons, no service locator — the composition root is the only place that wires concretes.

**DEP-5 — Programme against contracts.** Injected types SHOULD be abstract base classes or protocol/interface definitions so tests can substitute a mock without patching. Concrete adapters are constructed only at the composition root.

**DEP-6 — Every boundary has an adapter.** Domain code never sees an SDK type, a raw HTTP response, or a vendor error. Translate at the adapter; keep vendor specifics out of the core.

**DEP-7 — New dependency = a decision.** A PR adding a dependency MUST justify it on size, licence, maintenance status, and CVE surface, and state why the standard library or an existing dependency is insufficient.

---

## 7. Explicit tracing & controlled concurrency (Factors VIII, XI)

**Premise.** Prefer visible data structures over implicit context magic. In multi-agent asynchronous interaction, the trace must never be lost and runaway broadcast loops must be structurally impossible — not merely discouraged by a prompt.

**TRACE-1 — Message contract.** Every payload passed between modules and agents MUST be a `Message` structure with a mandatory `trace_id`. Entry requests generate a UUID; derived messages MUST propagate the ancestor's `trace_id` and set `parent_id`/`span_id` for hierarchy. The message schema is versioned (§9).

**TRACE-2 — No unconstrained broadcast.** An agent MUST NOT publish to a global message bus on its own initiative. All multi-agent interaction is mediated by a central orchestrator/router that owns shared state and scheduling.

**TRACE-3 — Round-table topology.** An agent's response is an *event* explicitly returned to the orchestrator. Only the orchestrator decides whether to fan out concurrently (e.g. `asyncio.gather`) or pipe sequentially. Agents MUST NOT call each other directly.

**TRACE-4 — Logs are bound to traces.** Every log line MUST carry the current `message.trace_id` as its leading tag (`[trace_id=…]`) and be emitted as structured data with stable field names. Trace-less log statements are forbidden in request-scoped and agent-scoped code.

**TRACE-5 — Concurrency is explicit and bounded.** Every fan-out declares a concurrency limit; every coroutine/task has an owner and a deadline; nothing is fire-and-forget without a supervisor that can observe and cancel it. Unbounded `gather` over user-sized collections is forbidden.

**TRACE-6 — Cancellation propagates.** `CancelledError` / cancellation signals MUST NOT be swallowed by broad `except` blocks. Cleanup on cancellation is bounded and idempotent.

---

## 8. Resilience & cost control (Factors III, VIII, IX, XI)

**RES-1 — Hard iteration and cost circuit breaker.** Every ReAct loop, custom loop, or multi-agent round-robin MUST have an **absolute** safety cap that business configuration cannot bypass. Default `MAX_STEPS=10`; business config MAY lower it; raising the absolute cap requires release review. Step accounting MUST cover LLM calls, tool calls, loop iterations, agent turns, retries, and spawned sub-agents.

**RES-2 — Task-level budgets.** Every task has wall-clock, token, and cost budgets. On breach: terminate the task, snapshot the context for diagnosis, alert, and optionally hand off to a human. Continuing to call the model after a breach is forbidden.

**RES-3 — No-progress detection.** N consecutive steps with identical (tool, arguments, observation) — or a repeating state hash — MUST terminate the task and alert.

**RES-4 — Retry classification.** Retry only idempotent operations or explicitly retryable errors (network timeout, 429, 5xx). MUST NOT blind-retry 4xx client errors (validation, auth, business rules). Non-idempotent writes require an idempotency key or an outbox pattern.

**RES-5 — Every external call is time-bounded.** Connect, read, and total deadlines are mandatory for network, model, and tool calls. Backoff is exponential with random jitter, capped by maximum wait, maximum attempts, and a total retry budget. Retries count against `MAX_STEPS` and the cost budget. A circuit breaker MUST prevent retry storms. Infinite retry and retry-amplified billing are forbidden.

**RES-6 — Graceful degradation is explicit.** When retries are exhausted or a core dependency fails, there MUST be a defined fallback: cached result, local rules, read-only mode, queueing, a typed user-facing error, or human takeover. Safety- and consistency-critical paths MUST fail closed; no fake success. Every degradation MUST be tagged, alerted, and audited — never silently swallowed. Task failure stays isolated; the process stays up.

**RES-7 — Budget and concurrency tiers.** Configure at least task-level and global budgets (tokens, money, call count, wall-clock); add tenant-level where the business requires. Configure concurrency caps, rate limits, model-routing downgrade, and cache policy. Audit entries are redacted per CONF-6.

**RES-8 — Immutability of limits.** Per GOV-3, `MAX_STEPS`, retries, timeouts, and budgets are versioned release configuration. CI MUST verify they exist and are sane (positive, non-null, within allowed ranges) before a release can proceed. Acceptance: tests cover cap breach, retry exhaustion → fallback, budget breach, no-progress detection; drills verify alerting and audit records.

---

## 9. Schema backward compatibility (Factor VI)

**COMPAT-1 — Versioned, non-destructive by default.** Fields already live in an authoritative store MUST NOT be deleted, renamed, or retyped directly. A change requires `schema_version` and this sequence: add the new field → dual write → read-old fallback → migration script → canary → documented rollback. Deprecated fields are marked `deprecated` and removed only after the compatibility window, with approval and confirmation that no reader depends on them.

**COMPAT-2 — Caches are not authoritative.** Rebuildable stores (Redis and similar) follow a different rule from the authoritative store, but cache keys MUST be versioned to prevent old code reading a new structure, and a cache MUST NEVER be the sole source of truth.

**COMPAT-3 — Tolerant, defaulted parsing.** When deserializing historical records, new fields use explicit business defaults, controlled `None`, or `default_factory`. A missing *required* field MUST NOT be silently defaulted — migrate it or quarantine the record. Type changes, new enum members, and unknown fields need declared fallback strategies; preserve unknown fields where the format allows.

**COMPAT-4 — One parse layer, isolate the bad record.** Deserialization exceptions are caught in a single boundary: one corrupt record is quarantined with an alert and MUST NOT take down the process; a *core* record MUST NOT be silently skipped. Monitor missing-field rate, default-value rate, and deserialization failure rate — a high default-value rate must not be allowed to mask data corruption.

**COMPAT-5 — Compatibility tests and migrations.** Maintain fixtures for: old data, new data, unknown fields, a newly added enum member, null, and type change. Migration scripts MUST be idempotent, reversible, and preceded by a backup. Use a schema registry or contract tests. Forward compatibility (old code reading new data) is declared per case, not assumed. Acceptance: CI runs the schema-compatibility suite; a migration and rollback rehearsal is completed before release.

---

## 10. Agent self-check before reporting "done"

Run this list against every change. Report the result honestly, including items you could not verify.

**Architecture**
- [ ] Dependency direction holds; no domain → infrastructure imports (`BASE-2`).
- [ ] No cross-module access to internals; public surface respected (`BASE-3`).
- [ ] No new process-local authoritative state (`BASE-5`).

**Configuration & dependencies**
- [ ] Every new knob comes from the environment, validated at boot (`CONF-1`, `CONF-4`).
- [ ] `.env.example` updated; no secret in code, tests, fixtures, or logs (`CONF-3`, `CONF-6`).
- [ ] New dependencies pinned and justified (`DEP-1`, `DEP-7`).
- [ ] External clients injected, not instantiated (`DEP-4`).

**Runtime behaviour**
- [ ] New stateful component implements the lifecycle contract (`LIFE-1`, `LIFE-2`).
- [ ] Shutdown path still ordered and within the grace period (`LIFE-4`).
- [ ] Startup failure releases resources (`LIFE-5`).

**Tracing & concurrency**
- [ ] `trace_id` generated at the entrypoint and propagated (`TRACE-1`).
- [ ] No direct agent-to-agent call; orchestration stays central (`TRACE-3`).
- [ ] Fan-out has a concurrency limit and deadlines (`TRACE-5`).
- [ ] New log lines carry the trace tag and structured fields (`TRACE-4`).

**Resilience**
- [ ] `MAX_STEPS` and budgets still bound every loop, including new sub-agents (`RES-1`, `RES-2`).
- [ ] New external calls have timeouts and classified retries (`RES-5`).
- [ ] Failure paths degrade explicitly or fail closed; no fake success (`RES-6`, `GOV-4`).

**Data**
- [ ] No destructive change to live fields; migration path documented (`COMPAT-1`).
- [ ] New fields parse with explicit defaults; bad records are isolated (`COMPAT-3`, `COMPAT-4`).

**Proof**
- [ ] Tests added for the failure paths, not only the happy path.
- [ ] Metrics/logs exist for anything that can silently degrade (`GOV-1`).
- [ ] Stated what was actually run, with results — or stated what was not (`0.5`).

**Completion report format.** When you report a task as done, state: (1) rule IDs implemented or affected, (2) tests added and the exact commands run with their results, (3) assumptions made under `0.4`, (4) known gaps or follow-ups, (5) anything you could not verify.

---

## 11. Exceptions and acceptance gates

**11.1 Exception process.** Any deviation from a `MUST` rule requires an ADR/RFC with: the rule ID, the risk accepted, blast radius, rollback plan, named approver, and expiry date. On expiry the exception lapses to the restrictive default and enters automatic re-review. An undocumented deviation found in review is a defect to fix, not an exception to ratify.

**11.2 Acceptance gates.** The following MUST be verifiable, not asserted:

| Area | Gate |
|---|---|
| Layering | import-linter / dependency-direction check in CI (`BASE-2`) |
| Config | boot-time schema validation; `.env.example` diff check (`CONF-3`, `CONF-4`) |
| Lifecycle | graceful-shutdown drill on `SIGTERM`; init-failure rollback test (`LIFE-4`, `LIFE-6`) |
| Concurrency | bounded fan-out assertion; trace propagation test (`TRACE-1`, `TRACE-5`) |
| Cost control | budget-breach and step-cap tests; no-progress detection test (`RES-1`, `RES-8`) |
| Retry | retry-classification test; exhaustion → fallback test (`RES-4`, `RES-6`) |
| Schema | schema-compatibility suite; migration and rollback rehearsal (`COMPAT-5`) |
| Resilience | chaos / fault injection on the primary dependency |

**11.3 Observability floors.** The system MUST expose, with alerts attached: shutdown duration, in-flight tasks, unfinished tasks, destroy failures, retry counts, circuit-breaker trips, budget breaches, degradations, and deserialization failure rate.

**11.4 Auditability.** Safety caps, budgets, retries, degradations, circuit-breaker trips, and human takeovers MUST be auditable after the fact, with sensitive values redacted (CONF-6). An action that cannot be reconstructed from the audit trail did not happen — and must not be treated as authorized.

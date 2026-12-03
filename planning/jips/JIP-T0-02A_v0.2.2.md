# JIP-T0-02A v0.2.2 — Durable Domain Outbox and Tenant-Bound Delivery Substrate

**Status:** DRAFT, awaiting explicit owner approval after independent review and the orchestrator gate. TICK-72 and its dependents remain non-READY pending §24.
**Roadmap:** T0, Tenant-scoped GA pending sale
**Increment:** T0-02A platform prerequisite only
**Plane discovery:** TICK-65
**Resolved authority gaps:** TICK-66 (job envelope) and TICK-88 (shared Oban queue)
**Open authority gaps:** TICK-72 persisted error representation and paired Basic gate, and AshOban capability signatures. See §24.
**Successor to:** [JIP-T0-02A v0.2.1](JIP-T0-02A_v0.2.1.md). Its historical approval remains on record. The new authority makes it and its derivative SPEC v0.1.0 stale for execution.
**Refresh scope:** Reconcile the TICK-88 authority repair and merged technical prerequisites within the existing implementation boundaries.

## 1. Objective

Establish the smallest reusable Ash-native durable domain-event outbox and delivery substrate required before implementing root Occurrence creation.

This increment creates no product event producer and no production delivery mapping. Its purpose is to make the later producer transaction capable of atomically committing domain state and a canonical durable event, then delivering that event at least once through a tenant-bound AshOban worker without tenant-wide scanning, ordering overtakes, duplicate emission within EVT-1 dedupe windows, or silent job-loss gaps.

T0-02A must be merged and verified before T0-02B may implement OccurrenceAdmissionPolicy persistence plus root `EVT-2.create_occurrence` and `ticketing.occurrence.created.v1` emission.

## 2. Fresh baseline and governing evidence

The installed authority snapshot is [main@ad5a7fd](https://github.com/Carpe-Diem-Media/ticketing/commit/ad5a7fdf44bc8185be2b0af9d182d8c4bf2b256c), verified on 2026-12-03. [PR #76](https://github.com/Carpe-Diem-Media/ticketing/pull/76) merged at this SHA and resolved TICK-88. CANON generation provenance is `9edfd3f43af61c6c476263552a1488fcf6cb2224`. The active tracer's historical implementation baseline is `9bbec7e5c926f8036ef32e261fbeb8ae9377e0ac`. The [ROADMAP](../../authority/planning/ROADMAP.md) and [active T0 tracer](../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) still place T0 next.

The implementation baseline is [main@2e50ccc](https://github.com/Carpe-Diem-Media/ticketing/commit/2e50ccc30d519ed28979e89752d3d7366b0aa616). [PR #64](https://github.com/Carpe-Diem-Media/ticketing/pull/64) merged TICK-71, which is Done per the orchestrator's Plane handoff. It added `Ticketing.Outbox.EventDescriptor`, `Ticketing.Outbox.CanonicalJSON` and the pinned runtime EVT-1 3.0.0 registry, with focused tests. Its prerequisite edge to TICK-74 is satisfied. The authority tree is identical to the authority snapshot above.

| Authority | Installed version | Relevance |
|---|---:|---|
| CANON-1 | 2.0.21 | Canonical suite pinning |
| EVT-1 | 3.0.0 | Event envelope, registry, dedupe and ordering |
| EVT-2 | 3.1.0 | Future occurrence event and producer semantics |
| TEN-1 | 2.0.2 | Tenant boundary, FORCE RLS and the table-specific queue exception |
| IAM-1 | 4.2.0 | Actor and capability model |
| IAM-2 | 1.5.0 | Authorization support |
| ERR-1 | 2.0.1 | Error registry and persisted job error shape |
| OBS-1 | 2.9.1 | Tracing, metrics and logs |
| LOCKS-1 | 3.0.0 | Concurrency and tenant-partitioned uniqueness |
| OBQC-1 | 2.3.0 | Tenant-safe jobs, internal queue storage and replication |
| DATA-1 | 2.0.3 | Export-job IDs-only arguments and size cap |

CANON-1, TEN-1 and OBQC-1 are the only version changes introduced by PR #76. TEN-1 and OBQC-1 pin one another's new minimums. EVT-1 3.0.0 remains installed, with contract artifact SHA-256 `8c49bdee785f70cd26cece299f7251a854eaa7c2de4ca34fe2904a48024db0bf`. The installed test gates `TEN-1-GATE-146` and `OBQC1-QUEUE-STORAGE-001` define the downstream queue evidence.

SEC-04 and MAINT-02 are merged. MAINT-02's [handoff](../../ticketing/docs/handoffs/JIP-T0-MAINT-02.md) records the 18.7 acceptance baseline, temporary workstation skew, TICK-86 and TICK-87. Plane status is limited to the handoff evidence supplied for this draft. TICK-88 is Done and TICK-72 is Planning. Confirm current dependencies and affected child scope in Plane before readiness. This draft makes no disposition for the separate TICK-68 incident.

A material change in authority, tracer, implementation baseline or prerequisites requires another freshness check before work advances.

## 3. Technical baseline and capability decisions

Current application baseline is Elixir 1.20.4 / OTP 29.1.2, Phoenix 1.8.17, LiveView 1.2.15, Ash 3.39.0, AshPhoenix 2.3.26, AshPostgres 2.16.0, Ash SQL 0.8.9, Ecto 3.14.3, Ecto SQL 3.14.0, Postgrex 0.22.4 and Phoenix.HTML 4.4.0. Bandit is 1.15.0, DNSCluster 0.3.1, Tailwind wrapper 0.5.2 and Tailwind CSS binary 4.3.5. PostgreSQL 18.7 is the approved acceptance baseline. The workstation-only 18.6 skew exception ends on 2026-12-17 and cannot satisfy the 18.7 RLS and upsert gates. MAINT-02 owns the workstation follow-up. AshOban and Oban are still absent from the lockfile.

| Capability | Decision | Reason |
|---|---|---|
| Ash 3.39.0 | ADOPT existing | Merged SEC-04 baseline. It satisfies the AshOban 0.10.3 declared Ash range. |
| AshPostgres 2.16.0 | ADOPT existing | Accepted merged maintenance baseline; requires Ash >= 3.37.6 and Ash SQL >= 0.8.9 |
| AshOban 0.10.3 | PREREQUISITE + ADOPT | OBQC-1 2.3.0 profiles this exact capability and source behavior |
| Oban 2.24.x, reviewed candidate 2.24.2 | PREREQUISITE + ADOPT as direct dependency | Ticketing will own Oban configuration, migration and job infrastructure |
| Elixir 1.20.5 | DEFER | Patch maintenance; not required by AshOban 0.10.3 |
| AshPhoenix 2.3.26 | ADOPT existing | Already merged through separately approved maintenance; no new outbox capability adopted |
| Tenant-wide AshOban scheduler | REJECT for tenant-scoped outbox work | Contradicts current TEN-1 / OBQC tenant boundary |
| Tenantless scheduled-action fan-out | REJECT for tenant-scoped outbox work | Same reason |
| Hand-written ad-hoc Oban delivery worker | REJECT | OBQC requires participating Ash side-effect workflows to use AshOban |
| External event broker | DEFER | Canonical authority does not select one and 02A ships no production mapping |

No dependency upgrade beyond adding the approved AshOban and Oban prerequisites may be hidden in implementation.

## 4. Reference repositories

`Store_Blueprint_Hardening@949821ac589addb6e595f6333370ed65cf8d5ef7`

Classification:

- Durable row, indexing, idempotency and retry operational patterns: **ADAPT**.
- Event/email-specific schema semantics: **REFERENCE_ONLY**.
- Hand-written `Oban.Worker` delivery implementation: **REFERENCE_ONLY / MUST NOT be copied as the 02A execution model**.

`LiveFrames@ed0f0e152828b931e85ab255b582485246065f7d`

Classification: **NOT_APPLICABLE**. T0-02A has no frontend/UI surface.

On 2026-12-03, both reference main SHAs were checked. Store's email outbox and deliver/reclaim workers match the files reviewed at `db291befdd22fdc2591bfd33cf4273e6a0510762`. The delivery worker remains a hand-written `Oban.Worker`, so it does not demonstrate the certified generated trigger or the new queue storage proofs. LiveFrames main remains at the prior SHA. No reference source was copied.

References never override canonical authority.

## 5. Scope

T0-02A includes:

1. `Ticketing.Outbox` Ash Domain.
2. Tenant-scoped `Ticketing.Outbox.OutboxEvent`.
3. Tenant-scoped `Ticketing.Outbox.OutboxDedupeKey`.
4. Tenant-scoped `Ticketing.Outbox.OutboxStreamCursor`.
5. Static event-descriptor and delivery-handler interfaces.
6. Same-transaction dedupe reservation, ordering-sequence allocation, event persistence and durable AshOban job insertion.
7. Tenant-bound AshOban delivery execution.
8. Explicit outbox lifecycle, claim lease and generation fencing.
9. EVT-1 finite-window dedupe enforcement.
10. Monotonic ordering enforcement.
11. Retry, recovery-required and governed internal replay.
12. Oban/AshOban dependency, migration and runtime configuration.
13. RLS, authorization, telemetry, tests and implementation documentation.

## 6. Explicit non-goals

T0-02A MUST NOT implement:

- `OccurrenceAdmissionPolicy`;
- `EVT-2.set_occurrence_admission_policy`;
- `Occurrence`;
- `EVT-2.create_occurrence`;
- Event publication;
- occurrence sales opening;
- pricing, offers, inventory or checkout;
- payment behavior;
- `ticketing.occurrence.created.v1` production registration in application code;
- any other production event-to-handler mapping;
- a no-op handler presented as successful delivery;
- an external broker selection;
- a tenant-wide scheduler;
- tenantless fan-out;
- a new cross-tenant privileged database role;
- an operator-facing replay API/UI;
- unrelated dependency upgrades.

Zero production event mappings MUST exist at the end of this increment.

## 7. Decision classification

| Decision | Classification |
|---|---|
| Events are outbox-driven and committed atomically with producer mutation | CONTRACT_LOCKED |
| Tenant scoping, `org_id`, FORCE RLS and transaction-local tenant context | CONTRACT_LOCKED |
| EVT-1 event envelope and registry metadata | CONTRACT_LOCKED |
| Event-specific finite dedupe windows | CONTRACT_LOCKED |
| Replay within dedupe window → `EVT_IDEMPOTENCY_REPLAY` | CONTRACT_LOCKED |
| Registry ordering-key semantics | CONTRACT_LOCKED |
| At-least-once delivery | CONTRACT_LOCKED |
| AshOban 0.10.3 generated envelope and tenant restrictions | CONTRACT_LOCKED |
| Canonical queue/retry restrictions | CONTRACT_LOCKED |
| Shared queue classification, framework-only access, tenant uniqueness, persist-or-rollback, sanitized job records and replication bounds | CONTRACT_LOCKED by TEN-1, OBQC-1, ERR-1, LOCKS-1 and DATA-1 |
| `Ticketing.Outbox` domain and three-resource persistence model | IMPLEMENTATION_LOCKED by approved JIP |
| Finite-window dedupe resource using expiry-aware DB upsert | IMPLEMENTATION_LOCKED |
| Cursor with last-enqueued and last-delivered sequence | IMPLEMENTATION_LOCKED |
| Claim-generation fencing | IMPLEMENTATION_LOCKED |
| Static dispatcher/handler behavior | IMPLEMENTATION_LOCKED |
| `integrations` queue for primary durable event delivery | IMPLEMENTATION_LOCKED |
| Exact internal helper/file layout not named here | IMPLEMENTATION_FREE |
| Exact nonsemantic index/constraint names | IMPLEMENTATION_FREE |
| Production sink/transport | DEFERRED to producer JIP |
| Preserve failure after successful generated final-error recovery with `on_error_fails_job? true` | IMPLEMENTATION_LOCKED in this draft, pending approval |
| Persisted ERR-1 representation and paired Basic evidence | AUTHORITY_GAP, TICK-72 prerequisite in §24 |
| Literal loaded AshOban capability signatures and verifier path | AUTHORITY_GAP, TICK-72 prerequisite in §24 |

Any implementation discovery that changes a locked decision requires stop → re-Grill → JIP amendment/reapproval.

## 8. Resource ownership and interfaces

### 8.1 Domain

`Ticketing.Outbox`

The domain owns all durable event-delivery infrastructure. Product domains do not own or directly mutate outbox tables.

The product-facing internal interface is:

`Ticketing.Outbox.enqueue/…`

It is a governed internal application interface, not a public API endpoint.

Later producer actions must invoke it inside the producer's governed transaction.

### 8.2 `OutboxDedupeKey`

Purpose: enforce each EVT-1 event type's finite dedupe window without imposing permanent uniqueness on retained historical `OutboxEvent` rows.

Core persisted fields:

- `org_id`
- `event_type`
- `dedupe_key_sha256`
- `active_until_utc`
- `reserved_outbox_event_id`
- database-generated timestamps

Identity / DB constraint:

`(org_id, event_type, dedupe_key_sha256)` MUST be unique.

`dedupe_key_sha256` is lowercase 64-character SHA-256 hex.

The reservation action uses an Ash create/upsert. Conflict replacement is allowed only when:

`active_until_utc <= database_now`

The accepted reservation atomically writes the new active-until value and proposed outbox-event identity.

If an unexpired row already exists, enqueue fails:

`ERR_CONFLICT / EVT_IDEMPOTENCY_REPLAY`

This applies even when the replayed payload is byte-identical.

At the exact expiry boundary, `database_now >= active_until_utc` means the previous dedupe window has expired and a new reservation may succeed.

No permanent uniqueness is imposed on `OutboxEvent` dedupe values.

### 8.3 `OutboxStreamCursor`

Purpose: allocate deterministic per-stream delivery sequence and prevent later events from overtaking an earlier non-delivered event.

Core persisted fields:

- `org_id`
- `ordering_key_sha256`
- `last_enqueued_sequence`
- `last_delivered_sequence`
- database-generated timestamps

Identity / DB constraint:

`(org_id, ordering_key_sha256)` MUST be unique.

Invariants:

`last_enqueued_sequence >= 1`

`0 <= last_delivered_sequence <= last_enqueued_sequence`

Sequence allocation uses one concurrency-safe Ash upsert:

- absent cursor → `last_enqueued_sequence = 1`, `last_delivered_sequence = 0`;
- existing cursor → atomically increment `last_enqueued_sequence`;
- returned value becomes the new `OutboxEvent.ordering_sequence`.

Acknowledgement advances `last_delivered_sequence` only with CAS:

current `last_delivered_sequence == event.ordering_sequence - 1`.

The cursor is not deleted when historical events are later purged; otherwise monotonic sequence could reset.

### 8.4 `OutboxEvent`

Core immutable event fields:

- `org_id`
- `outbox_event_id` UUIDv7
- `cloud_event_id` UUIDv7
- `specversion`
- `source`
- `event_type`
- `event_time_utc`
- `datacontenttype`
- `topic`
- `registry_version_sha`
- `trace_id`
- `request_id`
- `data` JSONB
- `dedupe_key_sha256`
- `dedupe_window_seconds`
- `dedupe_active_until_utc`
- `ordering_key_sha256`
- `ordering_sequence`

Mutable delivery fields:

- `state`
- `claim_generation`
- `claim_job_id`
- `claimed_at_utc`
- `lease_expires_at_utc`
- `attempt_count`
- `delivered_at_utc`
- `recovery_required_at_utc`
- safe `last_error_code`
- safe `last_error_category`
- safe `last_error_at_utc`
- database-generated timestamps

Composite primary identity is org-first:

`(org_id, outbox_event_id)`

Unique ordering constraint:

`(org_id, ordering_key_sha256, ordering_sequence)`

Payload, envelope, dedupe and ordering identity are immutable after enqueue. Lifecycle actions may mutate only delivery-state fields.

## 9. Event descriptor and canonical hashing

TICK-71 is merged and Done at the §2 implementation baseline. Reuse [`Ticketing.Outbox.EventDescriptor`](../../ticketing/lib/ticketing/outbox/event_descriptor.ex), [`Ticketing.Outbox.CanonicalJSON`](../../ticketing/lib/ticketing/outbox/canonical_json.ex) for RFC 8785 JCS hashing, and [the runtime EVT-1 3.0.0 registry](../../ticketing/priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json). The registry SHA-256 is `8c49bdee785f70cd26cece299f7251a854eaa7c2de4ca34fe2904a48024db0bf`. T0-02A ships zero production descriptors.

A future production descriptor must provide the exact canonical registry facts for its event type, including:

- registered type;
- source/topic;
- required payload keys;
- dedupe-key fields;
- dedupe window normalized to seconds;
- ordering-key fields;
- supported ordering mode;
- delivery handler.

Descriptors MUST be backed by tests against the installed EVT-1 authority that governs emission.

Unknown/unregistered event type fails closed as `EVT_INVALID_TYPE`.

Missing required envelope/context fails as `EVT_CONTEXT_MISSING`.

### Dedupe digest

The dedupe digest MUST bind the event type because EVT-1 dedupe identity is event-type-specific.

Conceptually the JCS input is:

`{event_type, ordered_dedupe_fields: [[field_name, canonical_value], ...]}`

The field order is the registry order.

Digest:

`sha256(utf8(JCS(value)))`

Different event types with identical field values MUST NOT collide.

### Ordering digest

The ordering digest MUST NOT add the event type.

Conceptually:

`{ordered_fields: [[field_name, canonical_value], ...]}`

This deliberately allows different lifecycle event types with the same canonical ordering key to share one stream and prevents them from overtaking each other.

Digest:

`sha256(utf8(JCS(value)))`

02A supports the monotonic ordering mode required by the current T0 path. A descriptor requiring a different ordering model MUST fail registration until a future reviewed JIP adds that capability.

## 10. Enqueue transaction and atomicity

For every accepted enqueue the following operations MUST share one PostgreSQL transaction:

1. Validate tenant and static descriptor.
2. Validate event envelope and required payload keys.
3. Generate UUIDv7 outbox and CloudEvent identities.
4. Reserve the finite dedupe window.
5. Allocate the next ordering-stream sequence.
6. Persist `OutboxEvent` in `pending`.
7. Insert the tenant-bound AshOban delivery job.

The job MUST therefore be durable before the transaction commits, while actual delivery MUST occur only after commit.

AshOban 0.10.3's generated-trigger insertion may be used from an Ash `after_action` because that hook executes before the Ash transaction closes. The implementation MUST nevertheless prove this with integration tests against `Ticketing.Repo`.

A forced rollback after the enqueue step MUST leave:

- no dedupe reservation;
- no cursor increment;
- no `OutboxEvent`;
- no Oban job.

A successful commit MUST persist all four. The initial job must match both `org_id` and `outbox_event_id`. If the approved framework enqueue path cannot establish that the matching job persisted, roll back the enclosing transaction. An Oban success result with `conflict?: true` does not establish persistence by itself. Apply the forced-contention proof in §22.

Later producer JIPs must include the producer resource and the outbox resources in the same outer `Ash.transact` boundary.

If Ash/AshPostgres/AshOban cannot prove this exact atomicity, implementation MUST STOP and report a technical blocker. That is not permission for an unapproved direct Repo or raw-SQL workaround.

## 11. OutboxEvent lifecycle

Persisted states:

`pending`
`claimed`
`delivered`
`recovery_required`

`delivered` is terminal.

`recovery_required` is nonterminal but may leave only through the governed replay transition.

| From | To | Initiator | Required guards | Side effects |
|---|---|---|---|---|
| absent | pending | internal enqueue | valid tenant, descriptor, context, dedupe reservation and sequence | persist event + AshOban job |
| pending | claimed | tenant-bound AshOban delivery | event is stream head; CAS pending; tenant matches | increment generation and attempt; set job, claim time and lease |
| claimed | delivered | delivery orchestration | matching generation; explicit handler success; cursor CAS succeeds | set delivered time; advance cursor |
| claimed | pending | delivery orchestration | matching generation; retryable failure | clear active claim; record safe failure; Oban retry remains authoritative |
| claimed | pending | delivery orchestration | lease expired | recover abandoned claim; clear lease; next claim receives new generation |
| claimed | recovery_required | delivery orchestration / final error path | matching generation; permanent failure or attempts exhausted | record recovery timestamp and safe failure |
| recovery_required | pending | trusted internal replay | same tenant, immutable event identity/payload, no active claim, verified insertion of a new matching job | Commit the state transition and new tenant-bound delivery job in one transaction. Roll back both if the matching job cannot be established. |
| delivered | any other state | none | always forbidden | none |

Claim generation is a monotonically increasing integer fence.

Every acknowledge, retry-release or recovery transition from `claimed` MUST supply the generation returned by the successful claim.

A stale generation MUST fail closed and MUST NOT mutate the row.

Claim lease default:

`120 seconds`

Maximum handler execution timeout:

`60 seconds`

Changing either relationship materially requires re-review; the handler timeout MUST remain strictly shorter than the claim lease.

An unexpired claimed row cannot be stolen.

## 12. Ordering algorithm

For a stream cursor with `last_delivered_sequence = N`, only event sequence `N + 1` may become claimed.

An event with sequence greater than `N + 1` is blocked by an earlier event.

Blocked jobs MUST use AshOban/Oban snooze semantics rather than consuming retry attempts. The initial implementation uses a fixed 30-second snooze for head-of-line blocking.

A head event in `recovery_required` leaves the cursor unchanged. All successors remain blocked until that head is replayed and eventually delivered.

Acknowledging sequence `N + 1` and advancing the cursor to `N + 1` MUST happen atomically.

Independent ordering-key digests MUST remain independently executable and must not serialize each other.

No session-level advisory locks are permitted.

## 13. Tenancy, authorization and RLS

All three resources are tenant scoped by `org_id`.

Required PostgreSQL posture:

- `ENABLE ROW LEVEL SECURITY`;
- `FORCE ROW LEVEL SECURITY`;
- transaction-local `app.current_org_id`;
- org-first primary/unique/index design;
- application runtime role without superuser or `BYPASSRLS`.

Every tenant-scoped Ash operation requires an explicit tenant.

AshOban delivery jobs require:

- framework `tenant`;
- `ticketing_payload.args.org_id`;
- exact equality between those two values;
- tenant establishment before governed Ash access.

Missing or mismatched identity fails closed before resource access.

Tenant-wide scheduler discovery is prohibited.

Scheduled-action tenantless fan-out/fallback is prohibited.

The generated delivery trigger uses:

`actor_persister :none`

No raw actor, bearer token, PII or full permission snapshot is serialized into the job.

No action uses `authorize?: false`.

Delivery actions may authorize through the canonical AshOban internal-interaction context, restricted to the delivery actions.

Non-worker infrastructure actions use a dedicated private Ticketing outbox interaction context and remain inaccessible through HTTP/LiveView/public API surfaces.

Replay is internal/system-only in 02A. No human-facing replay capability is invented.

Wrong-tenant access follows canonical TEN/ERR existence-hiding behavior.

### Shared Oban queue storage

Under `TEN-1-QUEUE-001`, `public.oban_jobs` is internal Oban queue infrastructure outside tenant RLS. Exclude it from the TEN-1 global-resource allowlist and from tenant-scoped Ash resources. The exception to TEN-1-DB-001, TEN-1-DB-002 and TEN-1-DB-004 is specific to approved Oban or AshOban framework operations on this table. TEN-1 permits framework-managed enqueue, fetch, claim, acknowledgement, retry, pruning, staging and enabled plugin operations. Ticketing applies the narrower outbox configuration and access boundary below. Those operations remain internal and subject to applicable TEN-1 capability and audit rules.

Use the existing constrained `Ticketing.Repo` runtime role for framework-managed DML. Verify that it owns no database objects, lacks DDL privileges and is neither superuser nor `BYPASSRLS`. Stock Basic may read queue metadata and claim across organizations by queue and state before worker tenant context exists. The queue exception grants no access to governed resources. Application code, including unrelated internal code using the same role, may never query or mutate the queue table directly. Tenant-facing paths cannot expose job rows, job IDs or queue activity.

Before any governed Ash access, reject missing, invalid or mismatched tenant identity. For valid identity, establish single-organization context and transaction-local `app.current_org_id` on the governed transaction. Prove the three resources retain FORCE RLS under the constrained role.

**Shared-table topology and maintenance.** TICK-72 must account for every Oban instance and maintenance path reaching the same physical database, prefix and `oban_jobs` table, including instances serving other queues and scheduled or externally operated maintenance in the effective configuration. Check top-level services, the plugin list, legacy aliases after normalization, and custom engine or maintenance calls. Stock Lifeline and Pruner query the shared table without a worker or queue exclusion. Disable Lifeline, Pruner and equivalent rescue or removal across every path to that table in the current scope. An unchecked instance or maintenance path leaves the boundary unverified. If other shared-table jobs require pruning, a selective mechanism needs Decision 3 custody and Decision 4 scope approval. A new scheduler, sweeper or plugin remains outside this draft. [Lifeline query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/lifeline.ex#L168-L184), [Pruner options](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/pruner.ex#L98-L107), [Basic prune query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L169-L190)

**Administrative access.** No reachable application or operator-facing runtime action, dashboard or broad maintenance selector may cancel outbox jobs in any cancellable state, delete them, reopen them via `retry_job` or `retry_all_jobs`, or mutate them via `update_job`. Executing cancellation is included because administrative cancellation changes the row before signalling the process. Uniqueness replacement must reject changes to identity, routing, execution/correlation or budget fields, including args, metadata carrying evidence, worker, queue, priority, schedule and max attempts. Audit bounded call sites and test actual reachable paths in TICK-72. This boundary does not restrict normal framework acknowledgement, producer `:shutdown`, staging and approved retry progression. Retain positive outcome evidence while governed recovery depends on it. A missing row alone never establishes terminality. Any exception needs Decision 3 durable evidence and Decision 4 scope. [Administrative cancellation](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban.ex#L1558-L1570), [Basic retry/update](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L362-L409), [replace options](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L195-L197)

## 14. AshOban/Oban delivery profile

Delivery MUST use an AshOban-generated trigger attached to `OutboxEvent`.

Locked trigger posture:

- `scheduler_cron false`;
- direct tenant-bound trigger insertion;
- `trigger_once? false` so governed replay remains possible;
- `on_error_fails_job? true` so a successful final-error recovery preserves the exhausted job's failed outcome;
- `actor_persister :none`;
- job context available to the orchestration action;
- stable explicit worker and scheduler identities.

Stable generated names:

`Ticketing.Outbox.Jobs.DeliverEventWorker`

`Ticketing.Outbox.Jobs.DeliverEventScheduler`

The scheduler module identity is reserved/stable even though scheduler execution is disabled.

### Generated worker entry owned by TICK-76

Use the generated trigger's private generic delivery entry action on `OutboxEvent`. Its minimum behavior is to validate the trusted AshOban context and the actual job's tenant, versioned payload and referenced identity before any governed resource read or write. Require a well-formed framework tenant equal to the payload `org_id`, and reject malformed or inconsistent references. For valid input, enter the governed Ash transaction, establish one organization with transaction-local `app.current_org_id` under the constrained role, and prove a same-tenant primary read with FORCE RLS in effect. Execute the actual generated worker for this proof. Use isolated fixtures and keep claim, dispatch and recovery in TICK-77 and TICK-78. Passing this probe does not establish delivery or authorize a no-op production handler. AshOban 0.10.3 invokes the generic action without the ordinary worker pre-read. Validate the job supplied in the action input context (`input.context` or its action implementation's `context.source_context`). TICK-76 also defines the private `worker_read_action :read_for_delivery_recovery` with a shared tenant-identity preparation. Prove the actual generic entry and guarded read on PostgreSQL 18.7, including the valid transaction-local handoff and the absence of governed reads for missing, invalid or mismatched identity. [Generated generic worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1056-L1125), [job context](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L829-L860)

### Final-error entry owned by TICK-78

Configure `worker_read_action :read_for_delivery_recovery` on the generated trigger. Its preparation validates the trusted AshOban job context, the framework tenant and the reference-only payload before any governed resource access. It must be side-effect free and reject missing, invalid or mismatched identity without opening a governed read. The generated handler supplies the job through `AshOban.build_query_context/2` and runs `Ash.Query.for_read/4` before `Ash.read_one/1`. The read action uses `transaction? true` so the validated tenant reaches the existing transaction-local RLS setup. The reviewed compiled probe confirmed the preparation rejects a mismatch before the read. TICK-78 must still prove the actual final-error read and recovery update on PostgreSQL 18.7 under FORCE RLS with the constrained role, including context cleanup. Each transaction must establish the validated tenant before access. The trigger action's atomic setting selects the generator branch. Making only the recovery action atomic does not remove the pre-read. [Read-action selection and atomic dispatch](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L474-L523), [generated read and recovery update](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L889-L966)

Keep `on_error_fails_job? true` as a locked trigger setting. AshOban 0.10.3 defaults it to `false`, which returns `:ok` after a successful non-atomic recovery update. Oban then completes the job and writes no discard record. With `true`, the worker re-raises after the update and Oban can record exhaustion as discard. TICK-78 must prove a single execution of the actual generated worker commits the fenced recovery and persists a sanitized discard record for that same job and attempt under the representation approved in owner decision 1. These are distinct commits. A recovery update followed by a completed job or a discard with unsafe or missing diagnostic fields fails the gate. [Trigger option](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L393-L403), [generated return and re-raise](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L868-L876), [update completion path](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L952-L966), [Oban acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L228-L257)

**Distinct failure branches.** The successful, fenced `on_error` update with `on_error_fails_job? true` remains the one-execution recovery-and-discard proof. A nil final-error read and stale or no-longer-applicable recovery result each take the generated `{:cancel, :trigger_no_longer_applies}` path. Prove each separately from explicit generated cancel-with-error and from valid successful recovery. Use the validated tenant's read scope with no bypass. Establish queue cancellation and event state independently, reject stale mutations and use Decision 3 if delivery remains unresolved. [Generated read/cancel branches](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L918-L1019)

**Correlation before the action.** Keep all five ERR-1 stored fields in force, including the propagated canonical `request_id` and UTC microseconds. Decision 1 must identify a trusted, validated correlation source available before generic action execution and from the producer acknowledgement path, including on malformed arguments, missing worker, timeout setup failure and shutdown. Verify it matches the original request with a synthetic correlation fixture. An approved safe framework metadata binding may need a new profile or authority review. An approved durable binding outside the job would need an authorized tenant-safe evidence interface. Neither is selected. Do not add a new Ticketing payload input, accept a forged ID, invent fallback correlation, or access governed state to look up an ID for an invalid tenant. If trusted correlation cannot be established, keep the persistence gate blocked. Test storage under the actual selected engine. [Executor setup](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L69-L141), [producer failure acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L124)

Primary queue:

`integrations`

Reason: delivery is a durable cross-boundary event-integration path and must not be coupled to low-priority housekeeping. No new queue name is introduced.

Latency profile:

`STANDARD`

Retry class/profile:

`recovery`

Maximum attempts:

`7` total attempts: initial attempt plus six retry delays.

Recovery delays use the canonical sequence:

`15, 30, 60, 300, 900, 3600 seconds`

with jitter.

Library-default backoff MUST NOT be relied upon.

Head-of-line snoozes do not consume attempts.

Full persisted Oban args, including framework metadata, MUST remain below 8192 bytes and SHOULD remain at or below 2048 bytes.

Ticketing-controlled job payload:

`action_arguments.ticketing_payload`

Payload v1 contains only the minimum required pointer material:

`org_id`
`outbox_event_id`

Current and immediately previous semantic payload versions MUST remain readable during rolling deploys. Unknown versions fail closed.

Oban uniqueness must include tenant identity. A conflict must never suppress or replace another organization's job. Oban uniqueness remains a duplicate-job helper. The outbox transaction, database constraints and lifecycle enforce event correctness.

Under `OBQC-1-REPL-001`, fresh-write durable outbox delivery reads the primary and uses only the reference inputs above. A lag-aware delay can supplement the strategy. Other fresh-write jobs may use the primary or a minimal argument subset when OBQC-1 and the applicable job contract permit it. DATA-1 export jobs require IDs-only arguments within 2,048 bytes regardless of the generic OBQC-1 limit. The export and other non-outbox cases are compatibility checks using isolated fixtures only.

Sanitize persisted `args`, `meta`, `tags`, `errors` and attempt records. Exclude secrets, raw PII, event bodies, business records and permission snapshots. Each stored ERR-1 record has `code`, `category`, `retryable`, `request_id` and `occurred_at`. The `request_id` must be propagated end to end. For a valid outbox job, verify it matches the request correlation on the same-tenant event. Keep the Ticketing job payload reference-only and reject invalid tenant identity before any governed access. Format `occurred_at` as RFC 3339/ISO 8601 UTC with exactly six fractional digits under ERR-INV-TIME-USEC. ERR-1 allows `subcode`, `trace_id`, `debug_ref` and `retry_after_seconds` where applicable. Verify the classified values and exclude raw exceptions and stack traces, including from Basic's formatted error text. Retry or discard follows ERR-1 retryability and any stricter applicable job configuration.

TICK-72 must create `public.oban_jobs_available_priority_index` after the stock Oban migration creates `public.oban_jobs`. Use the existing TICK-72 migration to add ordered columns `(queue, state, priority, scheduled_at, id)` and partial predicate `state = 'available'`. The Oban 2.24.2 stock state-first index lacks this predicate. Keep the stock index and verify the separate required index through `pg_catalog`. Rollback must drop the Ticketing-owned index before rolling back Oban. [Oban 2.24.2 PostgreSQL migration](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/migrations/postgres/v09.ex)

Cap `integrations` at 20 concurrent workers per node. Use actual runtime pool and topology inputs to bound total worker concurrency per node by `floor(pool_size * 0.6 - 1)` and total worker concurrency across nodes by `db_max_connections * 0.7`. Use maximum node count when calculating the global bound and account for all configured queues. Record the inputs, selected queue limit and both calculations. Apply the production rollout prerequisite in §21 before enabling the queue in a deployment or scaling its workers under OBQC-1-CONCUR-002.

## 15. Delivery dispatcher boundary

02A defines a static internal dispatcher and handler behavior.

The database MUST NOT contain arbitrary module names used for dynamic dispatch.

Conceptual handler result surface:

- explicit success;
- explicit retryable failure with safe classification;
- explicit permanent failure with safe classification.

An event becomes `delivered` only after explicit handler success.

A successful Oban process by itself is NOT proof of event delivery. A current job that commits `completed` with unresolved delivery requires the Decision 3 prevention or recovery proof in §16.

An unregistered handler is a permanent configuration failure and MUST transition the event to `recovery_required`; it MUST NOT silently acknowledge the event.

Production handlers MUST be idempotent or perform durable deduplication using the stable event identity because at-least-once execution permits this sequence:

1. handler side effect succeeds;
2. process crashes before outbox acknowledgement;
3. lease expires;
4. worker runs again;
5. handler receives the same event again.

02A MUST include a test handler that proves this crash/replay behavior.

02A MUST NOT ship a production event mapping.

A later producer JIP cannot activate an event type until it defines and verifies a real production handler/sink. A no-op handler is not an acceptable production sink.

## 16. Retry and recovery behavior

Retryable handler failure:

- transition `claimed → pending`;
- preserve immutable event data and ordering sequence;
- return failure to Oban;
- use the explicit recovery backoff.

### Early non-retryable failure

A permanent handler failure with a valid claim must commit `claimed → recovery_required` under the matching fence. The required queue outcome for early ERR-1 non-retryable failure is `discarded` with the sanitized record approved under Decision 1 and zero further delivery retries. The locked generic generator returns `:ok` for a successful action and recognizes snooze and cancel on failure. It does not expose an early discard return. Raising below the attempt limit schedules a retry, and `on_error_fails_job? true` preserves failure only after its final-error handler runs. Completion after a permanent failure cannot substitute for the required discard evidence. Before selecting a mechanism, Decision 1 must settle persistence and Decision 3 must approve how the real generated worker reaches the required outcome and how the event is recovered in each claim state. Evaluate a supported generated-worker change or framework-owned terminal acknowledgement. A proposed alternative queue outcome such as `cancelled` requires explicit authority reconciliation of retry/discard semantics and the paired evidence gate. Do not reset the attempt budget or let the seven-attempt limit force retries of non-retryable failures. [Generated worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1056-L1125), [recognized instructions](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L1448-L1469), [OBQC-1 queue storage](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L968)

### Exhaustion and claim generation

For a classified handler failure on the final allowed attempt, keep the current claim. Inside the fenced delivery lifecycle, use the generation returned by the successful claim to commit `claimed → recovery_required` with a safe error. Do this before returning the terminal failure to the approved job acknowledgement path. Preserve immutable event fields and leave the ordering cursor unchanged. The non-final retry path may release the claim to `pending`. The final path must not release first. If the generated final-error action sees the event already recovered by that attempt, it must avoid a second transition and preserve the terminal job outcome.

For a failure that reaches the generated `on_error` after the in-process claim result is unavailable, apply the guarded read in §14. For a claim acquired by the failed attempt itself, recover only with the generation bound to that attempt by trusted evidence from its successful claim. Bind an execution to the certified framework job ID and numeric attempt plus the persisted Basic fetch timestamp `attempted_at`, and to the generation it acquired. Verify these values within the same organization and current-job association. Job ID and attempt alone are insufficient because Basic decrements `attempt` on snooze and can reuse both. Basic fences acknowledgement with `attempted_at`. If the token is missing, ambiguous or reused, fail closed and return the identity issue for Decision 3. An alternative engine needs proven execution identity with equivalent fencing. The current schema cannot establish this binding. `claim_job_id` identifies the job across retries and `attempt_count` counts outbox claims. It does not identify the Oban attempt that acquired the claim. This affects both the generated `on_error` path and the hard-exit path whenever the original claim result is unavailable. Use the original generation as the CAS fence. A later claim, replay or delivered row cannot be changed by a delayed failure.

An abandoned claim can belong to an earlier attempt of the current job. For example, attempt N claims and dies. A later attempt receives producer `:shutdown` or exhausts before reclaiming. The terminal attempt has no claim generation, while the event can still hold attempt N's generation and lease. The pending-event guard cannot apply while that claim remains active. Decision 3 must cover this case with distinct proof of the current job's terminal attempt and trusted proof of the earlier claim's owner attempt and generation. Honor the existing lease and verify the original fence before any approved expiry or recovery transition. A delayed earlier-attempt message cannot itself establish the later outcome or mutate a changed claim.

Oban's producer monitors the task outside the worker rescue. A hard timeout, exit or shutdown can reach the producer's `:DOWN` handler, which derives the terminal state and performs acknowledgement without running AshOban's recovery action. Derive terminality from the actual job outcome and configured policy. Retry exhaustion and explicit discard yield a discarded job. Cancel-with-error, including producer `:shutdown`, yields a cancelled job below **and at** the attempt limit. Normalization changes only `:failure` to exhaustion. Test both shutdown branches separately and verify the cancelled state and sanitized stored record. Hard timeout and process exit can yield retry or exhaustion, so test the recorded outcome before treating them as terminal. The seven-attempt limit alone does not establish terminality. The generated `on_error` path does not cover all of these outcomes. A nonterminal failure stays on the retry path and the existing claim lease still applies. [Worker outcomes and exhaustion](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L151-L188), [cancel and discard acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L249-L257) For terminal external failures, the owner must approve a durable, tenant-bound way to carry the actual terminal outcome and the claim binding, if present, into governed recovery. The outcome identifies the failed attempt. Claim evidence identifies the owning attempt independently. Decision 3 must also cover an event in `pending` with no active claim. The guard requires all three conditions: a verified terminal attempt, a verified association between that attempt's job and the event's current job, and no active claim. Apply the same guard whether the job never acquired a claim or acquired and released one on an earlier attempt. Use the captured generation for an abandoned active claim under the approved lease and fence rules. Never fabricate a generation for a pending event. The selected design must tolerate duplicate or delayed completion and prove that stale or missing evidence cannot mutate another claim. An in-process value or a best-effort telemetry notification alone cannot carry this obligation. This is decision 3, separate from the TICK-72 authority prerequisites. It can affect earlier schema and claim-write work. The v0.2.1 lease relies on a subsequent worker. After the last attempt is discarded there may be no such worker. Moving an expired claim to `pending` does not create a job. The current lifecycle has no `pending → recovery_required` transition. For example, attempt 1 can claim, fail retryably and release the row to `pending`, then a later terminal attempt can exit before claiming again. At that point the event has no active lease even though the job has a claim history. Decision 3 must resolve this sequence, a never-claimed event, an abandoned claim acquired by the terminal attempt, and an abandoned claim held by an earlier attempt before any affected child becomes READY. The proposal preserves the current lifecycle pending that decision. [Oban producer monitor and acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117)

### Recovery without ordinary worker acknowledgement

Decision 3 owns the unresolved outcomes below. TICK-72 proves framework behavior and the §13 configuration in isolated tests. TICK-78 proves the approved lifecycle path. Apply each case to a never-claimed pending event, a claim owned by this execution, a claim left by an earlier execution, and an event released to pending by an earlier execution. Use the pending guard or the original claim fence as applicable. Revalidate current-job association before any mutation.

- **Node death with rescue off.** Under the §13 lock, Basic can leave the job `executing` indefinitely. TICK-78 must fail over without a producer acknowledgement and verify that the approved recovery path obtains positive ownership-loss evidence and current execution identity through a governed framework boundary. An `executing` row, old timestamp or expired lease alone cannot prove terminality. Decision 3 must authorize the evidence source and a bounded recovery action. Keep ordering and any surviving lease intact until that path can act.
- **Below-limit automatic rescue to available.** Excluded by §13. If Decision 3 proposes Lifeline or an equivalent, TICK-72 must prove the actual configuration and age-based transition in isolation. TICK-78 must hold the original execution live during rescue, then exercise its late acknowledgement both before and after a new fetch. Require positive framework evidence for the old and new execution identities. Available is nonterminal. Verify the original claim lease and generation are respected, the refetched job cannot steal the claim, and a stale acknowledgement cannot change new queue or event state. No retry or delivery attempt outside the existing policy is authorized.
- **At-limit automatic rescue to discard.** Excluded by §13. Basic's direct rescue discard bypasses the worker and producer acknowledgement and appends no attempt error. If Decision 3 proposes rescue, it must require a durable terminal-outcome handoff from the rescue write with verified current-job and execution identity, plus Decision 1 reconciliation of the persisted error gate for that write. TICK-72 inspects the real persisted rescue outcome and record. TICK-78 tests fenced recovery without relying on a worker callback, producer signal or plugin telemetry alone.

[Stock Basic rescue](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L193-L213), [Lifeline age-based rescue](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/lifeline.ex#L1-L18)

**Missing acknowledgement while the node is alive.** Decision 3 must cover each loss window independently of ordinary worker exit with a stored outcome:

- Basic commits `executing` before the producer starts the task. Fault after fetch and before start. With no new claim, preserve any earlier lease and fence and prove the positive ownership-loss/current-job evidence used to recover.
- Restart or drain the queue so the producer and task supervisor are lost together. Separately stop the detached acknowledgement task of a monitored failure before it persists an outcome. Exercise each with no committed retry, cancel or discard row.
- Block the queue acknowledgement write with a database outage or force its retries without a durable result. Separately commit the write and lose its confirmation. After access resumes, distinguish the two by a trusted persisted-outcome read or durable framework evidence. Do not replay a mutation solely because a reply was lost.
- Commit cancel/discard but lose its notification or handoff. Retry the acknowledgement without duplicating governed recovery. Recover from durable positive evidence independent of delivery of the notification.

A mechanism that runs only after successful acknowledgement cannot cover a missing write. Require an approved independent way to obtain positive outcome or ownership-loss evidence and to wake durable recovery when no task, acknowledgement or notification remains. In all claim states obey the current-job association, exact execution identity and lease/generation guards. A queue row's absence, age or an expired lease alone cannot establish terminality. [Basic fetch](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L107-L143), [producer task start](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L244-L268), [detached acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L124), [queue supervision](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/supervisor.ex#L46-L54)

### Commit boundaries and blocked streams

- **Same-execution retry release before queue acknowledgement.** In TICK-78, commit `claimed → pending` for the current execution, then stop or cancel that same execution before Oban acknowledges retry. Any terminal recovery must prove the actual current-job terminal outcome and no active claim. The released generation cannot authorize a mutation. Under Decision 3, prove an approved prevention or recovery path for the stranded event. Exercise a nonterminal outcome as well and prove it stays on the ordinary retry path.
- **Delivery and cursor already committed.** Fault the success acknowledgement before the write, then repeat with the write committed and its reply lost. On refetch, verify this same event is already delivered under its governed identity and skip the handler. Preserve the terminal event and cursor and show zero additional delivery or cursor mutation. Decision 3 must handle the queue reconciliation using the original execution proof or a verified current-job outcome, without inferring success from absence.
- **Fenced recovery already committed.** Fault discard before the write, then repeat with the committed discard's confirmation lost. Preserve the committed `recovery_required` state, cursor and identity. Refetch or reconciliation must not redeliver or apply the recovery twice. Decision 3 must specify the evidence used for queue reconciliation and Decision 1 still governs sanitized error evidence.
- **Current job completed with unresolved delivery.** In TICK-76 and TICK-78, force the action/result boundary so that Oban would acknowledge success before fenced delivery or approved terminal recovery exists. Prove the approved Decision 3 prevention holds the successful result behind a committed event outcome, or exercise a durable guarded handoff that survives actual `completed`. Use verified current-job completion evidence, preserve the cursor and reject stale generations. This applies to both pending states and both claim states. A completed row cannot itself advance delivery.
- **Terminal job behind an undelivered predecessor.** TICK-78 must exercise a never-claimed event whose stream head has not delivered. The head-only guard forbids a new delivery claim for that event. Decision 3 must either obtain authority for a guarded pending-event recovery transition that preserves the cursor and order, or keep durable scoped recovery work until the ordinary head guard allows a recovery fence. Show how that work remains reachable without an unapproved scheduler or sweep. Prove no early claim, handler invocation or cursor advance.

[Oban records acknowledgement after worker execution](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L220-L257), [Basic snooze and attempt reuse](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L274-L290), [Basic acknowledgement fence](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L580-L585)

Unexpected crash while claimed:

- leave durable claim intact;
- retrying worker may not steal it until lease expiry;
- expired claim returns to `pending`;
- subsequent claim increments `claim_generation`.

Replay:

- only from `recovery_required`;
- same event row;
- same CloudEvent ID;
- same event type;
- same payload;
- same dedupe identity;
- same ordering sequence;
- new tenant-bound AshOban job;
- no new event emission record and no new dedupe reservation.

Replay MUST commit the transition from `recovery_required` to `pending` and a new delivery job for the same `org_id` and `outbox_event_id` in one governed transaction. Apply the persist-or-rollback rule of [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L959) to the replay enqueue. An existing job or a success-marked Basic conflict without a newly persisted matching job cannot satisfy replay. On failure, leave the event in `recovery_required` with its prior identity, dedupe reservation and stream cursor intact. TICK-78 must force and prove this path.

## 17. Canonical errors

No new public error code is introduced by 02A.

Applicable existing mappings:

| Condition | Canonical result |
|---|---|
| unknown/unregistered event type | `EVT_INVALID_TYPE` |
| missing required event context | `EVT_CONTEXT_MISSING` |
| dedupe-key replay inside active EVT-1 window | `ERR_CONFLICT / EVT_IDEMPOTENCY_REPLAY` |
| stale lifecycle/CAS fence if surfaced | `ERR_CONFLICT / LOCKS_OPTIMISTIC_CONFLICT` |
| missing/wrong tenant | canonical TEN/ERR fail-closed existence-hiding behavior |

Delivery-provider/handler failures remain safe internal background error records unless a later authority contract defines a public surface.

Payloads, secrets, tokens and sensitive raw provider responses MUST NOT appear in error records.

## 18. Observability and audit

Required traces/spans:

`outbox.enqueue`
`outbox.delivery_attempt`
`outbox.replay`

Structured logging includes only safe bounded identifiers/context:

- `org_id` in structured logs where canonically permitted;
- `outbox_event_id`;
- event type;
- lifecycle state;
- attempt;
- claim generation;
- trace ID;
- request ID;
- safe error classification.

Never log event payloads, bearer tokens, secrets or raw PII.

Required metrics include:

- enqueue count by registered event type;
- delivery success count;
- retry count;
- recovery-required count;
- oldest pending age;
- delivery latency;
- ordering-blocked count;
- stale-fence rejection count.

High-cardinality identifiers such as `org_id`, outbox event ID, request ID and trace ID MUST NOT be metric labels.

Telemetry must allow detection of:

- growing recovery-required backlog;
- head-of-line blocked streams;
- abnormal retry rates;
- oldest-pending SLO degradation;
- unknown handler/configuration failures.

## 19. Persistence constraints and indexes

At minimum the generated migrations must create:

### `outbox_dedupe_keys`

- org-first composite identity;
- unique `(org_id, event_type, dedupe_key_sha256)`;
- active-until index suitable for maintenance;
- digest format/length validation;
- FORCE RLS.

### `outbox_stream_cursors`

- unique `(org_id, ordering_key_sha256)`;
- nonnegative sequence checks;
- `last_delivered_sequence <= last_enqueued_sequence`;
- FORCE RLS.

### `outbox_events`

- composite primary key `(org_id, outbox_event_id)`;
- unique `(org_id, ordering_key_sha256, ordering_sequence)`;
- state/check constraints;
- nonnegative claim generation and attempt count;
- tenant/state indexes needed by delivery/recovery;
- stream/sequence indexes;
- immutable-event-field posture through governed action accepts and no generic lifecycle mutation;
- FORCE RLS.

No raw SQL or direct Repo implementation path is permitted merely for convenience.

If an exact DB correctness requirement cannot be expressed safely through AshPostgres generated migrations/actions, implementation must stop and identify the specific limitation before proposing a narrow infrastructure exception.

## 20. Retention

EVT-1 currently records 365-day event-data retention.

`OutboxEvent` MUST persist the canonical retention deadline required for the event.

02A does not introduce a tenant-wide purge scheduler because current authority prohibits the required cross-tenant scheduler model.

It may define a tenant-bound internal purge action for safely purgeable historical delivered rows, but no production-wide scheduler is authorized by this JIP.

No pending, claimed or recovery-required event may be deleted merely because a retention deadline elapsed without first resolving the conflict between delivery durability and retention authority.

Before any production producer is activated, retention invocation/orchestration must be re-checked against the then-current canonical privacy/retention authority.

This is not a blocker for 02A because 02A creates no production event mappings.

## 21. Migration, rollout and rollback

Implementation adds only the approved dependency surface:

- `ash_oban ~> 0.10.3`;
- direct `oban ~> 2.24`, resolving to the reviewed compatible 2.24.x release.

Required migrations include:

- canonical Oban migration for the selected Oban release;
- outbox dedupe table;
- outbox stream cursor table;
- outbox event table;
- RLS;
- constraints/indexes;
- TICK-72 creation and rollback of the canonical partial index in the approved Oban migration, with constrained-role queue verification.

TICK-72 owns the queue prerequisite and stock Basic fixture evidence. Verify migration up, the exact §14 index definition, the runtime role and removal of the custom index in isolated safe rollback. Keep the queue outside tenant RLS under §13. TICK-73 waits until TICK-72 is complete. Retain the completed TICK-84 PostgreSQL 18.7 prerequisite and its [MAINT-02 handoff](../../ticketing/docs/handoffs/JIP-T0-MAINT-02.md). TICK-73 owns the tenant tables, generated migrations and FORCE RLS proof under the existing constrained role on PostgreSQL 18.7. TICK-74 owns the dedupe and cursor upsert proof on PostgreSQL 18.7. Through the approved Ash interfaces and under FORCE RLS, both upserts must preserve same-tenant behavior and deny cross-tenant reads or mutations and missing-tenant requests. Workstation PostgreSQL 18.6 evidence is supplemental only. Record the exact server version and role posture with the evidence.

### Implementation sequence and proof owners

| Item | Native prerequisites in the Plane handoff | Scope and acceptance evidence |
|---|---|---|
| TICK-72 | TICK-88 and TICK-81, both Done | Oban dependencies, migration, partial index, runtime configuration and isolated Basic fixtures. Keep non-READY pending approved reconciliation of the two TICK-72 authority prerequisites in §24. Before dependents proceed, prove loaded-code compatibility and compliant persisted retry/discard records. |
| TICK-73 | TICK-72 | Three Ash resources, generated schema migration and constrained-role FORCE RLS. MAINT-02 remains an acceptance prerequisite. |
| TICK-74 | TICK-71, Done, and TICK-73 | Finite dedupe and stream cursor CAS, including both 18.7 Ash upsert proofs. |
| TICK-75 | TICK-72 and TICK-74 | Governed four-way enqueue and initial durable job insertion. Prove persistence and rollback with an isolated generated trigger fixture where the locked delivery trigger has yet to land. Keep producer entry points inactive. |
| TICK-76 | TICK-75 | Wire the bounded tenant-bound generated trigger and private generic entry. Prove its tenant guard and transaction-local RLS handoff by executing the actual worker. With TICK-73 resources and TICK-75 enqueue in place, own the persisted-row forced-contention proof through the governed enqueue and actual trigger. |
| TICK-77 | TICK-76 | Ordered claim lifecycle, generation fencing and static test dispatcher. |
| TICK-78 | TICK-77 | Exhaustion, safe replay and idempotent test handler. Prove guarded final-error recovery under FORCE RLS, terminal external failures with an approved claim-generation design, compliant stored records and replay under forced no-insert contention. |
| TICK-79 | TICK-78 | Final cross-resource regression, verified merged-state docs and handoff. Collect the TICK-76 and TICK-78 proofs before closeout. |

The proposal retains all native edges. TICK-76 can run the governing-path proof after TICK-75 merges because it owns the final trigger. A TICK-72 prerequisite fixture or TICK-75 isolated proof does not close TICK-76's gate. Review each implementation candidate under the exact-head gates. Before any child affected by decision 3 becomes READY, approve the exhaustion design and reflect the selected lifecycle, file and schema scope, tests and dependencies in the JIP, SPEC and Plane proposal. Assess TICK-73 schema, TICK-77 claim writes and TICK-78 recovery in every option. If the chosen option changes enqueue, trigger or queue-engine scope, gate the affected TICK-72, TICK-75 or TICK-76 work as well. Retain the current graph until that reconciliation.

### Production rollout prerequisite

TICK-72 records the inputs and checks the local queue bounds. Before any deployed queue activation or horizontal scaling, the deployment owner must provide OBQC-1-CONCUR-002 evidence and TICK-79 must record it or track it as an open production rollout prerequisite. The deployment manifest must enforce `max_nodes`, including the HPA `maxReplicas` ceiling. Runtime admission for manual scaling must enforce the same cap and global connection budget. Run both `obqc1.verify_topology_consistency` and `obqc1.verify_runtime_policies` in CI against the manifests actually deployed and the policies from the same source. Demonstrate rejection of over-limit scaling and the approved `v42.io/obqc1-break-glass` path for SEV1/SEV0 only. It requires a valid incident ID, production namespace RBAC, audit logging and post-incident review. This prerequisite requires separate deployment scope and authorization if that infrastructure does not exist. T0-02A only verifies its bounded local and CI configuration and provides no production activation.

Because 02A ships no production producer/mapping, initial rollback may remove the dependency/config/schema only after confirming no live outbox rows/jobs exist.

After a future producer becomes active, destructive rollback is prohibited until durable events/jobs are drained or a compatible rollback path preserves them.

## 22. Required tests

The derivative spec and implementation tickets MUST cover at least the following test classes.

### Dedupe

- first reservation succeeds;
- identical dedupe replay within the registered window fails `EVT_IDEMPOTENCY_REPLAY`;
- changed payload with the same active dedupe key also remains a replay conflict;
- exact expiry boundary allows a new reservation;
- same key after expiry succeeds;
- same field values under different event types do not collide;
- concurrent reservation race produces exactly one success;
- same logical identity across two tenants remains independent.

### Ordering

- same stream receives strictly increasing sequences;
- different event types sharing the same canonical ordering key share one stream;
- independent ordering keys proceed concurrently;
- successor cannot claim before predecessor delivery;
- delivered acknowledgement advances cursor exactly once;
- recovery-required head blocks successors;
- replayed head preserves original sequence;
- head-of-line snooze does not consume retry attempts.

### Transactionality

- dedupe + cursor + outbox + Oban job commit together;
- forced rollback removes all four;
- TICK-76 owns this integration proof after TICK-75. With stock Basic uniqueness locking enabled, overlap distinct unique predicates in two organizations and force them to contend for the same advisory lock key. Drive the approved enqueue path and exercise Basic's successful conflict with no inserted row. Inspect persisted rows after transaction completion. Each accepted enqueue must persist its matching tenant and event job. Otherwise assert the transaction rolled back the event, dedupe reservation and cursor change, with no orphan job. Capture proof on the governed outbox path before increment closeout. A stock Basic prerequisite fixture alone cannot prove outbox atomicity.
- no durable outbox row may exist without its initial job after a committed enqueue;
- no initial job may exist without its committed event row;
- later producer integration must prove producer mutation joins this same transaction.

### Lifecycle/concurrency

- all valid transitions;
- every invalid transition;
- delivered is terminal;
- stale generation cannot acknowledge;
- stale generation cannot release retry;
- stale generation cannot enter recovery;
- unexpired claim cannot be stolen;
- expired claim can be recovered;
- concurrent claims result in one current owner;
- cursor CAS prevents out-of-order acknowledgement.

### Tenancy/security

- missing, invalid and mismatched framework tenant/payload identity fail before any governed Ash access;
- TICK-76 executes the actual generated worker with missing, invalid and mismatched identity and proves no governed read or write occurs. With valid identity, prove single-organization context and transaction-local `app.current_org_id` before the minimum same-tenant read. Prove context clears after the transaction;
- TICK-78 repeats the invalid-identity matrix through `:read_for_delivery_recovery` and proves no governed read or write occurs. For valid identity, verify the actual prepared final-error read and fenced recovery update under PostgreSQL 18.7 FORCE RLS, including tenant context cleanup and a compliant discard record;
- exercise a classified final failure before releasing the claim, then hard timeout and process-exit cases that bypass the worker rescue. Prove terminal outcome handoff, the attempt-to-generation binding, stale-fence rejection and duplicate recovery notification handling. TICK-78 must cover a never-claimed pending event, an abandoned claim, and an event claimed on attempt 1, released to `pending` on retryable failure and exhausted on a later attempt without reclaiming. In both pending cases verify the terminal attempt, its association with the current job and absence of an active claim. A stale job, a nonterminal attempt or an active claim must fail the pending-event guard. require the approved §16 design before this proof;
- TICK-78 also proves eventual fenced recovery when attempt N claims and dies, then a later attempt of the same job terminates before reclaiming while attempt N's claim remains. Exercise producer `:shutdown` cancellation below seven attempts and retry exhaustion as separate cases. Preserve the earlier lease until the approved recovery can act. Prove that the earlier generation cannot authorize recovery on its own, that stale evidence is rejected after claim/state change, and that the verified later terminal outcome recovers exactly once through the approved fence;
- exercise retry exhaustion, the approved early discard path, cancel-with-error, producer `:shutdown` below max attempts, and hard timeout or exit. Use isolated Oban fixtures for literal discard behavior if the generated worker cannot emit it. TICK-78 verifies cancellation, including producer `:shutdown`, below and at max attempts without assuming exhaustion. Exercise missing worker, malformed outer args and timeout setup failure both below and at the limit. Observe that the generic action was never entered and, for invalid tenant identity, prove zero governed access. For timeout and exit cover both retryable and terminal outcomes. Assert actual outcome suffices only with matching current-job and claim evidence where applicable. TICK-78 owns lifecycle recovery after cancellation;
- confirm queue storage is outside tenant RLS and absent from the global-resource allowlist. Verify constrained-role Basic claims by queue and state across two organizations before tenant context;
- review runtime call sites for direct application reads or writes of the queue, including same-role internal callers. Verify tenant-facing paths expose no jobs or queue activity and queue access grants no governed-resource access;
- under the constrained role on PostgreSQL 18.7, verify FORCE RLS for all three tables and prove both Ash upsert paths preserve same-tenant operation and deny cross-tenant reads or mutations and missing-tenant requests;
- wrong-tenant event is hidden according to TEN/ERR;
- generated scheduler does not exist/run for tenant-scoped delivery;
- tenantless scheduled-action fan-out is absent;
- actor is not persisted;
- no payload/token/PII leakage into job args or logs.

### Delivery/recovery

- TICK-78 covers each §16 gap across both pending states and both claimed states where reachable. Inject the same-execution release/ack failure separately. Prove current-job association, original execution and generation fencing, no stale mutation, and the approved prevention or eventual recovery. A gated owner option is a required prerequisite and supplies no runtime proof by itself;
- with TICK-77, snooze and fetch again with the same job ID and numeric attempt. Use the persisted fetch `attempted_at` to distinguish executions, keep the attempt budget unchanged and reject late acknowledgement, release or recovery for the prior execution. If the identity cannot distinguish them, fail closed. In TICK-78 test a terminal never-claimed event behind an unresolved predecessor under the head-only guard;
- after Decisions 1 and 3, execute the real generated worker below the attempt limit on an ERR-1 non-retryable failure. Verify the required terminal queue acknowledgement, sanitized persisted record and zero subsequent delivery retries. Test each `§16` state via the real worker or its approved governed recovery path. The final-attempt fixture and the recovery-only successor's separate non-retryable check are both still required;
- the TICK-76 generated-boundary tests and TICK-78 integration distinguish a nil final-error lookup, a stale or no-longer-applicable recovery update, explicit generated cancel-with-error and successful final-error recovery. Inspect cancelled versus discarded rows and prove that cancellation does not establish event recovery without a matching governed outcome. Verify trusted pre-action and producer correlation and sanitized persistence under Decision 1;
- test §16 fetch-before-task, producer/foreman loss, detached acknowledgement loss, database outage or unconfirmed write, and acknowledged cancel/discard with lost handoff or duplicate acknowledgement separately. Repeat write loss and lost confirmation after retry release, after delivery/cursor commit and after fenced recovery. Refetch an already delivered event and prove the handler never runs, the cursor stays fixed and the queue is reconciled under the approved Decision 3 evidence path;
- missing-row evidence must fail closed unconditionally for a never-claimed event, current claim, earlier claim and earlier release. No event, claim, cursor or job may be mutated based solely on row absence;
- test snooze before claim while blocked by ordering or an earlier active lease, then reuse the same job ID and numeric attempt on refetch. Preserve the earlier lease and reject its stale acknowledgement with the execution fence. Probe a snooze request after the current execution claims and verify the locked dispatch path rejects it as a delivery outcome without decrementing the attempt or releasing the claim;
- explicit handler success delivers;
- job completion without handler acknowledgement cannot deliver;
- retryable failure returns to pending and retries;
- permanent failure enters recovery-required;
- if decision 3 selects a recovery-only successor, exercise it for all four claim scenarios, including a claim from an earlier attempt and cancellation before reclaiming. Its action must expose no delivery handler or dispatcher call. Verify zero handler invocations, no new delivery job or delivery attempt, no changes to the original job's delivery budget, and no retry of the terminal non-retryable failure;
- in one execution, the actual generated worker with `on_error_fails_job? true` commits fenced terminal recovery and yields `discarded` for that same job and attempt. Under the representation approved in decision 1, inspect the persisted sanitized discard record and verify its classification. A `completed` job after successful recovery fails this case;
- TICK-78 runs the real generated worker through the approved, TICK-72-proven engine path and inspects stored retry and discard state separately after TICK-77. Inject synthetic secrets, raw PII, event bodies, business records and permission snapshots into fixture inputs and failure diagnostics, including the exception, meta and tags. Inspect persisted args, meta, tags, errors and attempt records for both paths. Verify that none of the injected data persists, that each stored record matches its classification in the representation approved in owner decision 1, and that formatted errors contain no raw exception or stack trace. Check the persisted retry or discard state against the ERR-1 classification and configured attempt policy;
- missing handler enters recovery-required;
- recovery-required does not advance cursor;
- successful replay commits a new matching job and the `pending` transition together without changing event identity;
- TICK-78 forces the Basic no-insert conflict under uniqueness locking during replay and inspects the persisted state. Verify that the event stays `recovery_required` with the original identity, dedupe reservation and cursor intact and with no additional job. If the approved architecture changes Basic behavior, retain the stock fixture and force the equivalent no-insert case through the actual approved replay path;
- crash after handler side effect but before acknowledgement causes duplicate handler invocation rather than event loss;
- idempotent test handler proves duplicate delivery is safe.

### AshOban/Oban compatibility

- TICK-72 CI must verify the reconciled, canonical module/function/arity signatures against loaded code, the exact loaded package version and generated-worker behavior. The exact package exports `AshOban.build_trigger/3` and `AshOban.run_trigger/3` and registers `AshOban.Verifiers.VerifyModuleNames`. It declares trigger and scheduled-action DSL entities. The contract names different exports and verifier paths, so the current gate fails as written. See §24. Compiled DSL fixtures verify behavior and cannot substitute for resolving the literal signature mismatch. Demonstrate fail-closed rejection of an unprofiled version. [Capability clauses](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L14), [verification list](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L170)
- Once the paired Basic evidence gate and storage representation have an approved authority resolution, TICK-72 checks real retry, discard and cancel-with-error persistence against that gate before TICK-73 can proceed. Use the engine and representation approved in decision 1 and named by the reconciled gate. Use the same canonical representation for TICK-78's real-worker persistence proof. Until authority changes, inspect the full ERR-1 field set, sanitized attempts and actual outcome. Include cancellation with an error caused by the producer's `:DOWN` handling of `:shutdown`. Verify the actual cancelled state and persisted error record. This cancellation fixture proves queue persistence only. TICK-78 owns the corresponding lifecycle recovery proof. Stock Basic failure evidence does not satisfy the installed gate. [Producer cancellation](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L91-L117), [Basic cancel-with-error](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L297-L312);
- TICK-72 inventories every instance and maintenance route to the shared database, prefix and table. Verify effective services, normalized legacy aliases, plugin lists and custom maintenance paths. Use aged eligible fixtures for rescue below and at the limit and for pruning completed, cancelled and discarded jobs. In an isolated positive control on the same table/prefix, prove a leader ran the operation, the tick ran and the batch limit admitted the fixtures. With the approved topology, prove those rows cannot be touched even by an instance serving another queue. If the inventory is incomplete or selective pruning is needed, stop under §13;
- TICK-72 performs the bounded call-site audit and negative tests for reachable single and bulk cancel, including executing jobs, delete, retry, update and conflict replacement of protected fields. Prove attempts, routing, identity and state stay unchanged. Ordinary staging, retry and snooze must still progress to a new fetch with rescue and pruning disabled. Inject a progression failure. A scheduled or retryable row that stops progressing is nonterminal and must fail the TICK-72 rollout gate, with Decision 3 required for any recovery that cannot wait for ordinary progression;
- TICK-72 and TICK-78 exercise producer `:shutdown` below and at max attempts and pre-action source failures with valid and invalid tenants, and verify actual retry, cancel or discard and canonical propagated correlation under Decision 1. TICK-72 proves queue persistence only. TICK-78 owns guarded lifecycle recovery and proves the generated branches, missing-row rejection and no redelivery after committed delivery or recovery;
- stable generated module names;
- `scheduler_cron false`;
- TICK-76 covers first deployment with no previous worker or queued legacy jobs. Test and record the initial version and a sanitized fixture of the exact persisted payload shape as the compatibility baseline;
- for every later deployment, use `obqc1.verify_job_versioning` in CI to replay the current fixture and a sanitized fixture from the actual immediately previous deployment against the current worker. Record the prior deployed source commit SHA and fixture digest in CI evidence and preserve the fixture for the next check. If shapes are incompatible, resolve the canonical drain, transform or versioned-worker prerequisite before activation;
- unknown payload version rejected;
- framework reserved keys cannot be replaced;
- complete args remain under absolute size cap;
- equivalent unique jobs from two organizations create separate rows through Basic, using the same worker, queue and logical inputs apart from tenant identity. Exercise a same-tenant conflict to prove uniqueness is active. If replacement is configured, exercise it and verify the other tenant's row is unchanged;
- fresh-write outbox jobs read the primary and persist only references in the versioned Ticketing payload. In isolated non-outbox fixtures, prove the minimal-subset guard and exercise primary read when that subset is impermissible. In a fresh-write export fixture, reject a non-ID argument below 2,048 bytes and IDs-only arguments above 2,048 bytes but within the generic OBQC-1 limit. Verify neither set persists;
- inspect the exact §14 partial index via `pg_catalog` and verify the integrations limit against the per-node, global and queue bounds;
- custom recovery backoff is used instead of library default.

### Quality/rollback

- generated migration checks;
- clean migration up;
- safe rollback test where applicable;
- no production descriptor/mapping exists;
- no Occurrence/policy/product work entered the diff;
- `mix precommit`;
- application CI;
- Dialyzer.

## 23. Documentation impact

Implementation documentation describes merged state only and remains derived, nonsemantic documentation.

Required documentation impact:

`UPDATE ticketing/docs/README.md`

`UPDATE ticketing/docs/platform/database.md`

`UPDATE ticketing/docs/platform/runtime.md`

`UPDATE ticketing/docs/platform/tenancy-and-authorization.md`

`UPDATE ticketing/docs/platform/testing-and-quality-gates.md`

`CREATE ticketing/docs/platform/outbox-and-job-delivery.md`

`CREATE ticketing/docs/handoffs/JIP-T0-02A.md`

Do not create Occurrence or admission-policy implementation dossiers in 02A.

The platform database and tenancy docs must record the queue exception and constrained role alongside the FORCE RLS boundary for the three outbox tables. The runtime and outbox docs must describe approved framework access, tenant-partitioned uniqueness, the worker tenant handoff, pool and topology limits, primary-read and export limits, and safe persisted job fields. The testing docs and handoff must reference the exact contention, retry and discard evidence, index inspection, PostgreSQL 18.7 FORCE RLS and upsert results, the provenance of worker compatibility fixtures, and any open production rollout prerequisite. The handoff also records the exact merged main SHA, JIP, dependency versions, migrations and remaining producer prerequisites.

## 24. Risks and implementation stop conditions

### TICK-72 authority reconciliation prerequisites

**AUTHORITY_GAP / technical blocker 1. Persisted error shape.** The installed paired gate requires ERR-1 fields in the stored record and retry/discard evidence written by Basic. The exact Oban 2.24.2 Basic release appends `attempt`, `at` and a text `error` on retry, discard and cancel-with-error. The reviewer confirmed it with a compiled probe. Return tuples are rendered through `Oban.PerformError`, and raised failures include the stack trace. Exception message or blame shaping changes the text only. The fields `code`, `category`, `retryable`, `request_id` and `occurred_at` must be actual fields of the stored record under current ERR-1. Additional `attempt` and `at` fields may coexist with them. Encoding ERR-1 JSON inside the text leaves the required fields absent. Backoff, timeout, AshOban options, maintenance plugins and telemetry do not provide a formatter override. Job telemetry runs after acknowledgement. Oban's engine callbacks can change persistence, but evidence from an alternative engine alone cannot satisfy the paired Basic gate. The installed gate and stock Basic 2.24.2 are mutually incompatible. Resolve the gate and representation through the authority workflow before accepting TICK-72. [Paired gate](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.3.0.json#L342), [ERR-1 record](../../authority/contracts/ERR-1/extracted/ERR-1_Contract_v2.0.1.json#L434), [Basic retry/discard](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L237-L270), [cancel](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L297-L312), [formatter](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L577-L590), [engine callbacks](https://hexdocs.pm/oban/2.24.2/Oban.Engine.html)

**AUTHORITY_GAP / technical blocker 2. Capability signature discrepancy.** OBQC-1 lists `AshOban.trigger/2` and `AshOban.scheduled_action/2` as signatures and names `AshOban.VerifyModuleNames`. The certified 0.10.3 release exports neither function nor macro under those names. It exposes the compiled `trigger` and `schedule` DSL entities, exports `build_trigger/3` and `run_trigger/3`, and loads `AshOban.Verifiers.VerifyModuleNames`. Its three source hashes match the installed profile. The reviewer confirmed the literal mismatch against loaded code. The capability gate fails as written. Obtain a canonical correction of the capability checks before relying on the compiled DSL proof. [OBQC signatures](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L14), [capability verification](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L170), [AshOban verifier registration](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L813-L819), [trigger entry points](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L983-L1031)

### Scope and sequencing

Dependency resolution, the stock migration and the canonical partial index can be evaluated independently of error serialization. TICK-73's FORCE RLS and TICK-74's dedupe/cursor upsert proofs do not consume job errors or depend technically on their shape. In the current work graph, both still wait on TICK-72. Keep the approved migration, 18.7 gates and default sequence. No early-start scope or dependency changes are proposed. TICK-78's terminal failure design is a separate later decision.

The following are technical proof obligations, not permission to improvise:

**Ash transaction + Oban insertion:** implementation must prove the Oban row participates in the same PostgreSQL transaction as the outbox rows.

**Expiry-aware Ash upsert:** implementation must prove `OutboxDedupeKey` can atomically replace only an expired reservation using database time under concurrency.

**Cursor atomicity:** implementation must prove sequence allocation and delivered-cursor CAS under concurrent requests.

**AshOban worker proof:** TICK-76 verifies the actual generated entry before TICK-77. TICK-78 verifies the guarded final-error path, the committed fenced recovery and sanitized discard record from the same execution, and replay rollback. A fixture, source inspection or sanitized application log cannot substitute for the persisted generated-worker evidence.

If any proof fails, stop the affected implementation and return to JIT. Do not replace it with direct Repo/raw SQL/ad-hoc workers without reviewed JIP amendment.

Production delivery transport remains deliberately deferred. That becomes a blocker only when a future producer attempts to activate a production mapping.

## 25. Derivative spec requirement

[SPEC-T0-02A v0.1.1](../specs/SPEC-T0-02A_v0.1.1.md) is a draft derivative for review. Formal acceptance follows owner approval of this JIP. The proposed Plane descriptions in the planning PR are review material. The orchestrator reconciles them against the live graph after JIP approval and spec acceptance, then applies the independent review, merged-main and dependency gates before promoting any child.

## 26. Definition of Done

JIP-T0-02A is complete only when:

- this JIP was explicitly approved;
- required derivative spec and Plane decomposition were completed;
- AshOban and Oban decisions were implemented without unrelated upgrades;
- the three Ash resources and domain are implemented;
- all tenancy/RLS constraints pass;
- finite-window event dedupe passes;
- stream ordering and cursor CAS pass race tests;
- the outbox lifecycle and all invalid transitions pass;
- same-transaction dedupe/cursor/event/Oban insertion is proven, including forced Basic advisory-lock contention;
- queue access, cross-organization uniqueness, index, concurrency and replication bounds pass the §22 gates;
- retry, discard, cancel-with-error, crash, exhaustion and replay tests pass, including sanitized persisted records and the full ERR-1 field set required by current authority. If decision 1 changes the canonical representation, the approved successor must update the linked gates together before closeout;
- TICK-73 FORCE RLS and both TICK-74 upserts pass the constrained-role PostgreSQL 18.7 gates;
- no production event mapping exists;
- migration/generated-code checks pass;
- `mix precommit` passes;
- exact-head CI and Dialyzer pass;
- independent PR review verifies authority + JIP/spec + Plane + exact diff;
- required implementation docs are updated;
- `ticketing/docs/handoffs/JIP-T0-02A.md` is verified against merged main;
- no unresolved blocker or authority gap remains.

After merge and verified closeout, re-pin `main` and run a targeted re-Grill before drafting T0-02B for OccurrenceAdmissionPolicy persistence, root Occurrence creation and atomic `ticketing.occurrence.created.v1` enqueue.

## 27. Targeted review and approval

Hex still lists AshOban 0.10.3 and Oban 2.24.2 as its latest stable candidates at this refresh. Their declared ranges accommodate the installed Ash 3.39.0, Ecto SQL 3.14.0 and Elixir 1.20.4. TICK-72 must resolve and audit the actual lock and verify the certified generated worker profile. Keep AshPostgres and governed Ash actions for persistence and transaction ownership. The existing defer decisions for Signals, Temporal Resources, AshStateMachine, Reactor, AshPaperTrail/AshArchival and Ash Storage still apply. AshPhoenix has no new outbox responsibility. [AshOban metadata](https://hex.pm/api/packages/ash_oban/releases/0.10.3), [Oban metadata](https://hex.pm/api/packages/oban/releases/2.24.2)

Stock Basic 2.24.2 can return a conflict-marked job when it cannot acquire a uniqueness lock even though it inserted no row. It also formats attempt errors on retry and discard. Treat these as distinct failure paths in the acceptance tests. Prove the approved integration can obey the existing atomicity and new storage rules before relying on it. [Oban Basic source](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex), [Oban job formatting](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L577-L590)

### Owner decisions required

1. **TICK-72 prerequisite: persisted error record and paired gate.** Choose a route for review.
   - **Custom engine wrapping Basic plus gate amendment.** Replace the incompatible acknowledgement writes before persistence. Delegating those writes to Basic and cleaning the records afterward cannot satisfy the gate. The option changes the engine and the authority's named evidence path. Preserve framework-owned DML and prove claims, uniqueness, atomicity, retry, discard and cancel behavior. Reassess migration/configuration scope and verify the generated worker against the selected engine.
   - **Canonical clarification for framework-formatted error text.** Changes the current ERR-1 representation and requires reconciling the OBQC storage rule and paired gate. Basic formats a supplied stack trace into the error text for raised failures. A text-only decision cannot preserve the current sanitization rule on stock Basic unless every raise reaching that path can be prevented, including unexpected failures. Otherwise the option still needs a persistence change or an explicit authority decision changing the rule.
   - **Upstream Oban change.** Require a supported release whose actual persisted writes prove the required shape and sanitization on retry and discard, including raised failures. Refresh dependency, migration and queue compatibility evidence as applicable. Reconcile the authority and paired gate if the mechanism or named evidence path changes.

   The current requirement is the full ERR-1 field set in the stored record. Decision 1 must prove where canonical `request_id` comes from before the action and in the producer path without requiring any governed access for invalid identity. If decision 1 changes the representation, reconcile the authority first. Then revise the following acceptance clauses together before using the new representation: JIP §14 normative storage clause, §22 tests and §26 Definition of Done, SPEC §7 error evidence, §8 sequencing and §9 persisted job record and delivery/replay rows, and the TICK-72 and TICK-78 acceptance and DoD descriptions. Require the same representation across the prerequisite fixture, generated-worker integration and closeout evidence.
2. **TICK-72 prerequisite: capability contract correction.** Approve an authority successor that distinguishes the compiled DSL entities from actual exports and names the real verifier module for the matching profile. Re-pin the planning baseline and rerun the loaded-code checks. This route can retain the existing generated worker profile. Adopting a different package instead would require new source hashes, profile, compatibility review and contract reconciliation.
3. **Exhaustion lifecycle and attempt binding, proved in TICK-78.** Choose how to recover a terminal job with an abandoned claim or with no active claim. For a pending event, prove the terminal attempt, its association with the event's current job and absence of an active claim. This applies to a never-claimed event and to a job that claimed, released and later exhausted without reclaiming. Also cover a later terminal or cancelled attempt that has no claim of its own while an earlier attempt still owns the claim.
   - **Governed pending-event transition.** Authorize a guarded `pending → recovery_required` transition for either pending case. Keep generation-fenced recovery for an abandoned claim. This changes the lifecycle and requires authority review. The candidate adds durable current-job and attempt-binding fields in TICK-73. TICK-75 establishes the current-job association at enqueue and TICK-78 re-establishes it on replay. TICK-77 writes the claimed Oban attempt and generation together and preserves current-job evidence across retry release. That retained evidence covers the claim-release-exhaust sequence without treating its old generation as an active claim. The option covers the earlier-attempt abandonment case only if TICK-73 retains the separate old claim binding and current-job association, and TICK-77 writes and preserves the old owner attempt and generation until fenced expiry. After verifying the later terminal outcome, use governed expiry under that earlier fence and retain terminal evidence for the pending transition. Do not use the later attempt as the owner of the earlier claim.
   - **Durable terminal handoff record.** Persist terminal evidence and initiate governed recovery work for both pending cases, including claim-release-exhaust. A pending event obtains a fresh fence through the approved recovery path. An abandoned claim uses its exact old generation or follows approved expiry and reacquisition. This adds a governed handoff schema in TICK-73 or a separately approved prerequisite. TICK-77 writes the exact attempt/generation binding and preserves access to the current-job association across release. The option can cover a claim from an earlier attempt by persisting both the later terminal attempt and the earlier claim binding in the TICK-73 handoff schema or its approved prerequisite. TICK-77 writes the original owner attempt and generation and must keep that record available across retries. The consumer honors the earlier lease and acts under the original fence or the approved fenced expiry and reacquisition path. The design must specify the producer, consumer and idempotency proof for the terminal handoff.
   - **Recovery-only successor job.** An approved framework completion path persists a bounded successor for both pending cases, including claim-release-exhaust. For abandonment it must honor the lease. It verifies the original terminal attempt and current-job association and runs only the approved governed recovery path. Its worker must never invoke the delivery handler, create a delivery attempt or reset the original seven-attempt budget. It cannot retry an ERR-1 non-retryable failure or convert a discard into a delivery retry under [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L968). Explicit replay remains subject to the existing replay rules. TICK-73 outbox columns can stay unchanged only if an approved durable mechanism owns current-job and attempt/generation evidence. Otherwise add schema work in TICK-73 or a prerequisite. TICK-77 must publish the exact attempt binding and preserve the current-job association across release and retry. This option can cover a stale earlier-attempt claim if the durable mechanism retains the later terminal outcome and the earlier owner attempt/generation separately. The successor honors the earlier lease and uses only an approved fenced recovery or expiry/reacquisition path. TICK-73 may need additional binding or handoff schema if no approved durable mechanism retains both facts. This changes job/worker behavior and may change TICK-72 engine scope or the TICK-76 worker profile.

   **Coverage against the review cases.** The §13 boundary prevents API cancellation, deletion and pruning in all four claim states. Lifeline rescue is excluded by default. These boundaries apply to every candidate. Under Decisions 1 and 3, a proposed exception must capture and retain durable outcome evidence before affected operations.

   - **Governed pending-event transition.** Can cover same-execution release/ack loss and unexpected `completed` if an approved positive outcome feeds the current-job guard. It can cover the blocked never-claimed event only with authority for the new pending transition behind the head, without a delivery claim or cursor advance. Node death with rescue disabled remains open until the owner supplies a framework-owned observation and recovery source. Enabling rescue/removal and early non-retryable acknowledgement remain separate decisions. TICK-72 would need approval for a new queue evidence or acknowledgement mechanism. TICK-73 adds the current-job and execution/claim binding. TICK-76 would add the approved consumption or result guard at the generated boundary. TICK-77 writes and fences the binding using execution identity.
   - **Durable terminal handoff.** Can cover both commit windows if the outcome is durably captured with the current-job association before evidence can disappear. A handoff waiting behind the head must stay durable and reachable until an approved recovery fence is legal. The owner must settle its wake-up rule. A stopped node with rescue off, and any proposed Lifeline rescue or destructive maintenance, remain open without a positive durable observation or write-side handoff. Early non-retryable acknowledgement is still gated by Decisions 1 and 3. TICK-72 would need an approved framework capture point and any plugin changes. TICK-73 or its prerequisite adds handoff storage. TICK-76 integrates the approved generated action outcome. TICK-77 publishes and retains the precise execution fence.
   - **Recovery-only successor.** Can cover both commit windows if the approved framework path durably enqueues exactly one successor on positive outcome evidence, including unresolved completion. A blocked never-claimed event requires an approved durable wait or governed pending transition. Acknowledgement-driven scheduling alone leaves node death with rescue disabled and direct rescue writes open. Any API cancellation, removal or pruning exception needs a durable handoff before evidence is lost, and early non-retryable acknowledgement still needs Decisions 1 and 3. TICK-72 would need an approved completion/observation mechanism and persistence proof. TICK-73 retains the current schema only if durable evidence is owned elsewhere. TICK-76 needs the approved recovery-only entry or supported generated profile integration. TICK-77 publishes and retains the exact execution fence. The successor cannot call a delivery handler, reset the attempt budget or retry a non-retryable failure.

   **Acknowledgement-independent coverage and scope.** The pending transition alone cannot observe fetch, task or acknowledgement loss. It needs a separate positive evidence source and wake-up. A terminal handoff emitted only by acknowledged execution also misses an absent write, and its consumer must tolerate a committed write with lost confirmation or notification. A successor launched only after acknowledgement leaves the same cases unresolved and must skip delivery on refetch of a committed delivered or recovered event. All three options need an acknowledgement-independent source and wake-up for these cases, plus matching execution identity. TICK-72 would own any approved framework observation/maintenance configuration, TICK-73 its durable evidence storage, TICK-76 guarded integration at the worker or recovery entry and TICK-77 the exact fence in claim writes. Retain the committed event/cursor outcome. An owner may consider a durable framework observation hook, a separately authorized bounded operational path, or a bounded periodic outbox reconciler. A bounded periodic outbox reconciler adds runtime scheduling, tenant authorization, evidence custody and duplicate/concurrency handling. It would need positive authorized outcome or ownership-loss evidence and may not infer terminality from a row's absence. It requires Decisions 3 and 4 before the scope or graph changes. Assess TICK-72 framework/configuration and persisted records, TICK-73 durable evidence storage, TICK-76 worker/trigger integration and TICK-77 fence/claim writes, and authorize new work under decision 4. An age-only or telemetry-only scheme cannot prove terminality. No plugin, sweeper, schema or file expansion is selected here.

   Every candidate needs guarded evidence before any recovery read, proof of eventual fenced recovery in all four claim scenarios, and stale/duplicate attempt tests. Select none through this draft. Keep each affected child non-READY until the decision and its scope, proof requirements and dependency impact are recorded.
4. **Approval and new scope.** Approve the successor JIP after independent and orchestrator review, then accept the derivative spec. Explicitly authorize any new authority, engine, dependency, migration, worker-profile, fixture, recovery or deployment work required by the selected options.

**Routine orchestrator check.** Reconcile each proposed scope with the existing live Plane file allowance as part of implementation handoff. The predecessor [JIP](JIP-T0-02A_v0.2.1.md) §§5–6, 21–23 and [SPEC](../specs/SPEC-T0-02A_v0.1.0.md) §§8–10 provide scope and documentation paths. Return any required widening to decision 4.

### Changelog from v0.2.1

- Re-pin the installed authority to the PR #76 merge and add DATA-1 2.0.3 to the governing references. Update the merged SEC-04 and MAINT-02 baseline and retain the 18.7 constrained-role gates.
- Specify the shared queue exception and app-code access ban in §13. Record the uniqueness, replication, index, concurrency and ERR-1 storage requirements in §14.
- Define persisted-row proof under forced contention in §§10 and 22. Require stored retry and discard inspection in §22.
- Carry the queue and tenant-schema separation into migration, docs, stop conditions and completion in §§21–27.
- Record the selected-stack compatibility blockers, the TICK-76 generated entry and TICK-78 final-error and replay proofs, and the loaded-code capability gate.
- Reconcile the blocker record with the paired Basic evidence gate, document the worker read preparation and separate the external-exhaustion design decision from both TICK-72 authority prerequisites.
- Lock the generated final-error failure outcome and record the no-claim and original-attempt binding options before affected children can proceed.
- Cover claim-release-exhaust across the recovery options, constrain the successor to recovery only, and align the cancellation and persisted-error acceptance clauses.
- Cover terminal cancellation with an earlier attempt's claim still present. Align TICK-72 persistence and TICK-78 lifecycle and successor evidence.
- Record the queue-operation boundaries, orphan and commit-boundary cases, execution identity and ordering proofs. Keep their unresolved mechanisms in the owner decisions.
- Extend the shared-table and administrative verification, distinguish lost acknowledgements from recorded outcomes, and add separate correlation and queue branch fixtures.
- Leave the predecessor byte-for-byte intact. This successor and its derivative await review and owner acceptance.

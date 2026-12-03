# JIP-T0-02A v0.2.2 — Durable Domain Outbox and Tenant-Bound Delivery Substrate

**Status:** DRAFT, awaiting explicit owner approval after independent review and the orchestrator gate. TICK-72 and its dependents remain non-READY pending §24. The owner selected reconciler scope on 2026-12-03 under Decision 3. Whole-packet approval and SPEC acceptance remain under Decision 4.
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
14. Bounded periodic outbox reconciliation, one explicitly authorized tenant per pass. The owner selected this scope on 2026-12-03. The reconciler is independent of queue acknowledgements and uses only outbox-owned evidence. See §§16 and 27.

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
| Bounded periodic outbox reconciliation with an explicit tenant per pass and outbox-only evidence | OWNER-SELECTED SCOPE, 2026-12-03. Mechanism details and file allowances remain draft in Decisions 3 and 4. |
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
- returned value becomes the new `OutboxEvent.ordering_sequence`. Under the cursor-advancement timing option, TICK-75 uses the transaction's serialized cursor result to initialize the deadline for an enqueue that is already head (§27).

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
| pending | claimed | tenant-bound AshOban delivery | current job bound to current delivery cycle, matching tenant, stream head, pending CAS, no active claim, approved attempt admission and no approved hold for this cycle (§27) | increment generation and claim count; set job, claim time and lease |
| claimed | delivered | delivery orchestration | same current cycle and original generation, claim lease unexpired at write under DB UTC, no active hold, explicit handler success and contiguous cursor CAS | set delivered time and advance cursor in one transaction |
| claimed | pending | delivery orchestration | same current cycle and original generation, claim lease unexpired at write under DB UTC, no active hold, classified retryable failure and approved budget | clear active claim; record retry evidence and the current job's pending timing in one transaction; retain the approved Oban retry path |
| claimed | recovery_required | owning delivery worker, subject to Decisions 1 and 3 | classified final failure, same current job/cycle and original execution/generation, unexpired lease at DB write time and no active hold | commit fenced recovery before returning the terminal failure. Queue acknowledgement follows in a separate commit |
| claimed | recovery_required | separate job-driven terminal-outcome consumer, subject to Decisions 1 and 3 | applied, committed terminal acknowledgement for the current job/cycle, verified execution and actual original claim binding, approved lease/recovery fence in §16 and no active hold | commit safe recovery without advancing the cursor. Replays of applied evidence are idempotent |
| pending | recovery_required | job-driven or periodic recovery, conditional on Decision 3 | job-driven: applied, committed terminal acknowledgement for the current job and cycle, no active claim, no hold and stream head. Periodic: eligible pending lifetime, matching revision/cycle, no active claim, no hold and cursor head under the outbox-only predicate | store the approved safe recovery disposition; invalidate old work; leave cursor unchanged |
| claimed | recovery_required | periodic recovery, conditional on Decision 3 | expired observed lease, matching outbox cycle/revision and generation, unresolved stream head CAS, no newer claim and no active hold | fence the expired execution; leave cursor unchanged |
| claimed or pending | pending, new cycle | periodic re-enqueue only if approved under Decision 3 | periodic eligibility, a fresh retryable classification for the latest execution and known unused attempt budget, matching revision, no active hold and verified matching new job | atomically commit new cycle, any deadline required by the selected writer, and durable new job. Lease expiry alone never exposes a pending row without a valid job |
| recovery_required | pending | trusted same-tenant internal replay | current recovery cycle, immutable identity, no active claim, stream head, approved replay policy, no approved hold, known positive remaining budget and verified persisted job capped at that budget | atomically commit the new cycle, any required deadline, and job or roll back |
| held pending or held expired claimed | recovery_required | separately authorized internal disposition, only if approved under Decision 3 | current hold revision, tenant/event/cycle, original generation or no-claim fence, eligible head, and domain recovery authorization | clear that hold and enter fenced recovery in one transaction. No job is created or reopened |
| delivered | any other state | none | always forbidden | none |

Claim generation is a monotonically increasing integer fence.

Before entering the handler, require the authorized tenant, persisted current delivery-cycle binding, current claim generation and unexpired lease. Every owning-worker acknowledgement, retry release and terminal recovery update rechecks that cycle, the returned generation and the lease against database UTC at write time. A terminal event or stale/expired worker never gets a new handler invocation. The distinct recovery path can act on an expired claim only using its observed original fence and the §16 predicates. For the hold option, Decision 3 must define the point when dispatch has started and assign the interval after the final successful check. A successful read alone grants no admission under either proposed rule. After hold or expiry invalidates the relevant fence, reject all old governed writes. Already-admitted or in-flight effects follow the selected dispatch rule and existing idempotency requirements.

If the hold option is approved, every event or cursor mutation that can resume, complete or recover delivery must check for no active hold for the current cycle inside the tenant transaction and CAS. This includes admission/reservation, claim, release, delivery, both job-driven recovery guards (`pending` and `claimed`), periodic disposition or deadline writes, and replay. A valid applied queue acknowledgement can still exist after a hold wins. Its consumer must reject the governed transition and preserve the hold and notification intent. If the owner chooses terminal handoff, held state remains blocked in this increment with no release or replay action. If the owner separately approves in-increment disposition, only the fenced transition above can clear the hold. A cancelled original job stays cancelled and is never needed for that transition.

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

**Shared-table topology and maintenance.** TICK-72 must account for every Oban instance and maintenance path reaching the same physical database, prefix and `oban_jobs` table, including instances serving other queues and scheduled or externally operated maintenance in the effective configuration. Check top-level services, the plugin list, legacy aliases after normalization, and custom engine or maintenance calls. Stock Lifeline and Pruner query the shared table without a worker or queue exclusion. Disable Lifeline, Pruner and equivalent rescue or removal across every path to that table in the current scope. An unchecked instance or maintenance path leaves the boundary unverified. If other shared-table jobs require pruning, a selective mechanism needs Decision 3 custody and Decision 4 scope approval. The owner-selected reconciler observes only governed outbox state. It does not enable Lifeline, Pruner, a queue rescue plugin or broad cleanup. [Lifeline query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/lifeline.ex#L168-L184), [Pruner options](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/pruner.ex#L98-L107), [Basic prune query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L169-L190)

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

TICK-76 must prove the result guard rejects success before fenced delivery or approved recovery. TICK-76 and TICK-78 must also inject actual Oban completion with unresolved delivery in all four claim histories. The reconciler child owns expiry recovery from outbox evidence alone after the fault (§16).

An unregistered handler is a permanent configuration failure and MUST transition the event to `recovery_required`; it MUST NOT silently acknowledge the event.

EVT-2 specifies at-least-once delivery for the future `ticketing.occurrence.created.v1` producer with `org_id,occurrence_id,version` idempotency. EVT-1 requires atomic emission and registry/envelope validity. OBQC-1 requires a tenant-bound reference job, atomic enqueue and classified retry/discard. Neither EVT-1's producer dedupe nor queue fencing establishes exactly-once handler effects. Preserve at-least-once delivery and an idempotent consumer boundary using stable event identity and any event-specific idempotency key. T0-02A tests only an idempotent test handler. Later JIPs must prove idempotency or durable effect deduplication before enabling a real handler, including any stronger producer-specific obligation. [EVT-2 occurrence emission](../../authority/contracts/EVT-2/extracted/EVT-2_Contract_v3.1.0.json#L1886), [EVT-1 atomic emission](../../authority/contracts/EVT-1/extracted/EVT-1_Contract_v3.0.0.json#L254), [OBQC-1 queue storage](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L968), [OBQC-1 scoped idempotency](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L887)

At-least-once execution permits this sequence:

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

A permanent handler failure with a valid claim must commit `claimed → recovery_required` under the matching fence. The required queue outcome for early ERR-1 non-retryable failure is `discarded` with the sanitized record approved under Decision 1 and zero further delivery retries. The locked generic generator returns `:ok` for a successful action and recognizes snooze and cancel on failure. It does not expose an early discard return. Raising below the attempt limit schedules a retry, and `on_error_fails_job? true` preserves failure only after its final-error handler runs. Completion after a permanent failure cannot substitute for the required discard evidence. Decision 1 must settle persistence. Decision 3 prices a supported generated-worker/profile change and a framework-owned engine or acknowledgement change separately. TICK-78 proves the required result in the real generated path below the limit. Any proposed `cancelled` outcome first needs a canonical authority successor and coordinated revision of the rule, paired gate and acceptance clauses listed in Decision 1. Do not reset the attempt budget or let the seven-attempt limit force retries of non-retryable failures. [Generated worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1056-L1125), [recognized instructions](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L1448-L1469), [OBQC-1 queue storage](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L968)

### Exhaustion and claim generation

For a classified handler failure on the final allowed attempt, keep the current claim. Inside the fenced delivery lifecycle, use the generation returned by the successful claim to commit `claimed → recovery_required` with a safe error. Do this before returning the terminal failure to the approved job acknowledgement path. Preserve immutable event fields and leave the ordering cursor unchanged. An ordinary unexpired same-cycle retry release retains the existing job. The final path keeps the claim until fenced recovery commits. Only an expiry-driven return to pending needs a new matching job. The owning worker uses its classified final failure and its own job, cycle, execution, generation and unexpired lease at write time. It does not wait for a queue outcome that can only commit after the worker returns. If the generated final-error action sees the event already recovered by that attempt, it must avoid a second transition and preserve the terminal job outcome.

For a failure that reaches the generated `on_error` after the in-process claim result is unavailable, apply the guarded read in §14. For a claim acquired by the failed attempt itself, recover only with the generation bound to that attempt by trusted evidence from its successful claim. Bind an execution to the certified framework job ID and numeric attempt plus the persisted Basic fetch timestamp `attempted_at`, and to the generation it acquired. Verify these values within the same organization and current-job association. Job ID and attempt alone are insufficient because Basic decrements `attempt` on snooze and can reuse both. Basic fences acknowledgement with `attempted_at`. If the token is missing, ambiguous or reused, fail closed and return the identity issue for Decision 3. An alternative engine needs proven execution identity with equivalent fencing. The current schema cannot establish this binding. `claim_job_id` identifies the job across retries and `attempt_count` counts outbox claims. It does not identify the Oban attempt that acquired the claim. This affects both the generated `on_error` path and the hard-exit path whenever the original claim result is unavailable. Use the original generation as the CAS fence. A later claim, replay or delivered row cannot be changed by a delayed failure.

An abandoned claim can belong to an earlier attempt of the current job. For example, attempt N claims and dies. A later attempt receives producer `:shutdown` or exhausts before reclaiming. The terminal attempt has no claim generation, while the event can still hold attempt N's generation and lease. The pending-event guard cannot apply while that claim remains active. Immediate job-driven recovery must distinguish the current job's terminal attempt from the earlier owner attempt and generation. The periodic path instead uses the earlier claim's durable lease and outbox fence. Honor the existing lease and verify the original fence before any approved expiry or recovery transition. A delayed earlier-attempt message cannot itself establish the later outcome or mutate a changed claim.

**Separate consumer of a recorded outcome.** Oban's producer can acknowledge monitored hard timeouts, exits and shutdown outside the worker rescue. These paths, and any other job-driven recovery without the in-process final-failure guard, require positive evidence of an applied, committed terminal acknowledgement for the current job/cycle. The framework producer must distinguish a write that applied to the bound execution from an attempted acknowledgement that updated zero rows. Stock Basic's discard calls `Repo.update_all` and then returns `:ok` even on zero rows. Callback success, a lost confirmation, a missing queue row and telemetry alone supply no positive evidence. An approved producer must bind the applied outcome to job ID, attempt and persisted `attempted_at` (or a certified equivalent). If the event still holds a claim, verify its actual original generation and owner independently, honor its lease and apply the approved recovery fence. If pending, require the current job/cycle, stream head and no active claim. Never fabricate a generation. Reject obsolete, missing or untrusted outcomes. Apply committed evidence at most once even if the handoff is duplicated. [Basic discard](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L237-L253), [Oban producer monitoring and acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117)

Retry exhaustion and explicit discard produce `discarded`. Cancel-with-error, including producer `:shutdown`, produces `cancelled` below and at the attempt limit. Normalization changes only `:failure` to exhaustion. Test both shutdown branches. Hard timeout or exit can yield retry or exhaustion, so check its recorded outcome before treating it as terminal. Retry outcomes retain the configured retry path and applicable lease or same-cycle release. The seven-attempt limit alone does not establish terminality. [Worker outcomes](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L151-L188), [acknowledgement dispatch](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L249-L257)

**Historical v0.2.1 behavior.** That packet had no `pending → recovery_required` transition and relied on a later worker to reclaim an abandoned lease. After discard there may be no next worker. An event can also be pending without a claim because an earlier attempt released it or because no attempt ever claimed it. The draft proposes guarded job-driven and periodic pending recovery subject to Decision 3. Keep the four reviewed claim histories and the distinction between a current terminal execution and an earlier claim owner.

### Recovery without ordinary worker acknowledgement

Decision 3 assigns the unresolved outcomes below to the periodic reconciler. TICK-72 proves framework behavior and the §13 configuration in isolated tests. TICK-78 proves the separate job-driven path. The reconciler child proves outbox-only recovery. Apply each case to a never-claimed pending event, a claim owned by this execution, a claim left by an earlier execution, and an event released to pending by an earlier execution. Apply the original claim fence or pending guard for the relevant path. Current-job outcome verification applies to the separate job-driven consumer. The periodic pass uses only outbox state and never verifies queue terminality.

- **Node death with rescue off.** Under the §13 lock, Basic can leave the job `executing` indefinitely. The reconciler child must prove recovery without producer acknowledgement under the outbox predicate below. Queue age and row presence are fixture observations only. Preserve the old claim while its lease is valid. Once the observed lease or pending lifetime expires, the reconciler still needs the matching outbox revision, generation and stream-head guard. It does not assert node death or queue terminality.
- **Below-limit automatic rescue to available.** Excluded by §13. If a future Decision 4 scope change proposes Lifeline or an equivalent, TICK-72 must prove the actual configuration and age-based transition in isolation. TICK-78 must hold the original execution live during rescue, then exercise its late acknowledgement both before and after a new fetch. Require positive framework evidence for the old and new execution identities. Available is nonterminal. Verify the original claim lease and generation are respected, the refetched job cannot steal the claim, and a stale acknowledgement cannot change new queue or event state. No retry or delivery attempt outside the existing policy is authorized.
- **At-limit automatic rescue to discard.** Excluded by §13. Basic's direct rescue discard bypasses the worker and producer acknowledgement and appends no attempt error. If a future owner decision allows rescue, Decision 1 must reconcile the stored error requirement for that write. TICK-78 proves producer-path behavior separately. The reconciler must continue to use only outbox evidence for recovery. TICK-72 inspects the real persisted rescue outcome and record. TICK-78 tests fenced recovery without relying on a worker callback, producer signal or plugin telemetry alone.

[Stock Basic rescue](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L193-L213), [Lifeline age-based rescue](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/lifeline.ex#L1-L18)

**Missing acknowledgement while the node is alive.** Exercise these independently of ordinary worker exit with a stored outcome:

- Basic commits `executing` before the producer starts the task. Fault after fetch and before start. With no new claim, retain any earlier lease and fence. The periodic path can act when the applicable outbox deadline expires.
- Restart or drain the queue so the producer and task supervisor are lost together. Separately stop the detached acknowledgement task of a monitored failure before it persists an outcome. Recover from durable outbox state in both cases with no committed retry, cancel or discard row.
- Block the queue acknowledgement write with a database outage or inject acknowledgement retries without a durable result. Separately commit the write and lose its confirmation. In both cases preserve any committed outbox outcome. After database access returns, evaluate the current outbox predicate. Never replay a mutation solely because a reply was lost.
- Commit cancel/discard but lose its notification or handoff. Repeat acknowledgement and a reconcile pass. Neither may duplicate a governed transition. The periodic pass needs no notification or persisted queue outcome.

Decision 3 selects the outbox reconciler to recover when no task, acknowledgement or notification remains. It decides outbox recovery eligibility. It does not infer an Oban terminal status or repair, delete or administratively retry the original queue row. [Basic fetch](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L107-L143), [producer start](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L244-L268), [detached acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L124), [producer/foreman supervision](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/supervisor.ex#L46-L54)

### Commit boundaries and blocked streams

- **Same-execution retry release before queue acknowledgement.** In TICK-78 for the persisted retry/terminal outcome, and in the reconciler child for a missing outcome, commit `claimed → pending` for the current execution, then stop or cancel that same execution before Oban acknowledges retry. The immediate worker route still requires validated current-job evidence. The reconciler uses the durable pending lifetime and revision with no active claim after release. The released fence cannot authorize a mutation. The reconciler child tests recovery after the deadline and no recovery of a normal retry before it.
- **Delivery and cursor already committed.** Fault the success acknowledgement before the write, then repeat with the write committed and its reply lost. On refetch, verify this same event is already delivered under its governed identity and skip the handler. Preserve the terminal event and cursor and show zero additional delivery or cursor mutation. The periodic pass must leave committed delivery and the cursor untouched without inspecting the queue. The generated worker must also skip dispatch if the old job refetches. Ordinary framework acknowledgement is separate.
- **Fenced recovery already committed.** Fault discard before the write, then repeat with the committed discard's confirmation lost. Preserve the committed `recovery_required` state, cursor and identity. Refetch or reconciliation must not redeliver or apply the recovery twice. The periodic pass must leave committed recovery untouched without inspecting the queue. Ordinary framework error persistence still follows Decision 1.
- **Worker dies after committing a below-limit non-retryable failure, before returning.** TICK-78 kills the claimed worker after fenced `recovery_required` and its classified evidence commit. Exercise hard exit, `:shutdown` and a monitored `%TimeoutError{}` separately, after the recovery commit and before the worker returns below the attempt limit. Let the producer acknowledgement run in each fixture. Decisions 1 and 3 must prove the selected framework path uses the committed classification bound to the tenant, job execution, cycle and generation. For this fault it must persist the approved sanitized discard with zero queue retries and zero further handler calls. The ordinary hard-exit and timeout retry branches and the shutdown cancel branch must not override the committed non-retryable classification. If the option cannot prove this, it fails this gate unless a canonical successor authorizes the alternate outcome and the coordinated gates change. Separately suppress the acknowledgement entirely and verify the committed recovery remains in force and the existing job cannot dispatch. [Producer monitoring](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117), [acknowledgement dispatch](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L228-L257)
- **Current job completed with unresolved delivery.** TICK-76 proves the generated worker result guard rejects success before fenced delivery or approved terminal recovery exists. TICK-76 and TICK-78 also inject a fault at that boundary and prove actual unresolved completion. The reconciler uses the outbox deadline and fenced row/cursor state after the fault, without relying on that completed row. Preserve the cursor and reject stale generations. This applies to both pending states and both claim states. A completed row cannot itself advance delivery.
- **Terminal job behind an undelivered predecessor.** The reconciler child must exercise a never-claimed event whose predecessor has not delivered. TICK-78 independently proves the generated worker refuses the premature claim. The head-only guard forbids a new delivery claim for that event. The periodic pass leaves a blocked event unchanged and revisits it through the bounded tenant scan. Only the current stream head can become eligible; once the predecessor commits, the successor can be considered on a later pass. A proposal to mark a non-head row for recovery early needs a separate lifecycle decision. Prove no early claim, handler invocation or cursor advance.

[Oban records acknowledgement after worker execution](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L220-L257), [Basic snooze and attempt reuse](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L274-L290), [Basic acknowledgement fence](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L580-L585)

### Tenant-scoped periodic reconciliation

**Owner scope decision, 2026-12-03.** The owner selected a bounded, tenant-scoped periodic reconciler for events stuck beyond the applicable outbox lease or job lifetime. This replaces the draft choices to defer stranded recovery or keep a no-scheduler scope. It neither approves the whole JIP nor grants tenant enumeration, an AshOban scheduler, an Oban maintenance plugin or direct queue-table access.

**Eligibility.** A pass accepts one authorized organization before any Ash access. It reads only that organization's outbox event and cursor state on the primary under the constrained role, FORCE RLS and transaction-local `app.current_org_id`. An event is a candidate only if its sequence equals `last_delivered_sequence + 1` in the matching stream and the event is still unresolved in the same delivery cycle. A `claimed` event must have a matching lease expired under database UTC time. A `pending` event, including a retry release, must have no active claim and a durable outbox-owned lifetime deadline reached under that clock. The pending deadline belongs to the current delivery cycle. Its design must account for approved delay, backoff, snooze and predecessor blocking. A queue row, absence, acknowledgement, `attempted_at`, attempt error or claimed queue status is not reconciliation evidence. `delivered`, already committed `recovery_required`, a live lease, an unexpired pending cycle, an approved active hold and a stream blocked by a predecessor do not qualify for recovery. Independently publish stored notification intents under §27.

**Fence and writes.** Through a private governed Ash action on the existing Outbox Domain/AshPostgres resources, re-read eligibility in the same tenant transaction as the write. Compare the observed tenant/event/stream, status, claim generation, applicable deadline, durable cycle or revision fence, and exact predecessor cursor. Use the existing cursor and claim CAS rules. Only one side may win if a worker, replay, or a second pass races the same row. The winner's state or revision change invalidates the losing fence, including for a pending-to-pending change if re-enqueue is later approved. A stale side fails closed. A blocked predecessor stays untouched. Bounded future passes can find it after the cursor advances. No event disposition or cursor mutation is based on a missing or aged queue row. Use per-event transactions for bounded batches. A crash after commit or before the next candidate must be idempotent on restart without an in-memory checkpoint.

**Delivery guarantee.** A reconciler never calls the delivery handler. Previously committed delivery or cursor acknowledgement remains final for that event. A later refetch, pass or duplicate wake-up must not call the handler or advance the cursor again. Previously committed recovery also stays in recovery until governed replay. This guarantee covers durable delivery state. The existing at-least-once limitation still requires idempotency when a handler side effect occurred before its outbox acknowledgement committed.

The original seven-attempt upper bound, known remaining budget and ERR-1 prohibition on retrying a non-retryable failure constrain every continuation. Automatic re-enqueue additionally requires a fresh positive retryable classification. Manual replay awaits the Decision 3 classification sub-choice. Until that choice is approved and reconciled with authority, unknown, invalid or stale classification also rules out manual replay. Decision 3 must select an explicit fallback for these expired heads even if automatic re-enqueue is selected. Both proposed fallbacks keep the cursor and successors blocked, expose a sanitized signal to a named authorized owner, and create no job. Until the affected scope and exact Decision 4 allowances are approved, the reconciler and affected prerequisites remain non-READY.

**Deadline and progress.** Use database UTC to persist the lease and pending timing evidence and to check expiry again inside the guarded write. A pending lifetime does not age behind an unresolved predecessor. Establish a fresh eligible window when a stream first becomes head, at fenced head advancement or the first validated head observation, using the approved durable writer. Honor the latest durable not-before time for enqueue/retry/backoff and the approved staging allowance before the lifetime starts. An approved timing change must follow a fenced, recorded scheduling/retry transition in the same cycle; duplicate ticks and node clock changes cannot start or extend a lifetime. If head activation or valid staging timing cannot be established, pending expiry fails closed. Retry or reselect the interrupted timing write through the approved head-activation option in §27. Do not refresh a deadline simply because a queue is stalled. Start and check cadence, staging grace and lifetime under the approved bounds and verify a valid delayed retry remains in its window.

The bounded tenant selector needs a fair continuation across independent streams. A locked, conflicting or repeatedly failing head must consume only its bounded attempt, then allow other eligible heads to be examined. Record or advance a bounded continuation across passes without relying on process memory for durable recovery. The choice of exact scan order, continuation storage and safe retry delay is part of Decision 3. Preserve head-only sequencing within each stream. A pending event may recover by expiry only through its approved guarded transition. A claimed event may recover by expiry only through the approved original-lease/generation fence. Neither path infers job terminality from the deadline. Lease expiry alone must not release an abandoned claim to `pending` without establishing a new matching durable job.

Replay:

- only from `recovery_required`;
- same event row;
- same CloudEvent ID;
- same event type;
- same payload;
- same dedupe identity;
- same ordering sequence;
- known positive remaining budget under the original allowance;
- new tenant-bound AshOban job capped at the permitted remaining attempts;
- no new event emission record and no new dedupe reservation.

Replay MUST commit the transition from `recovery_required` to `pending` and a new delivery job for the same `org_id` and `outbox_event_id` in one governed transaction. Apply the persist-or-rollback rule of [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L959) to the replay enqueue. An existing job or a success-marked Basic conflict without a newly persisted matching job cannot satisfy replay. On failure, leave the event in `recovery_required` with its prior identity, dedupe reservation and stream cursor intact. TICK-78 must force and prove this path. In all four prior claim histories, use the authorized manual replay path with unknown and exhausted budget. Assert no replacement job, no new allowance and no event, cycle, dedupe or cursor mutation. With eligible budget, inspect the persisted job's limit and the matching outbox budget to prove both retain only the permitted remaining attempts, including debits from earlier cycles and pre-claim executions. For replay and for any automatic re-enqueue, run the actual generated integration with the original matching job still `executing`. Prove a new matching job persists for the winning cycle. Separately force a no-insert conflict and verify rollback of the cycle and event changes. AshOban defaults to infinite uniqueness across incomplete states when `trigger_once? false`. An old matching executing job can cause Basic to return a conflict indefinitely. Decision 3 must approve either a tenant-partitioned, cycle-distinct uniqueness identity within a certified framework envelope, or a supported framework uniqueness configuration that admits a new cycle despite the old executing job and proves a same-cycle duplicate cannot win. Neither can rely on cancelling, deleting, pruning or rescuing the old job, adding unapproved Ticketing payload fields, or application DML. [Generated uniqueness defaults](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L569-L588), [Basic conflict return](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L457-L475)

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
| TICK-78 | TICK-77 | Job-driven exhaustion, safe replay and idempotent test handler. Complete these with the actual generated worker and approved positive outcome evidence before the periodic child exists. Prove guarded final-error recovery under FORCE RLS, terminal external failures with an approved claim-generation design, compliant stored records and replay under forced no-insert contention. |
| Proposed tenant-scoped periodic reconciler child, ID unassigned | TICK-78, proposed | Governed periodic pass and the acknowledgement-independent integration proofs in §22. Depends transitively on the approved TICK-73 schema and TICK-77 writes. |
| TICK-79 | TICK-78, plus the proposed reconciler child | Final cross-resource regression, gated activation, verified merged-state docs and handoff. Collect the TICK-76, TICK-78 and reconciler proofs before closeout. |

The proposal retains all native edges. Add the new reconciler child's `blocked_by` edge to TICK-78 and add TICK-79's `blocked_by` edge to that new child after approval. Remove no edge and do not assign an issue ID in this draft. TICK-76 can run the governing-path proof after TICK-75 merges because it owns the final trigger. A TICK-72 prerequisite fixture or TICK-75 isolated proof does not close TICK-76's gate. Review each implementation candidate under the exact-head gates. Before any child affected by decision 3 becomes READY, approve the exhaustion design and reflect the selected lifecycle, file and schema scope, tests and dependencies in the JIP, SPEC and Plane proposal. Assess TICK-73 schema, TICK-77 claim writes and TICK-78 recovery in every option. If the chosen option changes enqueue, trigger or queue-engine scope, gate the affected TICK-72, TICK-75 or TICK-76 work as well. Retain the current graph until that reconciliation.

### Production rollout prerequisite

TICK-72 records the inputs and checks the local queue bounds. Before any deployed queue activation or horizontal scaling, the deployment owner must provide OBQC-1-CONCUR-002 evidence and TICK-79 must record it or track it as an open production rollout prerequisite. The deployment manifest must enforce `max_nodes`, including the HPA `maxReplicas` ceiling. Runtime admission for manual scaling must enforce the same cap and global connection budget. Run both `obqc1.verify_topology_consistency` and `obqc1.verify_runtime_policies` in CI against the manifests actually deployed and the policies from the same source. Demonstrate rejection of over-limit scaling and the approved `v42.io/obqc1-break-glass` path for SEV1/SEV0 only. It requires a valid incident ID, production namespace RBAC, audit logging and post-incident review. This prerequisite requires separate deployment scope and authorization if that infrastructure does not exist. T0-02A only verifies its bounded local and CI configuration and provides no production activation. TICK-79 must also record the reconciler's independently reviewed recovery matrix, tenant source and authorization, bounds/capacity, declared traffic class and retry/isolation proof, disabled-by-default rollout and stop evidence. Before deployed activation, verify deployment ownership, positive tenant input, RLS and fence proofs, and a pause/rollback path that stops future ticks and lets in-flight fenced work settle without changing event state or deleting evidence. Keep the shared queue rescue/pruning lock in force.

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

- TICK-78 covers job-driven §16 branches for both pending and both claimed states where reachable. Prove current-job association, original execution and generation fencing and stale rejection. The reconciler child owns no-ack recovery and injects the same-execution release/ack failure separately. Neither gate can be waived by a planning decision;
- with TICK-77, snooze and fetch again with the same job ID and numeric attempt. Use the persisted fetch `attempted_at` to distinguish executions, keep the attempt budget unchanged and reject late acknowledgement, release or recovery for the prior execution. If the identity cannot distinguish them, fail closed. In TICK-78 test a terminal never-claimed event behind an unresolved predecessor under the head-only guard;
- after Decisions 1 and 3, execute the real generated worker below the attempt limit on an ERR-1 non-retryable failure. Verify the required terminal queue acknowledgement, sanitized persisted record and zero subsequent delivery retries. Test each `§16` state via the real worker or its approved governed recovery path. The final-attempt fixture and the recovery-only successor's separate non-retryable check are both still required;
- the TICK-76 generated-boundary tests and TICK-78 integration distinguish a nil final-error lookup, a stale or no-longer-applicable recovery update, explicit generated cancel-with-error and successful final-error recovery. Inspect cancelled versus discarded rows and prove that cancellation does not establish event recovery without a matching governed outcome. Verify trusted pre-action and producer correlation and sanitized persistence under Decision 1;
- the reconciler child tests §16 fetch-before-task, producer/foreman loss, detached acknowledgement loss, database outage or unconfirmed write and acknowledged cancel/discard with lost notification or duplicate acknowledgement separately. Repeat write loss and lost confirmation after retry release, delivery/cursor commit and fenced recovery. In the reconciler and worker integration, refetch an already delivered event and prove the handler never runs and the cursor stays fixed. Queue acknowledgement and error persistence remain separate;
- missing-row evidence must fail closed unconditionally for a never-claimed event, current claim, earlier claim and earlier release. No event, claim, cursor or job may be mutated based solely on row absence;
- test snooze before claim while blocked by ordering or an earlier active lease, then reuse the same job ID and numeric attempt on refetch. Preserve the earlier lease and reject its stale acknowledgement with the execution fence. Probe a snooze request after the current execution claims and verify the locked dispatch path rejects it as a delivery outcome without decrementing the attempt or releasing the claim;
- explicit handler success delivers;
- job completion without handler acknowledgement cannot deliver;
- retryable failure returns to pending and retries;
- permanent failure enters recovery-required;
- if Decision 3 selects a recovery-only transition, exercise it for all four claim scenarios, including an earlier attempt's claim and cancellation before reclaiming. The reconciler never invokes the handler. For recovery-only, also verify no new delivery job or attempt, no reset of the original delivery budget and no retry of a terminal non-retryable failure. If an atomic re-enqueue option is approved, prove the prior job/cycle cannot deliver, the new job and event change commit together, and non-retryable failures cannot re-enqueue;
- in one execution, the actual generated worker with `on_error_fails_job? true` commits fenced terminal recovery and yields `discarded` for that same job and attempt. Under the representation approved in decision 1, inspect the persisted sanitized discard record and verify its classification. A `completed` job after successful recovery fails this case;
- TICK-78 runs the real generated worker through the approved, TICK-72-proven engine path and inspects stored retry and discard state separately after TICK-77. Inject synthetic secrets, raw PII, event bodies, business records and permission snapshots into fixture inputs and failure diagnostics, including the exception, meta and tags. Inspect persisted args, meta, tags, errors and attempt records for both paths. Verify that none of the injected data persists, that each stored record matches its classification in the representation approved in owner decision 1, and that formatted errors contain no raw exception or stack trace. Check the persisted retry or discard state against the ERR-1 classification and configured attempt policy;
- missing handler enters recovery-required;
- recovery-required does not advance cursor;
- successful replay commits a new matching job and the `pending` transition together without changing event identity;
- TICK-78 forces the Basic no-insert conflict under uniqueness locking during replay and inspects the persisted state. Verify that the event stays `recovery_required` with the original identity, dedupe reservation and cursor intact and with no additional job. If the approved architecture changes Basic behavior, retain the stock fixture and force the equivalent no-insert case through the actual approved replay path;
- crash after handler side effect but before acknowledgement causes duplicate handler invocation rather than event loss;
- idempotent test handler proves duplicate delivery is safe.

- TICK-78 runs the owning worker's classified-final-failure path with the acknowledgement write blocked. Verify fenced recovery commits while the queue row still has no terminal outcome, then allow the write and prove the same execution stores the approved discard. Separately exercise the outcome consumer with an applied terminal acknowledgement and a stale acknowledgement that changes zero rows despite callback success. No terminal handoff or governed mutation follows the zero-row case. Cover the reviewed claim histories, released-current-claim retry/terminal branches, nil/stale generated cancel, both shutdown branches and pre-action failures. An expired or obsolete owner cannot use the in-worker guard. The periodic child keeps the separate outbox-only proof.

### Periodic reconciler proof

- The proposed child runs the acknowledgement-independent cases from the review matrix under PostgreSQL 18.7. Withhold the matching queue row, acknowledgement or error entirely and prove recovery from outbox state alone on lease or lifetime expiry. Cover never claimed, current claim, earlier claim, earlier release and committed outcomes. Keep the queue absence-only negative from TICK-78. Verify before-deadline rows are unchanged and branch-only persistence/authorization proofs remain in TICK-72/76/78.
- Run the real reconciler and worker concurrently on the same eligible event. Prove exactly one accepted CAS, no stale delivery/transition and a single cursor result. Cover job release after retry, expiry of an earlier lease, a never-claimed pending deadline, and lost acknowledgement after delivery or recovery commit. No dispatch after committed delivery or cursor acknowledgement.
- Prove valid single-tenant scanning and transitions under constrained-role FORCE RLS, wrong-tenant isolation and fail-closed entry with no trusted tenant. Prove the process cannot enumerate tenants or use an unapproved actor.
- Crash during a pass before and after an event transaction commits. Restart and prove no repeated committed transition, delivery or cursor mutation. Verify batch selection and processed-row limits, pass duration, cadence and concurrency caps with a backlog and simultaneous wake-ups. A held lock or failed pass cannot create unbounded work.
- Leave a terminal job's event behind an unresolved predecessor, then advance the head under the normal guarded transition. Verify the reconciler does nothing before cursor advance and revisits the stream on a bounded later pass. Validate each approved expiry path and any atomic re-enqueue rule without reopening an existing job or resetting the delivery budget.

- In TICK-78, before the periodic child exists, drive verified producer cancellation and exhaustion, including a later attempt while an earlier one holds a claim. Exercise the approved evidence producer and consume its trusted terminal outcome independently from the owning attempt's fence. Drop or repeat the handoff around commit and prove no false/stale write. Before the periodic child exists, commit applied terminal evidence for a later attempt while an earlier claim lease is live. Retain it against the earlier generation and DB-time due point without mutating the event. Restart the approved job-driven consumer before expiry. It must reconsider the authorized retained outcome after expiry within its approved bound and recover exactly once. Repeat with the original generation changed before reconsideration and verify rejection. Missing durable outcome must fail closed on the job-driven path. The reconciler tests missed handoffs later. Test guarded replay with the old matching executing row and a separate no-insert rollback through the actual generated path. For recovery-only, TICK-78 also proves the designated role can make an authorized replay decision from the durable blocked-head handoff without relying on the periodic pass. Establish the original and remaining allowance through the selected durable accounting path, including actual pre-claim exposure and previous-cycle usage or a proven conservative reservation. Then exercise manual budget denial and eligible persistence under §16. An injected remaining counter alone supplies no proof. The reconciler child owns notification recovery across process loss under §27.
- Pause a real test delivery across lease expiry and reconcile on a second node. If the selected manual policy requires fresh retryable evidence, the paused execution is unclassified. Prove automatic and manual replacement both fail closed, resume the old handler, then reject late writes and old-job dispatch. Prove eligible replay on a separate event with valid fresh classification and budget. If the separately approved interruption policy applies, permit only authorized manual replay from the fenced recovery with verified remaining budget and the exact permitted interruption evidence. Prove old refetch cannot dispatch the new cycle. In both branches, test stale release/recovery/acknowledgement independently of replay and use an independently eligible retry of the idempotent test handler after a prior effect to prove one logical effect and one cursor commit. If manual replay races an in-flight effect, repeat the same effect assertion across nodes.
- For any approved automatic re-enqueue, crash before retry classification commits, exhaust jobs before any claim, and consume the last remaining attempt. Begin with a retryable record for N, then crash N+1 before recording its classification, including pre-claim and reservation cases. Missing, non-retryable, stale or exhausted evidence must not create a job. Test the selected automatic fallback across those ineligible heads, including its visibility, authorized owner, blocked successors and no unauthorized replay. For an eligible retryable event, prove the new job/cycle commits with the old matching job still executing, crash before and after commit, and force a no-insert return with complete rollback. An old resumed or refetched job cannot claim the new pending cycle. For recovery-only, verify the approved manual disposition and replay owner, alert/visibility, blocked ordering and no automatic job.
- Prove fair progress with more heads than a batch and a repeatedly locked, conflicting or failing head. Prove a successor unblocked after its original cutoff gets the approved fresh head window. Fault the selected head-deadline writer under §27 using a never-claimed and a released pending head. Test valid retry delayed in staging and with node clock skew, including before the approved not-before and staging window have elapsed. Persist and compare all outbox deadlines using DB UTC. Maintain bounds on scanned and attempted work, pass duration and overlap.
- Test revocation during a pass. Revalidate tenant/actor authorization per candidate write transaction and stop remaining work before access when the authorization is revoked. Test the approved driver's positive authorized wake-up, duplicate ticks, restart/shutdown and a stalled or unavailable delivery queue. The independent outbox pass must not depend on queue progression. Inject failures for the selected driver and verify its declared recovery retry profile, bounded jittered backoff, stop policy and isolation from delivery under load (§27).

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

**Reconciler documentation impact.** UPDATE the §23 paths already listed. In `ticketing/docs/platform/runtime.md`, record the periodic driver, approved tenant input, cadence, capacity, failure backoff and isolation from delivery, pause and rollout. In `database.md` and `tenancy-and-authorization.md`, record the deadline and fence evidence, constrained-role FORCE RLS and no queue-row dependency. In `testing-and-quality-gates.md`, record the reconciler matrix, races, crash restart, ordering, execution freshness and failed-pass isolation proofs. CREATE the existing planned `outbox-and-job-delivery.md` and `JIP-T0-02A.md` handoff with the owner scope decision, approved lifecycle/bounds and verified merged-main evidence. Document only merged behavior. Do not create Occurrence or admission-policy dossiers in 02A.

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
- the approved job-driven outcomes and reconciler disposition have their named owners. Prove safe replay and any approved automatic re-enqueue while the original job remains executing, and rollback if its conflict establishes no new job;
- the periodic outbox reconciler proves outbox-only evidence, bounded fair progress, single-winner fencing, no post-commit delivery, cross-tenant isolation, crash idempotence and predecessor ordering;
- TICK-79 verifies reconciler rollout, pause and documentation alongside the shared queue boundary;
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
3. **Selected scope: bounded, tenant-scoped periodic outbox reconciler.** On 2026-12-03 the owner selected this path over deferring stranded-event recovery or keeping the no-scheduler scope. It covers missing acknowledgement, lost confirmation or notification, unresolved completion/cancellation and stuck claims/pending events as governed outbox deadlines become eligible. The same pickup and cursor fences preserve already committed delivery and recovery. It does not turn a missing row into terminal evidence. The administrative/topology negatives, early non-retryable outcome and error/correlation branches remain separate gates. See §16 and §22.

   **Remaining decisions within the selected path**

   - **Disposition, replay responsibility and uniqueness.** Decide whether recovery-only with a blocked stream head is acceptable. If so, designate the authorized internal role or process that receives the visible blocked-stream alert, reviews it, and invokes governed replay under a recorded policy. No operator replay API/UI or implicit human capability is added. Recovery-only costs: TICK-73 persists deadline/cycle, recovery disposition and the durable allowance plus debit or reservation evidence below. TICK-75 initializes allowance and job binding. TICK-72/76 qualify pre-claim accounting and the current-cycle envelope. TICK-77 fences execution and debit/release, and TICK-78 proves alert-to-authorized-replay and the real remaining budget across cycles. Alternatively, approve automatic re-enqueue only for positively classified retryable work with a verified remaining budget. It adds TICK-73 decision-evidence/attempt storage, TICK-75 initial budget and cycle persistence, TICK-76 validation and proof of any generated-argument/uniqueness compatibility, TICK-77 durable debit/release and budget fences, and TICK-78 replay/terminal evidence. Either route that creates a replacement job must choose an approved tenant-partitioned cycle-distinct key or supported framework uniqueness override and prove §16 persistence against an original executing row. Using a cycle discriminator in framework job data requires an approved profile/authority review. A framework override must prove same-cycle dedupe and cannot bypass the queue topology lock. No option is selected.
     - **Manual replay classification.** Within recovery-only and any other option with manual replay, the owner chooses whether fresh positive retryable evidence remains mandatory or a specifically authorized interruption without a classification can qualify. The former blocks the paused-handler case and requires a fresh eligible replay fixture separately. The latter needs canonical reconciliation of ERR-1/OBQC-1 and an approved, audited interruption reason and evidence under the same tenant/cycle/fence. It permits only governed manual replay after recovery and verified remaining original budget. Known non-retryable, invalid or stale evidence never qualifies. Automatic re-enqueue always needs fresh positive retryable classification. TICK-78 proves the selected rule and the reconciler child proves the cross-node branch in §22. No option resets the attempt allowance.
   - **Fallback when automatic re-enqueue is ineligible.** Decision 3 must select a fallback for unknown classification/budget, no remaining attempts or a non-retryable failure. Either leaves the head and its successors blocked and preserves the identity, budget and cursor. Neither creates a job or authorizes re-delivery of a non-retryable failure.
     - Approve the guarded move to `recovery_required` and a sanitized blocked-head alert for an owner-designated, authorized recovery operator. The operator owns investigation and any separately policy-eligible replay. This needs a recovery disposition write, alert custody and a governed support workflow. TICK-78 and the reconciler child prove exactly one transition and visible handoff across duplicate passes, no automatic job, blocked successors and denial of ineligible replay.
     - Keep the head's lifecycle state and persist an approved worker-visible delivery hold for that tenant, event and cycle with the escalation intent in one governed transaction. This costs TICK-73 durable hold evidence, TICK-76 entry/refetch checks and TICK-77 a hold check in the same claim CAS as the ordinary guards. Pause admission and recovery of held work under the disposition choice below. Race the hold and the original worker. If the hold wins, claim and new dispatch cannot follow under the approved ordering rule, including after restart. A winning claim invalidates the hold's observed fence and forces eligibility to be re-evaluated. TICK-72 proves the selected framework admission boundary. TICK-76 tests the hold at setup, refetch and before dispatch. TICK-77 tests the hold winning the claim/release and admission/reservation CAS. TICK-78 tests reservation on replay and both job-driven recovery guards, including an applied cancel after the hold whose consumer must leave the hold and intent intact. TICK-75 checks initial reservation where it applies. The reconciler child wakes the original job after escalation for never-claimed and released pending heads. For a claimed execution, hold selection cannot win under a live lease. Let the lease expire, commit the hold and resume the original execution. Verify no new dispatch under the selected ordering rule and no completion, release, recovery, replacement job or cursor write. An already-started handler effect may finish and remains subject to the existing idempotency proof. Prove independent streams progress while the hold stands. The designated runtime on-call role owns triage and escalation to the domain owner under an approved runbook.
       - **Dispatch start under a hold.** The owner chooses whether dispatch starts at a committed one-use admission or at protected handler entry. Under the first option, TICK-77 commits a cycle/execution/generation-bound admission under the same hold and lease fence. The original execution owns the interval after that commit and may enter the handler once, even if expiry and a hold occur before the call. Refetch or restart cannot inherit that admission. The hold forbids all later admissions and outbox writes by that execution. The second option requires a proved framework handoff that serializes actual handler entry against hold commitment across nodes. The hold owns the pre-entry interval and suppresses the call if it wins. A read followed by an unprotected call does not qualify. TICK-76 proves the loaded handler-entry behavior, TICK-77 proves the ordering fence, and the reconciler child pauses the worker immediately after the final successful check, before the handler call. Exercise both race winners across expiry, count handler entries according to the chosen rule and reject stale writes in both cases. Price any admission storage or handoff changes through Decision 4.
       - **Hold disposition.** The owner can approve terminal handoff for T0-02A. The designated runtime on-call role escalates to the domain owner. No action in this increment clears the hold or resumes even a cancelled job. The reconciler child and TICK-78 prove persistent blockage after handoff and after applied cancellation. Alternatively, approve in-increment disposition by an explicitly authorized internal domain recovery role. TICK-78 proves the single fenced transition to `recovery_required` defined in §11, including race loss, unauthorized denial and a cancelled original job. It never reopens or reuses the old job. Any later permitted replay follows §16 and requires a new job. The latter route needs approval of the exact governed action, scope and fixtures under Decision 4.
   - **Durable operator handoff for the selected disposition.** Recovery-only and the fenced fallback must persist a sanitized notification intent with the recovery commit. For the unchanged-state fallback, commit the intent with its hold. The intent uses a stable tenant/event/cycle disposition key so restart or repeated scans cannot duplicate it. The reconciler child owns bounded, tenant-authorized publication and retry of pending intents independently of delivery eligibility, including when `recovery_required` is skipped by the recovery selector. After a lost reply retry with the same key and prove receiver deduplication before confirming publication. Test death before publication and reply loss across restart for the selected route in all four claim histories, with one operator-visible handoff and no repeated recovery or dispatch. Test duplicate ticks and restart before storing dedupe completion for the unchanged-state route. Price TICK-73 intent/dedupe persistence and the relevant governed write and publication paths. Decision 4 must approve any exact new schema, publisher, tests or operational tooling paths. No notification service, job queue or production delivery handler is implied. The reconciler child also tests repeated recipient refusal or unavailability through the approved publication retry cap. Retain actionable durable intent and escalate to the designated owner without relying on the failing recipient. Revalidate tenant and publisher authority immediately before initiating the send. Revoke after selection and prove no unauthorized send or completed marker. Test that unrelated authorized intents still progress within bounded batches and delivery capacity. At final refusal, durably record exhaustion with a pending escalation under a stable escalation key. The reconciler child crashes after that commit and before escalation, restarts, and proves the named owner receives it. Repeat with a lost escalation reply and prove dedupe and unchanged delivery state.
   - **Durable execution freshness, retryability and budget.** For both automatic re-enqueue and recovery-only with manual replay, bind the original allowance and durable debits or conservative reservation to trusted execution evidence across cycles. Use one of the following tenant-bound accounting routes, including pre-claim exposure. For automatic re-enqueue and the strict manual policy, also bind retry classification to the current cycle and exact execution. Initialize cycle and allowance with enqueue. At each new execution, durably advance the execution fence and invalidate the prior classification before any path can act or fail pre-claim. Publish the approved ERR-1 code/category/retryable fields and timing in a governed failure write for that exact execution. A late prior result cannot restore eligibility. At write time the periodic CAS must prove the classified execution is the latest admitted one, that every possible execution has passed this barrier, and that distinct remaining budget evidence permits another delivery. If framework work could start before freshness is committed, the earlier record cannot authorize re-enqueue. A reserved budget alone does not make classification fresh.
     - **Fetch/setup barrier.** TICK-72 and TICK-76 prove a certified per-job boundary at or before setup, before task start and any lookup or pre-action execution that can bypass admission. A shared fetch grants no tenant access. Resolve the one job's certified tenant and authorized system context before entering the governed admission transaction with transaction-local RLS. TICK-77 fences the durable write. Fault that write before it starts, on failure and on rollback. If the hold option applies, inject a hold between selection and the write. The same tenant CAS must reject the stale admission or reservation without spending budget or starting execution. The framework either prevents execution or shows prior outbox state already disqualifies N's classification. Price any loaded engine/setup and profile changes or reject this route if coverage fails.
     - **Earlier reservation.** TICK-75 establishes authorized tenant and transaction-local RLS at governed enqueue. TICK-77 preserves the same scope for retry release, and TICK-78 for replay. Reserve and invalidate before making an initial or later execution eligible. TICK-72 and TICK-76 prove the framework cannot start an unreserved attempt, including a pre-action retry. Fail, roll back or skip the reservation before activation and at the framework boundary. If the hold option applies, inject a hold between selection and the write. The same tenant CAS must reject the stale admission or reservation without spending budget or starting execution. Prove either no execution crosses it or prior durable state disqualifies N's evidence. Price reservation and fence changes to enqueue/retry/replay and compatibility evidence for any framework hook.
     - For either route, the reconciler child starts with N's retryable record in each claim history. Fault admission or reservation as above and prove the selected invariant without a later worker write. The durable lease or pending deadline survives. On expiry the bounded pass reaches the approved disposition from outbox evidence alone. If execution freshness or budget is unknown, test the approved fallback with zero replacement jobs. Repeat the separate case where N+1 is admitted and then crashes before classification.
     - A row extension changes TICK-73 fields/indexes/snapshots and TICK-75 initialization. A separate governed record changes TICK-73 schema and adds a transaction participant to TICK-75 enqueue and TICK-78 replay. TICK-72 proves the pre-action admission boundary, TICK-76 validates the loaded profile/execution identity, TICK-77 fences execution, claim and release writes, and TICK-78 proves terminal evidence and replay. The reconciler child starts with retryable evidence for N, begins N+1 and crashes it before a classification write, including pre-claim and reservation variants. Require no job in all four claim histories. Retain the empty-evidence, pre-claim exhaustion and final-attempt tests.
   - **Job-driven terminal proof.** TICK-78 still needs verified producer cancellation/exhaustion before the periodic child exists. Choose an approved framework acknowledgement producer that durably hands off an applied terminal write at commit, or an approved source of persisted positive terminal evidence delivered through a narrow governed interface. The first may change TICK-72 engine/config, TICK-73 handoff schema, TICK-75 job binding, TICK-76 job context/compatibility and TICK-77 attempt/generation writes. The second needs an authorized evidence producer and durable record/consumer. TICK-72 verifies the selected observation boundary and prohibits application queries to queue storage. TICK-73 owns its approved retained evidence shape, TICK-75 persists the initial job/cycle binding, TICK-76 validates the current cycle and compatible envelope, and TICK-77 writes the actual execution/claim fence and retry-release timing. Both need TICK-78 replay and terminal-evidence code/tests, including applied and zero-row stale acknowledgements, the crash window between acknowledgement and handoff, lost reply, duplicate signals and a terminal execution with an earlier valid claim. Preserve the original job ID/attempt/`attempted_at` to outbox cycle and actual claim-generation binding. No direct queue query by application code, inference from an absent row or mutable current generation as a substitute is permitted. No scope is implied for producer hooks or a consumer resource. If the positive outcome never becomes available, this path fails closed and the reconciler alone may act when outbox expiry qualifies. Periodic recovery can use expiry for pending/no-claim or expired claimed state only under its approved predicate and transition. It never supplies job terminal evidence for TICK-78. Each option must retain original claim binding and a DB-time reconsideration deadline if applied evidence arrives while an older lease is live. TICK-78 proves bounded restarts and due-work reconsideration under the approved consumer before the periodic child exists, with exactly-once recovery or rejection on changed generation. Price any wake-up and evidence paths under Decision 4.
   - **Early non-retryable discard below the attempt limit.** Separate this choice from selecting the positive-outcome evidence producer. The real generated-worker fixture needs `discarded`, the Decision 1 stored record and zero further delivery retries.
     - A supported generated-worker/profile change alters the loaded generator or certified worker envelope/outcome. TICK-72 requalifies the dependency, loaded capabilities and record fixture. TICK-76 requalifies generated module names, tenant preparation, entry and final-error behavior, and initial/previously deployed compatibility fixtures. TICK-77 preserves classified failure and the original fence. TICK-78 repeats before/after acknowledgement, below-limit discard and no-retry fixtures. Decision 4 must approve any exact additions to the TICK-72 dependency/config/fixture boundary and TICK-76 trigger/fixture paths and any new TICK-77/78 action or test path. An upstream change also needs renewed lock and certified profile evidence. TICK-76 must show how the loaded profile makes the committed non-retryable disposition available to the producer after worker death. TICK-72 requalifies any required producer or framework change. TICK-78 runs all three post-commit/pre-return fixtures in §16. A worker-return-only change cannot meet this gate.
     - A framework-owned engine or acknowledgement integration changes how a classified failure becomes an applied terminal write, with the generator retained unless the integration needs a new worker result/context. TICK-72 proves the exact engine/acknowledgement and persistence profile, applied versus zero-row writes, retry/cancel/discard and correlation. TICK-76 must prove loaded worker compatibility with the integration and requalify profile/payload if changed. TICK-77 retains the fence and TICK-78 proves recovery then applied discard, zero retries, stale/lost acknowledgement and commit-window behavior. Decision 4 must approve each new integration module, config, optional handoff storage migration/snapshot, proof fixture and generated-worker path if affected. TICK-73 needs schema work only if the integration adds durable evidence fields or a record. TICK-72 proves the framework acknowledgement consults trusted committed non-retryable evidence before the hard-exit retry, monitored timeout retry or shutdown cancel write. TICK-78 runs all three post-commit/pre-return fixtures in §16 and keeps the no-write fixture separate.
     - A `cancelled` alternative requires a canonical successor and the coordinated Decision 1 gate updates before approval. The existing shutdown and generated-cancel branches still require their distinct fixtures.
   - **Tenant source, progress and bounds.** Choose explicit owner-provisioned tenant registrations with a separately authorized, revocable system context, or a scoped tenant-specific invocation supplied by an existing authorized operational source if verified. Registration needs approved runtime configuration/validation, membership or capability revalidation, and removal/restart semantics. An external invocation needs a governed caller identity, explicit org authority, unavailable/revoked-source handling and deployment scope. Both revalidate per candidate write transaction and forbid enumeration or tenantless fan-out. Approve the database-time lifetime/head-activation writer, staging/backoff allowances, fair bounded continuation/scan strategy, maximum batch duration, cadence, batch size, and connection/concurrency limits. Keep the inherited 120-second lease and 60-second timeout unless separately approved. Approve duplicate-tick and shutdown behavior and prove a positive wake-up during a stalled or unavailable queue. Nothing here authorizes a new external endpoint or unbounded timer.
     - **Head activation at cursor advancement.** If selected, TICK-77 writes the successor's pending deadline in the same guarded Ash transaction as predecessor delivery and cursor advancement. Fault or roll back the timing write and prove delivery/cursor advancement roll back with it. Retry the transaction and prove one fresh DB-time window for the verified head. The reconciler child verifies when that head can expire. TICK-75 must initialize the deadline for a head enqueued into a new stream and for one enqueued after a caught-up cursor advance found no successor. Use the serialized cursor state and write the deadline in the same enqueue/event/reservation/job transaction. TICK-78 owns the manual replay deadline, and the reconciler child owns the approved automatic replacement deadline. Both write it with the new cycle and matching job even when the cursor does not move. Fault each timing write and prove the entire transaction rolls back. Retry and prove one DB-time window, and preserve the distinct no-insert rollback proof.
     - **Head activation at first observation.** If selected, the reconciler child proves its bounded, fair outbox-only selector can revisit a verified current pending head with no deadline. Fail or roll back the first write. A later pass must select it again and establish a fresh DB-time window exactly once through its tenant CAS, even with duplicate observations and no queue evidence. No expiry disposition runs before the window exists and expires.
   - **Driver traffic, retry and isolation gate.** Both deferred drivers perform recovery work. Declare traffic class `recovery` and the explicit OBQC-1 `recovery` retry profile with bounded exponential backoff and jitter for retryable pass/invocation failures. Separate normal cadence from failure retry timing. Specify the failed-pass retry budget, upper delay, concurrency and safe stop for terminal or unauthorized inputs before readiness. A supervised in-process OTP driver must prove a dedicated bounded execution path and connection budget that leaves delivery capacity available. An authorized external tick must prove caller-side retry and overlap bounds plus a bounded application invocation path. Neither needs an Oban queue. For each selected driver the reconciler child injects unavailable DB/action, repeated failure and denied tenant cases, observes backoff and exhaustion without synchronized retries, tests continued delivery capacity and checks wake-up with the delivery queue stalled. Prove duplicate wake-up, restart/shutdown and no retry on invalid/revoked authority. TICK-79 records the effective configuration and isolation proof. [OBQC-1-TS-001 and OBQC-1-BACKOFF-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L821)

   **Capability evaluation, 2026-12-03.** Hex stable metadata reports Ash 3.39.0 and AshPostgres 2.16.0 on the installed baseline, and AshOban 0.10.3 and Oban 2.24.2 as the selected but uninstalled prerequisites. This is source and API evidence. TICK-72 still owns resolved lock/audit and approved loaded-code evidence.

   - **ADOPT for the draft: Ash 3.39.0 and AshPostgres 2.16.0 governed action.** Keep per-tenant authorization, explicit system context, FORCE RLS and transaction-local tenant setup. Use the tenant option on `Ash.transact/3` and database-enforced version/CAS under the same transaction as each guarded write. A failing predicate or write rolls back that candidate. Process memory or a scheduler singleton does not arbitrate worker/reconciler races. Existing Ash stack, migrations and focused proof suffice to evaluate the mechanism. Exact new schema costs depend on the selected representation. [Ash transaction documentation](https://hexdocs.pm/ash/3.39.0/Ash.html#transact/3), [Ash optimistic lock](https://hexdocs.pm/ash/3.39.0/Ash.Resource.Change.OptimisticLock.html)
   - **REJECT: AshOban 0.10.3 generated scheduled trigger and tenantless scheduled-action fan-out.** `scheduler_cron`, `where`, `read_action` and `list_tenants` can narrow and stream records, then enqueue generated work. The trigger scheduler can accept a static single-element `list_tenants` and a bounded filtered read. Its control job still lacks a certified single-tenant identity, OBQC-1 prohibits governed tenant-resource access from it, and it streams before separate inserts. A scheduled-action worker supports explicit `args["tenant"]`, which differs from the prohibited tenantless fan-out and first-tenant fallback. That support does not authorize using scheduled actions as this increment's periodic driver. The separate delivery trigger stays `scheduler_cron false` with the certified tenant/payload and no serialized actor. [AshOban trigger DSL](https://hexdocs.pm/ash_oban/0.10.3/dsl-ashoban.html#oban-triggers-trigger-scheduler_cron), [generated scheduler](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L237-L273), [explicit-tenant scheduled worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_action_workers.ex#L85-L151), [OBQC tenant rule](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.3.0.json#L943)
   - **REJECT as the required driver: Oban 2.24.2 Cron job calling an Ash action.** Its static crontab and leader-based enqueue can supply configured args, but a Cron job supplies no tenant or actor authority by itself. Even a separately authorized per-tenant job would rely on queue persistence, staging and fetch on the same shared Oban system the reconciler must tolerate failing. Its insert is separate from the governed event transaction, Cron leadership cannot fence delivery races and repeated ticks still need CAS. Leave Cron off for this increment. [Oban Cron](https://hexdocs.pm/oban/2.24.2/Oban.Cron.html)
   - **DEFER driver selection: supervised tenant-bound OTP tick or an authorized external tenant-specific tick.** An OTP timer can run without writing queue rows, restarts under supervision and can invoke the governed Ash action for one already authorized tenant. It has no durable authority, fence or cross-node exclusion of its own. An external tick also needs a separately governed identity, tenant authorization and deployment ownership. It must not expose a public mutation endpoint or tenantless fan-out. Either requires bounded wake-ups and a revalidation/stop policy. No new library is needed for OTP. A new external service or activation surface needs separate file, operations and rollback review. [GenServer](https://hexdocs.pm/elixir/1.20.4/GenServer.html), [Supervisor](https://hexdocs.pm/elixir/1.20.4/Supervisor.html)

   **Shared queue and ownership.** The selected path does not change the shared queue or enable Lifeline, Pruner, or another shared-table rescue/removal plugin. TICK-72 retains both authority prerequisites, the topology proof and the active queue tests. TICK-73 reflects any approved durable schema/fence and FORCE RLS check. TICK-75/76/77/78 retain their proof boundaries subject to approved effects on cycle-binding writes and worker guards. The proposed separate reconciler child owns periodic invocation and full outbox-only recovery proof. TICK-79 depends on that evidence and verifies the rollout and merged docs. No child becomes READY from the scope decision alone.

4. **Approval and new scope.** Approve the successor JIP after independent and orchestrator review, then accept the derivative spec. Explicitly authorize any new authority, engine, dependency, migration, worker-profile, fixture, recovery or deployment work required by the selected options. Before adopting the new child, approve the exact candidate allowances below. These paths are a proposed ceiling for review. They do not amend any live allowlist.

   - Proposed new child paths: `ticketing/lib/ticketing/outbox/reconciler.ex`, `ticketing/lib/ticketing/outbox/reconciler_driver.ex`, `ticketing/test/ticketing/outbox/reconciler_test.exs` and `ticketing/test/ticketing/outbox/reconciler_driver_test.exs`. The proposed paths separate governed invocation and the periodic driver. Driver choice can narrow this list.
   - If the approved driver or interface needs wiring, request separate allowance for `ticketing/lib/ticketing/application.ex`, `ticketing/config/runtime.exs`, `ticketing/lib/ticketing/outbox.ex` and `ticketing/lib/ticketing/outbox/outbox_event.ex` before edits. Confirm the last two proposed eventual module paths against the accepted resource layout. No existing child receives these paths implicitly.
   - Neither early-discard route grants a new path. For a generator/profile route, evaluate the candidate edits to `ticketing/mix.exs`, `ticketing/mix.lock` and the already referenced resource candidate `ticketing/lib/ticketing/outbox/outbox_event.ex` against the original allowances. For a framework integration route, evaluate `ticketing/config/runtime.exs` and `ticketing/lib/ticketing/application.ex` against the original allowances. Files for an engine, acknowledgement producer or new fixture are not implied by either route. Require the exact module, fixture, resource and migration/snapshot paths from the chosen design before any widening. The existing fixture boundaries remain the historical JIP §§5–6, 21–23 and SPEC §§8–10 cited below.
   - Any worker-visible hold, durable alert intent/dedupe, notification publication or admission/reservation hook is conditional on the selected option. Return the exact affected schema/snapshot, module, configuration and test paths for Decision 4 approval. No new allowance is listed by this correction.
   - Approve any TICK-73 deadline/revision fields, exact generated migration/snapshot paths and TICK-75/76/77/78 changed paths after choosing the representation. A new resource, reconciler queue, plugin, external deployment config or public endpoint has no file allowance under this proposal. Return any required additional exact path for approval. TICK-79 retains the derived documentation paths in §23 and must record rollout evidence.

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
- Extend the shared-table and administrative verification, distinguish lost acknowledgements from recorded outcomes, and add separate correlation and queue branch fixtures. Record the 2026-12-03 selected reconciler scope, tenant-only capability evaluation and proposed child.
- Define guarded delivery and recovery transitions, the outbox deadline/fairness proof, replaced-job uniqueness gates and narrower decisions for progress and trusted job evidence.
- Separate the owning worker's final recovery write from a recorded terminal-outcome consumer. Specify execution-fresh classification, the automatic option's fallback, early-discard alternatives and driver traffic policy.
- Leave the predecessor byte-for-byte intact. This successor and its derivative await review and owner acceptance.

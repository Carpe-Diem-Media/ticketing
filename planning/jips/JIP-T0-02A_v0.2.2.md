# JIP-T0-02A v0.2.2 — Durable Domain Outbox and Tenant-Bound Delivery Substrate

**Status:** APPROVED on 2026-12-04 at reviewed head `bed8108ee3426e5a1cb38d74b2e1496aeafe9046` after independent review r30 PASS. Implementation remains non-READY pending the orchestrator readiness gate. The §24 qualification stops apply to the assigned work.
**Approval:** The owner explicitly approved JIP-T0-02A v0.2.2 and accepted SPEC-T0-02A v0.1.1, including every Decision 4 bound, the exact file allowances and migration/snapshot paths. This includes `ticketing/lib/ticketing/outbox.ex` for domain registration of the new reconciler registration resource only. The owner also approved the narrow §11 Ash-native exception for static `SET LOCAL transaction_timeout = '1500ms'` inside governed delivery and disposition transactions only. The exact signing configuration and key custody require separate owner approval. The assigned work provides the signing and transport feasibility qualification evidence.
**Roadmap:** T0, Tenant-scoped GA pending sale
**Increment:** T0-02A platform prerequisite only
**Plane discovery:** TICK-65
**Resolved authority gaps:** TICK-66 (job envelope), TICK-88 (shared queue) and TICK-89 (wrapper acknowledgement, AshOban capabilities and dedicated registry read).
**TICK-90:** Done. The owner accepted the fenced schedule-versus-disposition race without an authority successor or a new implementation dependency. See §§16 and 27.
**Successor to:** [JIP-T0-02A v0.2.1](JIP-T0-02A_v0.2.1.md). Its historical approval remains on record. The new authority makes it and its derivative SPEC v0.1.0 stale for execution.
**Refresh scope:** Reconcile the TICK-88 authority repair and merged technical prerequisites within the existing implementation boundaries.

## 1. Objective

Establish the smallest reusable Ash-native durable domain-event outbox and delivery substrate required before implementing root Occurrence creation.

This increment creates no product event producer and no production delivery mapping. Its purpose is to make the later producer transaction capable of atomically committing domain state and a canonical durable event, then delivering that event at least once through a tenant-bound AshOban worker without tenant-wide scanning, ordering overtakes, duplicate emission within EVT-1 dedupe windows, or silent job-loss gaps.

T0-02A must be merged and verified before T0-02B may implement OccurrenceAdmissionPolicy persistence plus root `EVT-2.create_occurrence` and `ticketing.occurrence.created.v1` emission.

## 2. Fresh baseline and governing evidence

The implementation baseline is [main@7fe7e02](https://github.com/Carpe-Diem-Media/ticketing/commit/7fe7e02eb30db7a1c139138a4c2dc28a02604422). The authority snapshot is [main@881a115](https://github.com/Carpe-Diem-Media/ticketing/commit/881a115aafdc55f52d7a7602170b212e793ca47c), which installed TICK-89 in [PR #78](https://github.com/Carpe-Diem-Media/ticketing/pull/78) on 2026-12-04. [PR #76](https://github.com/Carpe-Diem-Media/ticketing/pull/76) previously resolved TICK-88. CANON generation provenance identifies generator commit `2e50ccc30d519ed28979e89752d3d7366b0aa616`. The [ROADMAP](../../authority/planning/ROADMAP.md) and [active T0 tracer](../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) place T0 next.

[PR #64](https://github.com/Carpe-Diem-Media/ticketing/pull/64) merged TICK-71, which is Done per the orchestrator's Plane handoff. The baseline retains `Ticketing.Outbox.EventDescriptor`, `Ticketing.Outbox.CanonicalJSON` and the pinned runtime EVT-1 3.0.0 registry, with focused tests. Its prerequisite edge to TICK-74 is satisfied.

| Authority | Installed version | Relevance |
|---|---:|---|
| CANON-1 | 2.0.22 | Canonical suite pinning |
| EVT-1 | 3.0.0 | Event envelope, registry, dedupe and ordering |
| EVT-2 | 3.1.0 | Future occurrence event and producer semantics |
| TEN-1 | 2.1.0 | Tenant boundary, FORCE RLS and the table-specific queue exception |
| IAM-1 | 4.2.0 | Actor and capability model |
| IAM-2 | 1.5.0 | Authorization support |
| ERR-1 | 2.0.1 | Error registry and persisted job error shape |
| OBS-1 | 2.9.1 | Tracing, metrics and logs |
| LOCKS-1 | 3.0.0 | Concurrency and tenant-partitioned uniqueness |
| OBQC-1 | 2.4.0 | Tenant-safe jobs, internal queue storage and replication |
| DATA-1 | 2.0.3 | Export-job IDs-only arguments and size cap |

PR #78 updated only CANON-1, TEN-1 and OBQC-1. TEN-1 and OBQC-1 pin one another's installed minimums. OBQC-1 2.4.0 is the owner's minor release. EVT-1 3.0.0 remains installed, with artifact SHA-256 `8c49bdee785f70cd26cece299f7251a854eaa7c2de4ca34fe2904a48024db0bf`. The installed queue gates are [TEN-1-GATE-146](../../authority/contracts/TEN-1/extracted/TEN-1_Test_Gates_v2.1.0.json#L1220) and [OBQC1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L290). The engine gate is [OBQC1-ENGINE-ACK-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L381).

SEC-04 and MAINT-02 are merged. MAINT-02's [handoff](../../ticketing/docs/handoffs/JIP-T0-MAINT-02.md) records the 18.7 acceptance baseline, temporary workstation skew, TICK-86 and TICK-87. Plane status is limited to the handoff evidence supplied for this JIP. TICK-88 is Done and TICK-72 is Planning. Confirm current dependencies and affected child scope in Plane before readiness. This JIP makes no disposition for the separate TICK-68 incident.

A material change in authority, tracer, implementation baseline or prerequisites requires another freshness check before work advances.

## 3. Technical baseline and capability decisions

Current application baseline is Elixir 1.20.4 / OTP 29.1.2, Phoenix 1.8.17, LiveView 1.2.15, Ash 3.39.1, AshPhoenix 2.3.26, AshPostgres 2.16.0, Ash SQL 0.9.1, `yaml_elixir` 2.13.0, Ecto 3.14.3, Ecto SQL 3.14.0, Postgrex 0.22.4 and Phoenix.HTML 4.4.0. Bandit is 1.15.0, DNSCluster 0.3.1, Tailwind wrapper 0.5.2 and Tailwind CSS binary 4.3.5. PostgreSQL 18.7 is the approved acceptance baseline. The workstation-only 18.6 skew exception ends on 2026-12-17 and cannot satisfy the 18.7 RLS and upsert gates. MAINT-02 owns the workstation follow-up. AshOban and Oban are still absent from the lockfile. The owner-approved JIP-T0-SEC-05 (TICK-91/92, [PR #80](https://github.com/Carpe-Diem-Media/ticketing/pull/80)) moved main to these three lock versions at merge `7fe7e02` as patch-level security baseline maintenance for T0-02A. Per SEC-05, re-verify this baseline against patched main through TICK-72 qualification and obtain owner reapproval if qualification changes a locked decision.

| Capability | Decision | Reason |
|---|---|---|
| Ash 3.39.1 | ADOPT existing | Merged SEC-05 baseline. It satisfies the AshOban 0.10.3 declared Ash range. |
| AshPostgres 2.16.0 | ADOPT existing | Accepted merged maintenance baseline; requires Ash >= 3.37.6 and Ash SQL >= 0.8.9 |
| AshOban 0.10.3 | PREREQUISITE + ADOPT | OBQC-1 2.4.0 profiles this exact capability and source behavior |
| Oban 2.24.2 exact lock and loaded engine | PREREQUISITE + ADOPT as direct dependency | Ticketing will own Oban configuration, migration and job infrastructure |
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
11. Ordinary retry, fenced recovery and durable blocked-head alerts.
12. Oban/AshOban dependency, migration and runtime configuration.
13. RLS, authorization, telemetry, tests and implementation documentation.
14. Bounded periodic outbox reconciliation, one explicitly authorized tenant per pass. The owner selected this scope on 2026-12-03. The reconciler uses outbox-owned evidence and commits recovery with a durable alert intent. See §§16 and 27.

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
- replay (including manual or internal replay), automatic re-enqueue and replacement delivery cycles. A later JIP must govern resumption;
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
| `Ticketing.Outbox` domain and three-resource persistence model | IMPLEMENTATION_LOCKED in approved predecessor JIP-T0-02A v0.2.1 |
| Finite-window dedupe resource using expiry-aware DB upsert | IMPLEMENTATION_LOCKED |
| Cursor with last-enqueued and last-delivered sequence | IMPLEMENTATION_LOCKED |
| Claim-generation fencing | IMPLEMENTATION_LOCKED |
| Static dispatcher/handler behavior | IMPLEMENTATION_LOCKED |
| `integrations` queue for primary durable event delivery | IMPLEMENTATION_LOCKED |
| Bounded periodic outbox reconciliation, recovery-only disposition, first-observation deadlines, outbox-owned expiry and explicit tenant registry | OWNER-SELECTED, 2026-12-03. See Decision 3. |
| Exact internal helper/file layout not named here | IMPLEMENTATION_FREE |
| Exact nonsemantic index/constraint names | IMPLEMENTATION_FREE |
| Production sink/transport | DEFERRED to producer JIP |
| Preserve failure after successful generated final-error recovery with `on_error_fails_job? true` | IMPLEMENTATION_LOCKED, approved 2026-12-04 |
| Configured Basic-wrapper acknowledgements and full structured ERR-1 | CONTRACT_LOCKED by OBQC-1-QUEUE-STORAGE-001 and OBQC1-ENGINE-ACK-001 |
| Loaded AshOban exports, entities, verifier and explicit module names | CONTRACT_LOCKED by OBQC-1-ASH-CAP-002 and OBQC1-ASH-CAP-002 |
| Dedicated registration read and transaction-fenced revocation | CONTRACT_LOCKED by TEN-1-OUTBOX-REGISTRY-001 and TEN-1-GATE-147 |
| Queue scheduling can race pending recovery | OWNER-SELECTED in TICK-90. The existing delivery and acknowledgement fences apply. |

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
- durable original job-execution binding for the claim generation, distinct even when job ID and attempt are reused
- `claimed_at_utc`
- `lease_expires_at_utc`
- `attempt_count`
- `delivered_at_utc`
- `recovery_required_at_utc`
- immutable first-observation pending head deadline and durable retry timing inputs under the approved Decision 4 bounds
- sanitized blocked-head alert intent and publication/escalation custody for the existing event and delivery cycle
- safe `last_error_code`
- safe `last_error_category`
- safe `last_error_at_utc`
- database-generated timestamps

Composite primary identity is org-first:

`(org_id, outbox_event_id)`

Unique ordering constraint:

`(org_id, ordering_key_sha256, ordering_sequence)`

Payload, envelope, dedupe, ordering identity and the single initial delivery cycle are immutable after enqueue. Governed actions may update only their delivery-state, timing or alert-custody fields. A send-status write cannot change delivery state.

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
7. Call `AshOban.run_trigger/3` directly with the explicit `tenant:` option to insert the tenant-bound delivery job. [OBQC-1-ASH-TEN-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L964)

The job MUST therefore be durable before the transaction commits, while actual delivery MUST occur only after commit.

TICK-75 proves direct explicit-tenant enqueue with the isolated generated trigger. TICK-76 repeats through the actual trigger, including forced lock contention. Both require the §14 insertion binding on the freshly inserted row. An unbound row, an ambiguous insert, or a conflict-only return aborts the outer Ash transaction. A conflict result with an existing ID cannot prove a new insertion.

The direct call may run in an Ash `after_action` before the outer transaction closes. Verify that exact entry point and explicit tenant in TICK-75's isolated generated-trigger fixture and TICK-76's actual enqueue integration. Also inspect persisted rows and rollback through `Ticketing.Repo`. Matching row shape alone cannot prove the invocation.

A forced rollback after the enqueue step MUST leave:

- no dedupe reservation;
- no cursor increment;
- no `OutboxEvent`;
- no Oban job.

A successful commit MUST persist all four. The initial job must match both `org_id` and `outbox_event_id`. If the selected framework enqueue path cannot establish that the matching job persisted, roll back the enclosing transaction. An Oban success result with `conflict?: true` does not establish persistence by itself. Apply the forced-contention proof in §22.

Later producer JIPs must include the producer resource and the outbox resources in the same outer `Ash.transact` boundary.

If Ash/AshPostgres/AshOban cannot prove this exact atomicity, implementation MUST STOP and report a technical blocker. That is not permission for an unapproved direct Repo or raw-SQL workaround.

## 11. OutboxEvent lifecycle

Persisted states:

`pending`
`claimed`
`delivered`
`recovery_required`

`delivered` is terminal.

`recovery_required` is terminal for T0-02A. It leaves the head and successors blocked. Only alert custody remains mutable.

| From | To | Initiator | Required guards | Side effects |
|---|---|---|---|---|
| absent | pending | internal enqueue | valid tenant, descriptor, context, dedupe reservation and sequence | persist event and initial AshOban job |
| pending | claimed | tenant-bound AshOban delivery | current initial job, tenant and stream head, pending CAS and no active claim | increment generation and claim count, durably bind the original job execution to that generation and record the lease in the claim transaction |
| claimed | delivered | owning delivery worker | current job and original execution/generation, unexpired lease at DB write time, explicit handler success and contiguous cursor CAS | commit the transactional handler effect, delivered state and cursor advance together |
| claimed | pending | owning delivery worker | same owner fence, unexpired lease, classified retryable failure and an attempt still available under the configured policy | clear claim, record safe retry evidence and timing, retain ordinary retry on the existing job |
| claimed | recovery_required | owning delivery worker | classified permanent failure or retryable failure with no attempt remaining, same owner fence and unexpired lease at DB write time | commit blocked state and alert intent before returning failure |
| pending | recovery_required | periodic reconciler | current pending head, matching revision, no active claim and effective pending cutoff elapsed under DB time. A future retry or snooze can still exist under the TICK-90 decision | commit blocked state and alert intent |
| claimed | recovery_required | periodic reconciler | same observed claim generation/revision and stream head, expired original lease under DB time and no newer claim | commit blocked state and alert intent, fence late execution |
| delivered or recovery_required | any other delivery state | none | forbidden | no delivery mutation |

Claim generation is a monotonically increasing integer fence. A preliminary lease check grants no handler admission. TICK-77 implements one tenant-scoped AshPostgres transaction for final handler admission, the governed test-handler effect and the delivery/cursor CAS. Acquire the exclusive row lock on the same OutboxEvent used by reconciler disposition. Use the locked reread to verify that the event is claimed, is still the stream head, and has the matching tenant, job, original execution, generation and unexpired DB-time lease. A locked reread that finds a recovered or stale head denies handler admission. A BEAM process paused after a successful locked check may resume and enter handler code after the database has rolled back. The invariant is zero committed effects, outbox writes or cursor writes from that stale continuation. The lock orders admission against disposition. Keep it through the effect and fenced completion CAS. If the lease has expired at the fenced write, a CAS fails, the transaction times out or the handler fails, roll back every effect in that transaction. Any authorized retry release or final recovery follows its own existing lease and generation guards.

Use [LOCKS-1 `row_lock_for_update`](../../authority/contracts/LOCKS-1/extracted/LOCKS-1_Contract_v3.0.0.json#L463) through `Ash.Query.lock/2` or the equivalent Ash built-in in the same transaction, with the owner-interpreted two-second application-work budget, no lock upgrade and the common lock order below. Qualify rollback on timeout or lost DB transaction, including when the BEAM process pauses. A resumed task cannot reacquire or switch transactions to finish an old effect. The rule stays within the authorized tenant boundary in [TEN-1-CTX-001/004 and TEN-1-DB-001/002](../../authority/contracts/TEN-1/extracted/TEN-1_Contract_v2.1.0.json#L319) and the tenant checks in [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L979). It does not add engine-side governed access. TICK-77 enforces the handler contract through the static test handler mapping and tests that all allowed effects use same-tenant Ash actions on that original transaction. Handler code may perform only transactional database effects in that scope. External I/O, messages, asynchronous tasks, independent transactions and post-commit effects are prohibited. Keep the rollback-surviving entry probe in the fixture only. If TICK-77/78 cannot prove the bounded same-transaction effect and fence through installed Ash/AshPostgres, stop and surface the gap. A later producer JIP owns any external sink decision.

**Common lock order, IMPLEMENTATION_LOCKED and approved 2026-12-04.** [LOCKS-1 `canonical_order`](../../authority/contracts/LOCKS-1/extracted/LOCKS-1_Contract_v3.0.0.json#L387) does not name the Outbox dedupe key, stream cursor, OutboxEvent or reconciler registration. This packet derives the order for these resources: **dedupe key → cursor → OutboxEvent → registration → framework queue insert**, skipping resources the transaction does not need. Cursor precedes event when both are locked, because enqueue allocates the sequence before inserting the event. The event always precedes registration. Keep the installed canonical order for named domain locks in outer actions, then enter the outbox order. Use stable org-first key order within each resource if a future approved operation needs more than one row. T0-02A performs one head per transaction and defines no new cross-domain lock combinations. A precheck or scan uses non-locking reads and cannot grant admission. The lock inventory includes implicit write locks:

| Path | Locking and non-locking operations |
|---|---|
| Enqueue | Dedupe upsert locks its reservation first. Cursor upsert/CAS locks the cursor second and allocates the sequence. Insert the new event next and the framework job last in the same transaction. A conflicting insert rolls back the existing transaction. Neither the wrapper nor enqueue seeks an existing event lock after a queue lock. |
| Claim, retry release and final-error recovery | Tenant and cursor prechecks read without locks. Lock the event or take its lock in the conditional write. Validate the guarded head, lease, execution and generation at the write. Recovery intent is stored on that event. The generated final-error lookup is an authorized non-locking read. No registration or cursor write lock. |
| Worker delivery with cursor CAS | Lock the stream cursor first, then the event through governed Ash. Re-read cursor, identity, lease and generation under those locks. Keep the transactional test effect and final CAS within the same transaction. The cursor CAS takes no new lock order because the cursor row is already locked. No registration lock. |
| Deadline initialization and reconciler disposition | Candidate scan and cursor read are non-locking. Lock the event first and registry row second. Recheck head, cutoff or lease, authorization and registry revision under the locks before the guarded event write. No cursor write. |
| Alert or escalation admission, reply, retirement and exhaustion | Candidate and stage prechecks read without locks. Lock the event containing custody first and the registration second. Check current revision, authorization and token, then update custody on the already-locked event. Keep transport outside the transaction. A separate custody table would need its own reviewed position before approval. |
| Registry selection, provisioning and revocation | The dedicated registry selection reads under its authorized transaction and takes no row lock for delivery. Owner provisioning or revocation takes a registration write lock only. It must never request an event or cursor lock afterward. |
| Detached acknowledgement evidence | Use the bounded read-only lock check in §16. Where delivery can have a cursor lock, acquire its row first, then the event. Release both and end the evidence transaction before any framework acknowledgement write. No registration lock or governed mutation. |

On normal worker return, commit or abort before returning from `perform/1`. Queue acknowledgements take no queue locks while the original execution's outbox transaction or the evidence transaction still holds locks. Follow [LOCKS-1 `deadlock_policy`](../../authority/contracts/LOCKS-1/extracted/LOCKS-1_Contract_v3.0.0.json#L401). Map SQLSTATE `40P01` and `40001` to `ERR_CONFLICT / LOCKS_DEADLOCK_OR_SERIALIZATION` and retry the whole transaction only when safe. Re-check actor, tenant, revision and execution fences on retry.

**Owner decision, 2026-12-04.** Interpret the LOCKS-1 `row_lock_for_update` `max_hold_time_ms: 2000` as a design budget on application-controlled work under the lock. Each UPDATE also takes an implicit row lock through commit. A WAL or durable-commit stall is an infrastructure condition outside application control. Track complete lock holds and keep the application work bounded. No LOCKS-1 change follows from this decision.

**Database backstop and observed holds.** The inspected AshPostgres/Ecto `:timeout` path uses the client timeout. Under the narrow Decision 4 Ash-native boundary exception approved 2026-12-04, use one static `SET LOCAL transaction_timeout = '1500ms'` inside governed delivery and disposition only, before acquiring the locks. Require the effective idle-session/pool default `transaction_timeout = 0` on every backend used by this wrapper, including after checkout reuse and reconnect. Qualify that precondition before starting the fresh outer transaction. [REL_18_7 `StartTransaction`](https://github.com/postgres/postgres/blob/REL_18_7/src/backend/access/transam/xact.c#L2227-L2232) arms the timer on transaction start when the value is positive. With the zero default there is no active timer. Set the positive local value before locking on that same backend. [REL_18_7 `assign_transaction_timeout`](https://github.com/postgres/postgres/blob/REL_18_7/src/backend/tcop/postgres.c#L3600-L3615) arms an inactive timer inside a transaction for the new positive duration. Changing the value with an already active timer does not move its deadline. Fail qualification on a backend that cannot establish the zero-default precondition. Measure effective expiry about 1,500 ms from the local setting, backend termination and rollback while the application is paused. A successful readback does not qualify the timer. Verify normal transaction exit restores the zero default. PostgreSQL disables the timer before recording durable commit and during abort cleanup. It provides no guarantee of commit or release by a wall-clock deadline. Verify it is set and prove rollback under application pause, keeping layout, CRUD and business effects behind Ash. Use transaction/lock evidence to emit observed hold duration from acquisition to confirmed commit or abort completion, with telemetry and an alert for values over 2,000 ms. Track application work separately from acquisition to the request to commit or abort. Budget one head, a bounded sequence of Ash operations and no external work. Do not start further application work once the budget expires. An independent observer must retain the measurement across worker death. A missing completion signal stays unconfirmed rather than recording a fabricated duration. Reconciler timeout follows the bounded pass policy. TICK-78 measures stalled commit and proves safety throughout the stall. [PostgreSQL 18 timeout](https://www.postgresql.org/docs/18/runtime-config-client.html#GUC-TRANSACTION-TIMEOUT), [PostgreSQL 18 commit and abort implementation](https://github.com/postgres/postgres/blob/REL_18_STABLE/src/backend/access/transam/xact.c#L2199-L2222).

**Timeout outcomes.** Only confirmed abort proves rollback of all provisional effects. A confirmed database timeout and abort become ordinary sanitized retryable failure. A monitored timeout during a committed recovery or an uncertain commit follows the detached outcome rules below. A timeout alone supplies no permanent or non-retryable classification. Below max attempts, use the normal retry path and any release only under the live owning fence after rollback. At exhaustion, exercise generated AshOban `on_error` through its own governed read/update and current lease/generation checks. A still-live owner can commit the existing fenced final recovery, and exhaustion can discard with the retryable ERR-1 classification. An expired or lost lease authorizes no recovery write. Preserve the generated stale/no-longer-applies outcome and periodic recovery. Test the same attempts-remaining, exhaustion and lease-loss cases when Oban's monitor fires outside AshOban. The detached producer normalizes failure to retry or exhaustion and does not execute the generated `on_error` action. Verify confirmed transaction end before acknowledgement, installed classification and confirmation rules, zero partial effects and no stale governed writes on both paths. Preserve committed same-execution recovery and leave unknown evidence unconfirmed. [AshOban generic rescue](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1097-L1125), [attempt branch](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L878-L916), [final action and stale handling](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L952-L988), [Oban timer](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L128-L139), [exhaustion normalization](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L184-L190), [retry and discard callbacks](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L235-L257), [detached acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117).

A stale generation MUST fail closed and MUST NOT mutate the row.

Claim lease default:

`120 seconds`

Approved whole-worker allowance before acknowledgement (2026-12-04):

`60 seconds` under the loaded-worker qualification and phase budget in Decision 4.

Keep the qualified whole-worker allowance strictly shorter than the 120-second claim lease. The two-second application-work budget applies to the handler transaction. Material timing changes require review.

An unexpired claimed row cannot be stolen.

## 12. Ordering algorithm

For a stream cursor with `last_delivered_sequence = N`, only event sequence `N + 1` may become claimed.

An event with sequence greater than `N + 1` is blocked by an earlier event.

Blocked jobs MUST use AshOban/Oban snooze semantics rather than consuming retry attempts. The initial implementation uses a fixed 30-second snooze for head-of-line blocking.

A head event in `recovery_required` leaves the cursor unchanged. All successors remain blocked for this increment.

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

Reconciliation and alert publication are private system actions under the registry authorization in §16.

Wrong-tenant access follows canonical TEN/ERR existence-hiding behavior.

### Shared Oban queue storage

Under `TEN-1-QUEUE-001`, `public.oban_jobs` is internal Oban queue infrastructure outside tenant RLS. Exclude it from the TEN-1 global-resource allowlist and from tenant-scoped Ash resources. The exception to TEN-1-DB-001, TEN-1-DB-002 and TEN-1-DB-004 is specific to approved Oban or AshOban framework operations on this table. TEN-1 permits framework-managed enqueue, fetch, claim, acknowledgement, retry, pruning, staging and enabled plugin operations. Ticketing applies the narrower outbox configuration and access boundary below. Those operations remain internal and subject to applicable TEN-1 capability and audit rules.

Use the existing constrained `Ticketing.Repo` runtime role for framework-managed DML. Verify that it owns no database objects, lacks DDL privileges and is neither superuser nor `BYPASSRLS`. The configured Basic wrapper may read internal queue metadata and claim across organizations by queue and state before worker tenant context exists. The queue exception grants no access to governed resources. Application code, including unrelated internal code using the same role, may never query or mutate the queue table directly. Tenant-facing paths cannot expose job rows, job IDs or queue activity.

Before any governed Ash access, reject missing, invalid or mismatched tenant identity. For valid identity, establish single-organization context and transaction-local `app.current_org_id` on the governed transaction. Prove the three resources retain FORCE RLS under the constrained role.

**Shared-table topology and maintenance.** TICK-72 must account for every Oban instance and maintenance path reaching the same physical database, prefix and `oban_jobs` table, including instances serving other queues and scheduled or externally operated maintenance in the effective configuration. Check top-level services, the plugin list, legacy aliases after normalization, and custom engine or maintenance calls. Stock Lifeline and Pruner query the shared table without a worker or queue exclusion. Disable Lifeline, Pruner and equivalent rescue or removal across every path to that table in the current scope. An unchecked instance or maintenance path leaves the boundary unverified. If other shared-table jobs require pruning, a selective mechanism needs Decision 3 custody and Decision 4 scope approval. The owner-selected reconciler observes only governed outbox state. It does not enable Lifeline, Pruner, a queue rescue plugin or broad cleanup. [Lifeline query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/lifeline.ex#L168-L184), [Pruner options](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/pruner.ex#L98-L107), [Basic prune query](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L169-L190)

**Administrative access.** No reachable application or operator-facing runtime action, dashboard or broad maintenance selector may cancel outbox jobs in any cancellable state, delete them, reopen them via `retry_job` or `retry_all_jobs`, or mutate them via `update_job`. Executing cancellation is included because administrative cancellation changes the row before signalling the process. Uniqueness replacement must reject changes to identity, routing, execution/correlation or budget fields, including args, metadata carrying evidence, worker, queue, priority, schedule and max attempts. Audit bounded call sites and test actual reachable paths in TICK-72. This boundary does not restrict normal framework acknowledgement, producer `:shutdown`, staging and approved retry progression. Applied and zero-row stale acknowledgements confer no event authority. A missing row alone never establishes terminality. Any exception to the administrative boundary requires separate scope approval. [Administrative cancellation](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban.ex#L1558-L1570), [Basic retry/update](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L362-L409), [replace options](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L195-L197)

## 14. AshOban/Oban delivery profile

Delivery MUST use an AshOban-generated trigger attached to `OutboxEvent`.

Locked trigger posture:

- `scheduler_cron false`;
- direct tenant-bound trigger insertion;
- `trigger_once? false` in the reviewed generated profile;
- `on_error_fails_job? true` so a successful final-error recovery preserves the exhausted job's failed outcome;
- `actor_persister :none`;
- job context available to the orchestration action;
- explicit `worker_module_name` on each trigger and scheduled action and explicit `scheduler_module_name` on every trigger, including `scheduler_cron false` (OBQC-1-ASH-CAP-002).

Stable generated names:

`Ticketing.Outbox.Jobs.DeliverEventWorker`

`Ticketing.Outbox.Jobs.DeliverEventScheduler`

Set the named scheduler in the trigger declaration even with scheduling disabled. TICK-76's Ticketing CI fixture must reject omission with `scheduler_cron false`, which AshOban's verifier skips. Keep the installed scheduler and fan-out restrictions.

### Generated worker entry owned by TICK-76

Use the generated trigger's private generic delivery entry action on `OutboxEvent`. Its minimum behavior is to validate the trusted AshOban context and the actual job's tenant, versioned payload and referenced identity before any governed resource read or write. Require a well-formed framework tenant equal to the payload `org_id`, and reject malformed or inconsistent references. For valid input, enter the governed Ash transaction, establish one organization with transaction-local `app.current_org_id` under the constrained role, and prove a same-tenant primary read with FORCE RLS in effect. Execute the actual generated worker for this proof. Use isolated fixtures. TICK-77 owns claim and dispatch, TICK-78 owns the live owning-worker final transition, and the reconciler child owns expiry. Passing this probe does not establish delivery or authorize a no-op production handler. AshOban 0.10.3 invokes the generic action without the ordinary worker pre-read. Validate the job supplied in the action input context (`input.context` or its action implementation's `context.source_context`). TICK-76 also defines the private `worker_read_action :read_for_delivery_recovery` with a shared tenant-identity preparation. Prove the actual generic entry and guarded read on PostgreSQL 18.7, including the valid transaction-local handoff and the absence of governed reads for missing, invalid or mismatched identity. [Generated generic worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1056-L1125), [job context](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L829-L860)

### Final-error entry owned by TICK-78

Configure `worker_read_action :read_for_delivery_recovery` on the generated trigger. Its preparation validates the trusted AshOban job context, the framework tenant and the reference-only payload before any governed resource access. It must be side-effect free and reject missing, invalid or mismatched identity without opening a governed read. The generated handler supplies the job through `AshOban.build_query_context/2` and runs `Ash.Query.for_read/4` before `Ash.read_one/1`. The read action uses `transaction? true` so the validated tenant reaches the existing transaction-local RLS setup. The reviewed compiled probe confirmed the preparation rejects a mismatch before the read. TICK-78 must prove the actual final-error read and fenced owning-worker update on PostgreSQL 18.7 under FORCE RLS, including context cleanup. Require the original execution and a live matching claim. An absent, expired or stale claim cannot authorize any recovery write. Each transaction must establish the validated tenant before access. The trigger action's atomic setting selects the generator branch. Making only the recovery action atomic does not remove the pre-read. [Read-action selection and atomic dispatch](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L474-L523), [generated read and recovery update](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L889-L966)

Keep `on_error_fails_job? true` as a locked trigger setting. AshOban 0.10.3 defaults it to `false`, which returns `:ok` after a successful non-atomic recovery update. Oban then completes the job and writes no discard record. With `true`, the worker re-raises after the update and Oban can record exhaustion as discard. TICK-78 must prove a single execution of the actual generated worker commits the fenced recovery and persists a sanitized discard record for that same job and attempt under the ERR-1 representation retained by Decision 1. These are distinct commits. A recovery update followed by a completed job or a discard with unsafe or missing diagnostic fields fails the gate. [Trigger option](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L393-L403), [generated return and re-raise](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L868-L876), [update completion path](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L952-L966), [Oban acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L228-L257)

**Distinct failure branches.** The successful, fenced `on_error` update with `on_error_fails_job? true` remains the one-execution recovery-and-discard proof. A nil final-error read and stale or no-longer-applicable recovery result each take the generated `{:cancel, :trigger_no_longer_applies}` path. Prove each separately from explicit generated cancel-with-error and from valid successful recovery. Use the validated tenant's read scope with no bypass. Establish queue cancellation and event state independently, reject stale mutations and leave unresolved delivery to the reconciler's outbox deadline. [Generated read/cancel branches](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L918-L1019)

**Correlation before the action.** Preserve the canonical ERR-1 `request_id` on malformed arguments, missing worker, timeout setup failure and shutdown. Decision 4 approved the binding in existing `oban_jobs.meta` on 2026-12-04. Signing-key custody remains gated. The governed enqueue action supplies the authenticated request ID already validated and persisted on the new OutboxEvent. Pass it with the authorized event and tenant reference through a private, transaction-scoped insertion context around the direct `AshOban.run_trigger/3` call. Restore the prior scoped context on return or failure and prevent reuse by other inserts. The selected wrapper's `Oban.Engine.insert_job/3` callback owns the binding write. It reads only that trusted context, reserves or strips the caller-writable binding key, validates the explicit tenant and event reference, and invokes Basic insertion in the same outer transaction. `run_trigger/3` forwards job options and Basic assigns the job ID on insert. Once a fresh persisted job ID is verified, the callback signs the original request ID with the assigned job ID and queue/prefix scope. It patches only the framework-owned metadata key, verifies the bound row and returns success inside the same transaction. Signing and verification material stay outside the job under the Decision 4 custody proposal. TICK-72 isolates and qualifies the second write after Basic returns the ID, including positive proof of fresh insertion and a bound row. TICK-75 and TICK-76 both prove four-way rollback and that any pre-existing row, including its metadata, stays untouched. A missing signing context, failed binding write, conflict-only result with or without ID, or unverifiable new row raises or returns a failure that the governed enqueue explicitly rolls back. Never sign an older conflict row. TICK-75 proves four-way rollback on each failure after the direct explicit-tenant trigger call. TICK-76 repeats with the actual trigger and protected-key injection. A duplicate or replacement call cannot overwrite a binding.

On the pre-action and producer paths, verify the stored binding against immutable framework row identity and queue/prefix scope. Verify the propagated ID against the original request. Exercise missing, forged and copied bindings with invalid tenant or malformed outer args and a worker lookup or setup failure. The normal executor and detached producer each obtain the verifier through the wrapper's trusted instance configuration. Unavailable material leaves the acknowledgement unconfirmed and never grants a fallback write. Reject unverified correlation without a guessed ID or any governed lookup on invalid input. Keep persistence unconfirmed and block qualification if the full ERR-1 record cannot be produced. This binding adds no payload fields or table. The callback write, persisted binding and scoped context are approved under Decision 4 and still require qualification against installed OBQC1-ENGINE-ACK-001. [AshOban trigger insertion](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L983-L1031), [Basic insert and conflict return](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L73-L87), [producer acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L124)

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

TICK-76 owns the explicit AshOban `backoff` callback and proves the loaded generated worker uses the canonical sequence and bounded jitter, including the 3,600-second base on the sixth failure. AshOban 0.10.3 `:exponential` emits no override and inherits Oban 2.24.2's 79-second sixth-attempt base before jitter. TICK-72 qualifies the callback shape and the wrapper's fallback when the executor cannot resolve the worker. The wrapper can schedule a retry only against the same certified recovery policy. It must reject a timing input that cannot be profiled or apply the qualified recovery policy to the authenticated outbox job and attempt, without consulting governed records on invalid input. TICK-78 proves the resulting schedule. Treat explicit callback configuration as subject to loaded profile qualification. If the existing profile cannot support it, stop and return to the owner. [AshOban backoff generation](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L384-L405), [Oban default](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/worker.ex#L509-L521), [executor fallback](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L235-L245)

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

TICK-76 must prove the result guard rejects success before fenced delivery or approved recovery. TICK-76 must also inject actual Oban completion with unresolved delivery against isolated fixtures for never claimed, live lease, expired lease and released to pending. Include a later execution failing while an earlier lease is live. TICK-78 repeats those cases with the implemented lifecycle. The reconciler child owns expiry recovery from outbox evidence alone after the fault (§16).

An unregistered handler is a permanent configuration failure and MUST transition the event to `recovery_required`; it MUST NOT silently acknowledge the event.

EVT-2 specifies at-least-once delivery for the future `ticketing.occurrence.created.v1` producer with `org_id,occurrence_id,version` idempotency. EVT-1 requires atomic emission and registry/envelope validity. OBQC-1 requires a tenant-bound reference job, atomic enqueue and classified retry/discard. Neither EVT-1's producer dedupe nor queue fencing establishes exactly-once handler effects. Preserve at-least-once delivery and an idempotent consumer boundary using stable event identity and any event-specific idempotency key. T0-02A tests only an idempotent test handler. Later JIPs must prove idempotency or durable effect deduplication before enabling a real handler, including any stronger producer-specific obligation. [EVT-2 occurrence emission](../../authority/contracts/EVT-2/extracted/EVT-2_Contract_v3.1.0.json#L1886), [EVT-1 atomic emission](../../authority/contracts/EVT-1/extracted/EVT-1_Contract_v3.0.0.json#L254), [OBQC-1 queue storage](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L981), [OBQC-1 scoped idempotency](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L900)

A failed test-handler transaction commits no effect. Keep effect idempotency independently verified through an eligible retry fixture with a seeded matching effect and the same stable event identity. For T0-02A, admission and all handler effects stay inside §11's locked transaction. This claimed-head fence is separate from the TICK-90 pending-head race. Neither schedule acknowledgement adds a transaction dependency with disposition.

Within the at-least-once delivery contract, a blocked head with a durable operator alert is the fail-closed outcome for unresolved delivery. It records no delivery acknowledgement and leaves the cursor unchanged.

02A MUST NOT ship a production event mapping.

A later producer JIP cannot activate an event type until it defines and verifies a real production handler/sink. A no-op handler is not an acceptable production sink.

## 16. Retry and recovery behavior

A retryable handler result has two mutually exclusive paths. If the configured job policy permits a further attempt, the live owner releases `claimed → pending`, records retry timing and returns failure for ordinary backoff on the existing job. On the final permitted attempt it retains the live lease and original generation. Commit `recovery_required` and the blocked-head intent through the owning-worker path before discard, with no intervening release. Preserve event identity, sequence and cursor in either case.

### Early non-retryable failure

A permanent handler failure with a valid claim must commit `claimed → recovery_required` and its alert intent under the matching fence. The required queue outcome for early ERR-1 non-retryable failure is `discarded` with the sanitized ERR-1 record under Decision 1 and zero further delivery retries. The locked generic generator returns `:ok` for a successful action and recognizes snooze and cancel on failure. It does not expose an early discard return. Raising below the attempt limit schedules a retry, and `on_error_fails_job? true` preserves failure only after its final-error handler runs. Completion after a permanent failure cannot substitute for the required discard evidence. The owner selected the Decision 1 wrapper for this path and retained the generated-worker profile. TICK-78 proves the required result in the real generated path below the limit. A `cancelled` outcome fails this early-discard gate. The ordinary producer shutdown fixture still exercises cancellation independently of committed non-retryable evidence. Do not reset the attempt budget or let the seven-attempt limit force retries of non-retryable failures. [Generated worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L1056-L1125), [recognized instructions](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L1448-L1469), [OBQC-1 queue storage](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L981)

### Owning-worker final write and queue outcomes

A classified final handler failure under a live lease commits `recovery_required` and the blocked-head alert intent through the original execution/generation CAS before the worker returns terminal failure. `on_error_fails_job? true` preserves the failed outcome. Verify same-execution sanitized discard in the separate queue acknowledgement. An already recovered event cannot be changed again by the final-error action. TICK-78 must exercise a retryable result on the final permitted attempt with a live lease. Prove no release clears that lease, recovery and intent commit together, and the same execution persists the sanitized discard.

The final-error action checks the durable original execution binding recorded at claim time against the current generation. Basic can reuse job ID and attempt after snooze and sets `attempted_at` from the fetching node clock. The approved tuple qualifies only if the wrapper distinguishes executions in the equal-timestamp fixture in Decision 4. An ambiguous binding fails closed. The schema must preserve this distinction across refetch and restart. Decision 4 approved the tuple representation and exact paths on 2026-12-04. A stale acknowledgement that affects zero queue rows cannot change the queue or authorize a governed write even if its callback returns success. There is no non-owning terminal-outcome consumer. For an event still unresolved after cancel, exhaustion or actual job completion, only the periodic deadline path may dispose of it. Keep the original lease if a later attempt ends without acquiring a later claim. Queue evidence remains a fixture observation. [Basic discard](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L237-L253), [Basic acknowledgement fence](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L580-L585)

TICK-78 exercises actual retry/exhaustion, explicit discard, generated cancel, nil/stale final lookup and producer `:shutdown` below and at the attempt limit. A monitored timeout or exit can retry or exhaust. Test each outcome with the applicable configured policy. TICK-78 also kills or interrupts the worker below the limit after classified recovery commits and before return. For the selected wrapper, separately prove hard exit, `:shutdown` and monitored `%TimeoutError{}` persist the sanitized ERR-1 discard with zero further retries or dispatch. Withhold acknowledgement in a separate case and preserve committed recovery. [Producer branches](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117), [acknowledgement dispatch](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L228-L257)

**Uncertain acknowledgement.** TICK-72 qualifies the wrapper on the normal executor and detached producer, including any handoff to `:DOWN`. In Oban 2.24.2 the executor cancels the worker timer before entering `Backoff.with_retry/1`, and the detached producer enters its own loop. Raised retryable database errors and timeout exits can keep either loop alive indefinitely. An error tuple ends the retry loop, but `ack_event/1` ignores callback returns and emits telemetry from the original executor state. TICK-72 must demonstrate a finite bound shared across the full acknowledgement sequence, including time spent in the database and any handoff. The qualification must show how the wrapper contains retryable raises and exits and produces a sanitized outcome signal that distinguishes a verified applied write, a stale zero-row write and an unconfirmed write. Executor telemetry is evidence of the original executor outcome only. Any bounded retry uses the same original execution and idempotent transition fence. TICK-78 injects unavailable classification, failure before commit, lost reply after commit and sustained persistence failure on both real paths. Prove the sequence stops at its bound with zero delivery retries, no fallback cancel or completion and no duplicate error. Preserve committed recovery and intent regardless of queue state. Test complete acknowledgement suppression separately. [Executor](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L69-L93), [acknowledgement and telemetry](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L228-L287), [Producer](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117), [Backoff](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/backoff.ex#L102-L129)

Apply OBQC1-ENGINE-ACK-001 to the actual configured engine. Start one finite end-to-end acknowledgement budget before the first classification or acknowledgement work and carry it into any detached handoff without renewal. Use the bound approved on 2026-12-04. A failed qualification blocks activation and follows the existing stop and review process. A change to the approved bound requires owner reapproval before deployment. Unknown or indeterminate classification grants no acknowledgement state change, fallback retry, cancel or completion. Only trusted evidence that establishes absence of a matching committed non-retryable disposition permits ordinary policy. Inject failure before the discard commit on each path. No error or state may persist partially. Restore within the same bound and verify one atomic discard plus one ERR-1 record. After a commit with a lost reply on each path, confirm only by verifying the same tenant, event and original execution with the persisted discard and its matching ERR-1 record. A callback result or zero-row write alone proves neither. Preserve the outcome and append nothing on re-entry. When classification or persistence remains unverifiable at the shared deadline, leave the acknowledgement unconfirmed with zero additional delivery attempts.

**A. Detached transaction-end evidence.** Oban 2.24.2 starts the detached task on worker `:DOWN`. DBConnection handles checkout cleanup separately. A dead PID, timeout, disconnect notice or lost commit reply proves neither commit nor abort. Within the same finite acknowledgement budget, call the existing authorized primary Ash evidence action with validated tenant, event and original execution identity. Use a bounded locking reread in a fresh Read Committed tenant transaction. Select by immutable org/row keys, taking the cursor first if the original transaction could hold it, then the event. Wait for any prior transaction and inspect the resulting locked rows before testing state, generation, lease, cursor and execution evidence. Do not filter by mutable expected state before the locking read. Require proof on the loaded path that the original transaction cannot mutate the governed rows afterward. A plain MVCC read, a skipped row including `SKIP LOCKED`, or a lock timeout establishes no outcome. Release the evidence locks before any queue acknowledgement. The action grants no wider engine access.

- **Aborted.** Require the completed locking read plus a trusted rollback result or unchanged same-execution evidence that the qualified atomic effect/state/cursor invariants prove can only result from abort. Missing classification alone cannot prove it.
- **Committed.** Require the completed locking read plus durable evidence of the specific committed result. Match the originating execution when crediting its release, delivery or classified recovery. A periodic disposition can be independently verified as committed. It proves no owning-worker classification or outcome on its own.
- **No governed transaction started or can still commit.** Use the same completed locking reread to verify that this execution owns no live lease and has no committed governed outcome. Require trusted execution-bound proof that it stopped before governed transaction entry or a qualified equivalent fence that excludes any outstanding governed writer or later commit by that execution. The loaded pre-`perform/1` path must prove it cannot start or hand off a governed writer before that boundary. A dead task or a head without a claim is insufficient on its own. B verifies the absence of matching non-retryable disposition separately.
- **Unknown.** An invalid context, failed lock acquisition, altered or ambiguous identity, or insufficient durable evidence leaves the transaction outcome unknown. Never infer non-entry or rollback from absence of a row or classification.

**B. Queue policy after A.** Use the verified transaction outcome with the actual producer branch. [Oban 2.24.2 producer `:DOWN`](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117) maps `:shutdown` to cancellation (L96–100) and monitored timeout or other failure to failure (L91–107). The detached task normalizes at L109–116. [Executor normalization](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L184-L190) selects exhaustion at max attempts, and [executor acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L229-L257) routes retry, cancellation or discard. A positively verified absence of matching committed non-retryable disposition means an authorized, completed A check establishes that absence for the original tenant/event/execution. A missing result or an ambiguous check cannot establish it.

| Case | Evidence required | Queue outcome |
|---|---|---|
| Ordinary producer `:shutdown` | A verifies transaction end or that no governed transaction started or can still commit. Independently verify absence of matching committed non-retryable disposition. Both below and at the attempt limit, including before `perform/1`, the producer branch is cancellation. | Normal error-bearing cancellation with the sanitized ERR-1 record. Fence the original execution and keep the mandatory lost-cancellation-reply proof. |
| Committed retry release before owner death | Verify that execution's release to pending and durable retry timing, with no matching committed non-retryable disposition. If a newer periodic disposition exists, require enough durable evidence to verify the original release separately. | Keep the ordinary branch: retry for producer failure with attempts remaining, exhaustion discard if the policy is exhausted, or ordinary cancellation for `:shutdown`. Queue outcome does not rewrite the governed release. |
| Committed delivery | Verify the original execution's delivered state and its contiguous cursor CAS, with verified absence of matching non-retryable disposition. | Preserve delivery and the cursor. Use the producer's ordinary retry, exhaustion or cancellation branch as applicable. A later fetch, if allowed, is a normal no-op. Do not manufacture a successful completion acknowledgement on `:DOWN`. |
| Committed recovery by the worker | Verify recovery, intent, original execution and classification. | Matching committed non-retryable evidence takes the required sanitized discard path, including on `:shutdown`. Verified retryable exhaustion uses the ordinary producer branch. If the previous acknowledgement may have applied, confirm its persisted result for this execution before accepting it and append no duplicate error. |
| Committed periodic disposition | Verify reconciler attribution and the original transaction outcome independently. Verify absence of matching committed non-retryable disposition for an ordinary acknowledgement. | Keep the ordinary producer branch. Periodic disposition alone provides no non-retryable classification. It neither converts a lawful retry or snooze nor changes later no-op behavior under TICK-90. |
| Confirmed abort | Verify A's abort proof and positively rule out a matching committed non-retryable disposition. | Failure follows ordinary retry or exhaustion. `:shutdown` follows ordinary sanitized cancellation, including at max attempts. Abort is evidence about the transaction and supplies no replacement queue branch. |
| No governed transaction started or can still commit | A verifies the same execution's no-writer outcome. Independently verify absence of matching committed non-retryable disposition and require the original queue execution fence. | Use the ordinary producer branch. For pre-`perform/1` `:shutdown`, persist sanitized cancellation below and at max attempts. |
| Unknown | Transaction end or non-entry, identity, matching classification or the outcome needed to authorize the write cannot be verified within the shared bound. | Leave acknowledgement unconfirmed under OBQC1-ENGINE-ACK-001. No fallback retry, cancel, completion, discard or error append. |

Every applied write must pass the existing queue execution fence and sanitized record checks. The evidence transaction ends before queue locks. No periodic disposition, callback return or zero-row write alone proves a prior acknowledgement applied.

This mechanism uses authorized Ash locks under LOCKS-1 and the installed committed-evidence boundary in [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L979) and [OBQC1-ENGINE-ACK-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L381), subject to [TEN-1-QUEUE-001](../../authority/contracts/TEN-1/extracted/TEN-1_Contract_v2.1.0.json#L496) and tenant/RLS rules. TICK-72 qualifies the bounded callback contract on the loaded acknowledgement path. TICK-78 proves it on the configured worker, including delayed cleanup after owner death with locks still held, a successful recovery commit with a lost commit reply, and evidence unavailable through the budget. Exercise each case in A and B, including the committed delivery and release after worker death, and ordinary shutdown after a confirmed abort. Preserve the separate TICK-90 reverse-order fixtures; normal executor snooze is not a detached producer branch. If an authorized read cannot establish the transaction-end barrier on the loaded paths, stop and report an AUTHORITY_GAP against those clauses. Do not extend engine authority or assume rollback. [DBConnection 2.10.3 checkout-owner exit](https://github.com/elixir-ecto/db_connection/blob/v2.10.3/lib/db_connection/connection_pool.ex#L152-L157), [Oban producer worker death and detached acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/producer.ex#L79-L117).

**Ordinary shutdown with a lost cancellation reply.** TICK-72 qualifies this isolated case and TICK-78 repeats it with the generated worker. Establish transaction end or the no-governed-transaction outcome under A. Verify absence of matching committed non-retryable disposition independently under B before allowing ordinary shutdown cancellation. Let producer `:shutdown` cancellation commit, lose the reply and exercise the acknowledgement retry. The wrapper's cancellation write requires the current executing state and original execution fence. It must exclude already-cancelled rows from writes, because Basic's cancel-with-error predicate accepts them and can append a second error. Verify exactly one sanitized ERR-1 error and unchanged `cancelled_at` on retry. Confirm the first commit only with trusted same-execution evidence within the bound, or report unconfirmed. Keep this fixture separate from classified hard exit, shutdown and monitored timeout. [Basic cancel-with-error](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L297-L312)

### Outbox-only periodic disposition

**Tenant registry.** Installed [TEN-1-OUTBOX-REGISTRY-001](../../authority/contracts/TEN-1/extracted/TEN-1_Contract_v2.1.0.json#L505) authorizes one dedicated governed Ash read under the reconciler's separately authorized, revocable system context in `tenant_scope=global_ops`, with no active tenant or `org_id` in execution context and `app.current_org_id` unset. Require the specific capability and restrict access to full audit, including denials, under TEN-1-DSAR-ORCH-001. PostgreSQL FORCE RLS independently verifies read authorization for that transaction and permits at most the one active registration for the pass. A role, a caller-set flag, a tenant key or an unset tenant cannot authorize it. The store is tenant-scoped outside the global allowlist. Return only necessary registration data and the tenant key to the authorized reconciler. Exclude caller-selected keys, arbitrary lookup, lists, counts, activity inference, tenant business joins and public or user access. Missing, revoked, stale or unverifiable authority reveals neither key nor registration status. Absence says nothing about tenant existence.

A wake confers no authority. Revalidate capability and registration every pass, including after restart. End the dedicated read transaction and use explicit org scope with transaction-local `app.current_org_id` before tenant business access. Provisioning and revocation remain owner-authorized tenant writes. In the same tenant DB transaction as deadline initialization, disposition, notification admission, reply, retirement or exhaustion, verify current capability and active registration against the pass revision. Lock or CAS the authoritative revision so revocation or registration change that wins first rejects the stale write. A write committed first remains committed. No cached enrollment, tenantless fallback or runtime-config revision can supply the fence. See [TEN-1-GATE-147](../../authority/contracts/TEN-1/extracted/TEN-1_Test_Gates_v2.1.0.json#L1257). Decision 4 approved the registry schema and exact paths on 2026-12-04. The exact DB-verifiable registry authorization representation requires separate owner approval. The one-row FORCE RLS and transaction-authorization proofs remain qualification requirements.

**Eligibility and DB time.** Under FORCE RLS and transaction-local `app.current_org_id`, select a bounded, fair set of current pending heads where `ordering_sequence = last_delivered_sequence + 1`. The first authorized observation writes one DB-time deadline via tenant/stream/event/revision CAS. If initialization rolls back, a later pass reselects the head. Never age a pending successor before it becomes head. A governed worker release may record a later durable retry timing bound under its existing fence. Check the effective cutoff under DB time at the disposition write. Use only the persisted first-observation deadline and applicable governed release timing. Queue rows and outcomes supply no recovery evidence. Evaluate a claimed head independently on its original expired lease, including when a pending window was never set. Process independent streams fairly even when a head is locked, conflicting or failing.

**Disposition and handoff.** Recheck authorized tenant, stream head and exact predecessor cursor, original event/cycle, revision, claim generation and applicable deadline or lease in the same governed AshPostgres transaction using §11's event-before-registration order and fenced registration reread. Exactly one governed transition wins. Move the unresolved head to `recovery_required` and commit the sanitized blocked-head alert intent atomically, keyed by tenant/event/cycle. The owning-worker final transition uses the same intent key. The losing write changes no state, timing, cursor or intent. Keep event and dedupe identity, cycle, original claim fence and cursor. Leave successors blocked. The reconciler never invokes a handler, inserts or reopens a job, or changes committed delivery or recovery. A late worker cannot dispatch again or mutate the state. No replay, manual replay or automatic re-enqueue is in T0-02A.

**Accepted schedule-versus-disposition race.** TICK-90 accepts that a lawful retry or snooze acknowledgement can commit a `scheduled_at` beyond the head's pending cutoff before the reconciler disposes of the head. The reconciler may then commit `recovery_required` from governed outbox evidence while that job is still scheduled. The queue acknowledgement and governed disposition remain independent. The wrapper's governed access stays within OBQC-1-QUEUE-STORAGE-001 and OBQC1-ENGINE-ACK-001, including their trusted committed-evidence check with valid tenant authorization. It does not read outbox timing for schedule protection, renew a bound, or veto a lawful schedule because of disposition. Disposition never substitutes a discard or ERR-1 for a lawful retry or snooze. The installed rule for unavailable or indeterminate classification still applies.

Existing fences provide the safety proof. TICK-78 requires the owning worker's classified final write to hold the original unexpired lease at write time under §11. TICK-77/78 enforce the execution and claim generation fence for all governed writes and the cursor CAS for successful delivery. TICK-72/78 reject a stale zero-row acknowledgement as proof of an applied outcome under OBQC1-ENGINE-ACK-001. TICK-76 owns the generated result guard and TICK-78 proves no dispatch on refetch after committed recovery. When a scheduled execution later sees the committed recovered head after tenant validation, it takes the normal successful no-op completion path. It claims nothing, invokes no handler, changes no outbox state or cursor and creates no second alert. Its queue completion acknowledges only the no-op execution. EVT-2 at-least-once and handler idempotency are unchanged. A false-positive `recovery_required` can block a stream even though its scheduled job could otherwise have delivered. Record that accepted cost with a sanitized counter on suppression, under §18, without querying the queue from the reconciler.

**Notification custody.** The reconciler child selects due alerts and escalations independently of delivery state. Each stage has its own stable recipient dedupe key, durable revision, attempt count and active attempt token with a DB-time expiry. In the registry-fenced transaction, CAS the expected due revision, remaining allowance and absence of an unexpired active token for that stage. Reject admission while an unexpired token is live, even at the new revision and below the cap. Admission spends one slot. Commit before the external send. Each admitted token permits at most one application-level transport request, even if multiple handoffs try to use it while it remains valid. A subsequent permitted retry requires its own newly admitted token. Each destination must deduplicate by its stable key. The handoff mechanism remains open. Apply a reply only to the matching live attempt, custody revision and still-authorized registry revision. Stale, duplicate and out-of-order replies cannot alter custody, spend an attempt or create escalation. On expiry or lost reply, retire the attempt by custody CAS inside the registry-fenced transaction. Use the same registry authorization for exhaustion, including exhaustion reached on retirement. A permitted retry uses the same recipient key and a new token within the cap. Keep ambiguous exhaustion actionable. A successful reply that wins the CAS prevents failure or escalation for that stage. Final refusal or exhaustion winning first atomically records pending escalation for the alert, or stopped actionable custody for the escalation. Late success cannot reverse either result. Both paths use bounded recovery backoff with jitter and preserve progress of unrelated intents.

Send admission reserves a slot. Under the supervised OTP driver, immediately before handing the request to the transport, re-check that the token is live under DB time, unretired and bound to the current stage and an unrevoked registration. The irreversible, single-use transport acceptance approved under Decision 4 on 2026-12-04 must order send start against retirement, escalation, revocation, expiry under DB time even without retirement, and removal or re-registration. Authorize only the registry revision and original pass send-start cutoff bound at admission. Acceptance at or after that cutoff makes no request, even if the token remains live and the hard deadline has not elapsed. A check completed before a pause cannot authorize a later transport call. If invalidation wins before send start, make zero transport calls even if admission committed first. Releasing the DB fence is a preflight step. The transport-side acceptance gate must still serialize the actual start against invalidation, including after a pause with no checkout held. The assigned work must demonstrate feasibility before the owner approves the selected mechanism's exact components and paths. Activation stays blocked until feasibility is demonstrated and the owner approves those components and paths. If the authorized request has already started before revocation, it may remain in flight and cannot be recalled. Recipient deduplication does not grant send authority. A reply after revocation cannot confirm or change custody under the old revision. Preserve the unresolved attempt durably across restart and reevaluate it only under current authorized custody and the original recipient key and retry cap. This applies to alert and escalation. Neither sends nor replies can change delivery state or cursor. A persistently refusing or unavailable escalation destination leaves actionable custody for the named owner independent of either recipient. No recursive escalation or automatic reopen. Confirm an existing approved custody path or submit exact additions under Decision 4.

### Commit-boundary proof split

TICK-76 proves the generated result guard rejects success before fenced delivery or recovery. TICK-76 injects actual completion with unresolved delivery against isolated never-claimed, live-lease, expired-lease and released fixtures, including a later execution failing while an earlier lease is live. TICK-78 repeats with the implemented lifecycle. TICK-78 verifies the guarded owning-worker proof, queue persistence, stale and zero-row acknowledgement negatives and no handler invocation on refetch after committed delivery or recovery. The reconciler child, after TICK-78, proves expiry for those unresolved events and for never-claimed, current or earlier claim, and previously released cases. Test fetch before task start, node death with rescue disabled, producer/foreman or detached acknowledgement loss, database write failure and lost commit confirmation. Repeat after retry release, delivery/cursor commit and fenced recovery. After committed release prove durable timing survives and the existing job can dispatch on an eligible retry, deduplicating an earlier effect. After committed delivery or recovery, refetch without dispatch. Treat cancellation, exhaustion, queue outage and completion as independent fixture observations and prove the same outbox-only eligibility with queue evidence withheld.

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
`outbox.reconcile`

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
- stale-fence rejection count;
- scheduled executions suppressed after committed `recovery_required`, using the low-cardinality counter `outbox_scheduled_execution_suppressed_total` and no event or tenant identifiers as labels. Document it as a signal of the accepted false-positive recovery cost, without treating it as proof the handler would have succeeded.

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
- direct `oban ~> 2.24`, with `mix.lock` and the loaded Oban application and Basic engine verified at exactly `2.24.2` under OBQC-1-QUEUE-STORAGE-001. The configured engine must be the qualified wrapper for that Basic version. TICK-72 stops on any other resolution or loaded engine mismatch.

Required migrations include:

- canonical Oban migration for the selected Oban release;
- outbox dedupe table;
- outbox stream cursor table;
- outbox event table;
- RLS;
- constraints/indexes;
- TICK-72 creation and rollback of the canonical partial index in the Oban migration approved under Decision 4 on 2026-12-04, with constrained-role queue verification.

TICK-72 owns the queue prerequisite and stock Basic fixture evidence. Verify migration up, the exact §14 index definition, the runtime role and removal of the custom index in isolated safe rollback. Keep the queue outside tenant RLS under §13. TICK-73 waits until TICK-72 is complete. Retain the completed TICK-84 PostgreSQL 18.7 prerequisite and its [MAINT-02 handoff](../../ticketing/docs/handoffs/JIP-T0-MAINT-02.md). TICK-73 owns the tenant tables, generated migrations and FORCE RLS proof under the existing constrained role on PostgreSQL 18.7. TICK-74 owns the dedupe and cursor upsert proof on PostgreSQL 18.7. Through the approved Ash interfaces and under FORCE RLS, both upserts must preserve same-tenant behavior and deny cross-tenant reads or mutations and missing-tenant requests. Workstation PostgreSQL 18.6 evidence is supplemental only. Record the exact server version and role posture with the evidence.

### Implementation sequence and proof owners

| Item | Native prerequisites in the Plane handoff | Scope and acceptance evidence |
|---|---|---|
| TICK-72 | TICK-88 and TICK-81 (Done), TICK-89 authority installed | Oban dependencies, migration, partial index, configured wrapper and isolated engine fixtures with stock Basic comparison. Require locked and loaded Oban 2.24.2 exactly. Prove OBQC1-ASH-CAP-002, OBQC1-QUEUE-STORAGE-001 and OBQC1-ENGINE-ACK-001 qualification before dependents proceed. TICK-72 qualifies signer/verifier availability and access separation during its assigned work. Orchestrator readiness review still applies. |
| TICK-73 | TICK-72 and TICK-84 (Done) | Three Ash resources, generated schema migration and FORCE RLS, including the durable original-execution binding, head deadline and alert-custody fields in the existing OutboxEvent resource under the Decision 4 fields and exact paths approved 2026-12-04. MAINT-02 remains an acceptance prerequisite. |
| TICK-74 | TICK-71, Done, and TICK-73 | Finite dedupe and stream cursor CAS, including both 18.7 Ash upsert proofs. |
| TICK-75 | TICK-72 and TICK-74 | Governed four-way enqueue and initial durable job insertion. Prove fresh bound insertion and rollback under §14 with an isolated generated trigger fixture where the locked delivery trigger has yet to land. Keep producer entry points inactive. |
| TICK-76 | TICK-75 | Wire the bounded tenant-bound generated trigger, explicit canonical backoff callback, loaded worker timeout qualification and private generic entry. Prove its tenant guard and transaction-local RLS handoff by executing the actual worker. With TICK-73 resources and TICK-75 enqueue in place, own the fresh bound-row and forced-contention proofs through the governed enqueue and actual trigger. |
| TICK-77 | TICK-76 | Ordered claim lifecycle, generation fencing and test dispatcher with transactional handler effects, common lock order and the DB timeout exception approved 2026-12-04. |
| TICK-78 | TICK-77 | Guarded owning-worker final write and atomic alert intent, real generated-worker retry/discard/cancel evidence, result-boundary fault, timeout outcome matrix and real loaded timing requalification for claim, dispatch and recovery. Periodic deadline recovery and alert publication belong to the reconciler child. |
| Proposed tenant-scoped periodic reconciler child, ID unassigned | TICK-78 and TICK-89 (Done), proposed | Registry schema owner under Decision 4, first-observation deadlines, outbox-only disposition and bounded alert/escalation custody. Own all periodic deadline and contention proofs in §22. |
| TICK-79 | TICK-78, plus the proposed reconciler child | Final cross-resource regression, gated activation, verified merged-state docs and handoff. Collect the TICK-76, TICK-78 and reconciler proofs before closeout. |

Retain the existing native edges. After Plane assigns the reconciler child's ID, add `reconciler child blocked_by TICK-78`, `reconciler child blocked_by TICK-89` (Done and satisfied by installed PR #78) and `TICK-79 blocked_by reconciler child`. TICK-90 is Done and contributes no blocking edge.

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
- entering recovery preserves original sequence and leaves successors blocked;
- head-of-line snooze does not consume retry attempts.

### Transactionality

- dedupe + cursor + outbox + Oban job commit together;
- forced rollback removes all four;
- TICK-76 owns this integration proof after TICK-75. With stock Basic uniqueness locking enabled, overlap distinct unique predicates in two organizations and force them to contend for the same advisory lock key. Drive the actual enqueue through direct `AshOban.run_trigger/3` with the explicit tenant and exercise Basic's successful conflict with no inserted row. Inspect persisted rows after transaction completion. Each accepted enqueue must persist its matching tenant and event job. Otherwise assert the transaction rolled back the event, dedupe reservation and cursor change, with no orphan job. Capture proof on the governed outbox path before increment closeout. A stock Basic prerequisite fixture alone cannot prove outbox atomicity.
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
- TICK-78 exercises missing worker, malformed outer args and timeout setup failure below and at max attempts. Generic action is never entered and invalid tenant identity performs no governed access. Inspect actual outcomes and trusted correlation. See §16 for distinct producer and generated failure branches.
- confirm queue storage is outside tenant RLS and absent from the global-resource allowlist. Verify constrained-role claims through the configured Basic wrapper by queue and state across two organizations before tenant context;
- review runtime call sites for direct application reads or writes of the queue, including same-role internal callers. Verify tenant-facing paths expose no jobs or queue activity and queue access grants no governed-resource access;
- under the constrained role on PostgreSQL 18.7, verify FORCE RLS for all three tables and prove both Ash upsert paths preserve same-tenant operation and deny cross-tenant reads or mutations and missing-tenant requests;
- wrong-tenant event is hidden according to TEN/ERR;
- generated scheduler cannot run for tenant-scoped delivery;
- tenantless scheduled-action fan-out is absent;
- actor is not persisted;
- no payload/token/PII leakage into job args or logs.

### Delivery and recovery

- TICK-77/78 prove explicit handler success and cursor CAS, head-only ordering, pending release on classified retry and idempotent effects on eligible retry of the existing job. Qualify the §11 application-work design budget and effective backstop expiry under a paused application, common lock order, handler contract and rollback on failure. TICK-78 runs the timeout matrix for attempts remaining, exhaustion and lease loss on the generated AshOban path and the Oban monitored timeout followed by detached acknowledgement. Snooze before claim while blocked by ordering or an earlier lease, refetch the same job ID/attempt and reject stale acknowledgements using the original execution fence. Reject post-claim snooze without decrement or release.
- TICK-76 proves the generated result guard. TICK-76 injects unresolved completion in isolated fixtures for all four histories. TICK-78 repeats with the implemented lifecycle. TICK-78 exercises the live-lease final write and atomic intent followed by sanitized discard in the same execution, the distinct generated nil/stale/explicit-cancel branches and all three post-commit/pre-return failure fixtures in §16 for the selected early-discard route. Prove a final-attempt retryable result preserves the live claim through recovery and intent commit, then records the same execution's discard. Fault unavailable classification and uncertain acknowledgement before and after commit. Test complete acknowledgement suppression separately. A completed job after successful final recovery fails the discard gate.
- TICK-78 exercises an applied queue acknowledgement and a stale zero-row acknowledgement. Qualify both detached evidence layers in §16, including ordinary shutdown after confirmed abort, committed release/delivery/recovery, verified periodic disposition, and unknown evidence. TICK-72 qualifies and TICK-78 repeats a producer `:shutdown` before `perform/1` for a never-claimed head below and at max attempts. Prove the no-governed-transaction outcome with the locked evidence and writer fence, verify classification separately, and require the original queue execution fence. Verify one persisted sanitized cancellation, no governed mutation, and no fallback if the evidence is ambiguous. Verify stale work cannot alter queue or event state, and no acknowledgement alone can dispose of an unresolved event. A missing row alone fails closed in all four histories. Refetch delivered or recovered events without another dispatch or cursor advance.

Coverage uses N = never claimed, C = current execution's claim, L = earlier execution's lease, and R = previously released to pending. TICK-78 pairs ordinary shutdown with a committed cancellation and lost reply with N, L and R, in addition to the existing C case. Pair explicit generated cancel and nil final-error read followed by generated cancel with N, C, L and R. For N and R, exercise the missing-live-claim guard at final update. For C, let the current execution's original lease expire before its final update. For L, let a later execution reach the final update against the earlier lease. In all four histories let the actual generated final read find the row and drive the guarded update to the stale or no-longer-applies result. Prove generated cancel. These cases make no recovery write. Inject pre-action failure at max attempts under N, L and R. C is not applicable because the failing execution never reached claim. Exercise those existing pre-action paths and exercise missing, forged and copied correlation bindings before the generic action. No governed lookup occurs for invalid inputs. The reconciler child reuses the unresolved branch histories with queue evidence withheld and proves the applicable pending or lease expiry.
- TICK-76 qualifies diagnostics on the exact loaded generated trigger before acknowledgement, including an isolated failing final-error action. TICK-78 repeats against the implemented lifecycle with live retry/discard and a failing final-error action. Exercise exceptions and returned errors in both proofs. AshOban 0.10.3 enables `log_errors?` and `log_final_error?` by default and can format an action exception before the engine runs. Prove that the permitted trigger configuration or safe errors at the action boundary prevent raw logging. Flag any change to either switch for owner approval, even if the certified profile stays unchanged. Exercise the generated non-atomic error-handler failure branch in which the recovery update returns a non-stale error and `check_for_oban_return/1` returns nil. That branch formats an error, logs and reraises independently of the switches. The fixture must pass on that branch as well as switch-controlled paths. Keep the selected profile pending any new owner decision. Use synthetic secrets, PII, event bodies, business records and permission snapshots. Capture generated logs and outputs of the effective Oban telemetry subscribers, including subscribers that receive the exception, result or stacktrace before any sanitization. Prove no raw sensitive input, exception or stack trace reaches logs or exported diagnostics. Engine storage sanitization alone cannot pass this test. TICK-78 separately inspects args, meta, tags, errors and attempts for sanitized storage, classified outcome, all five ERR-1 fields, propagated `request_id` and UTC `occurred_at` to six fractional digits. [Trigger log defaults](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/ash_oban.ex#L305-L314), [generated logging](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L700-L731), [unconditional final-error-action failure](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L987-L1001), [Oban exception telemetry](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L264-L284)

### Periodic reconciler proof

- After TICK-78, the reconciler child runs the §16 deadline and fault cases under PostgreSQL 18.7 FORCE RLS. Cover never claimed, a current or earlier claim, and a previously released event. Test cancellation below and at max, exhaustion, unresolved completion, committed or missing acknowledgement, an earlier lease with a later failed attempt, and no recovery before the applicable pending deadline or original lease expiry. Claim a head before the first reconciler observation, let the original lease expire with no pending deadline ever set, and prove one fenced disposition and one intent. Repeat with queue evidence withheld. Disposition starts no job or delivery attempt. Refetch of the existing job cannot dispatch or change delivery state.
- Fault first-observation deadline creation for pending heads, including new and caught-up streams and a successor that becomes head after its predecessor delivers. A later bounded pass reselects and writes exactly one DB-time window. Under the supervised OTP driver race revocation and removal against first-observation deadline initialization for never-claimed and released heads. If revocation or removal commits first, no deadline exists. If initialization commits first, exactly one window persists. Add the counterexample of a retryable pre-action failure just before the never-claimed head's cutoff. Exercise delayed retry acknowledgement, the longest 3,600-second base delay with maximum permitted jitter and clock skew, and a tick racing the existing job as it becomes eligible. Inspect actual persisted `scheduled_at` and staging in the fixture. Prove disposition cannot precede the configured cutoff or an applicable governed release bound. Exercise an eligible worker claim racing disposition and assert the lifecycle CAS decides the winner. Preserve the existing claim-versus-expiry race after the lawful cutoff. Test staging and skew, and fair progress through backlog and repeatedly locked or failing heads. Race a legitimate first or retry claim against first-observation initialization and pending expiry. Exercise each lawful winner. The stale operation changes no deadline, claim, cursor or intent.

- The reconciler child owns the end-to-end TICK-90 fixture. In separate retry and snooze cases, commit a lawful schedule beyond the pending cutoff before pending disposition commits. Let that job execute afterward through the actual generated worker and configured wrapper. Prove a tenant-validated recovered-head refetch, zero handler calls, no claim/generation change or other outbox, cursor or alert mutation, and normal queue completion without a manufactured discard or ERR-1. Repeat both retry and snooze with disposition committed before their lawful acknowledgement. Periodic recovery supplies no matching committed non-retryable classification for the original execution. Verify the unchanged ordinary queue outcome and no substitute discard or ERR-1, then run the later wake and prove zero governed writes or handler calls. A retry can still append its ordinary sanitized retry record. Verify the sanitized suppression counter and the retained blocked-head alert in both orderings. TICK-79 documents false-positive recovery and stream blocking as an accepted operational cost, with no claim of delivery.
- Race two passes and the owning worker's final write or completion against the reconciler. Keep the test-handler transaction bounded under §11. TICK-78 proves rollback of provisional effects when the transaction aborts, and the reconciler child proves the second-node handoff. Pause after the worker's last preliminary lease check but before handler invocation and acquisition of the admission lock. Let the original lease expire, commit disposition, then resume. The locked reread rejects admission and no handler effect or outbox mutation commits. Also use a claim with little time remaining, then pause after the final locked lease check and before invoking the handler. Prove the reconciler cannot dispose while the lock is live, then force the bounded transaction to roll back, let the residual lease expire, commit disposition on the second node and resume the stale continuation. Use a rollback-surviving entry probe, such as an ETS counter or test-process message, from test instrumentation only. Force and observe a stale handler entry. Inspect persisted rows for zero effects and no outbox, cursor or intent change. Disposition remains authoritative and the continuation cannot switch transactions. In contention runs verify the shared lock order both against disposition and against registration-fenced deadline or alert writers while revocation competes. Exercise both commit orders and a deadlock or serialization fault. Verify safe conflict mapping and no stale mutation. For a handler already admitted, fault expiry at the final CAS and prove the same rollback. Prove the separate idempotency fixture with an eligible retry and no replacement job. These claimed-head cases do not change either TICK-90 pending-head outcome.

- TICK-78 stalls durable commit on an isolated fixture with the event lock held past 2,000 ms. Verify lock-hold telemetry and alert, with the measured interval ending at confirmed commit or abort completion. After the stall, inspect both contenders, the test effect and outbox/cursor state. Prove at most one committed effect, no stale write and correct acknowledgement evidence. The stall is operational evidence and does not have to meet the application-work budget.
- Exercise the registry under the constrained role, wrong/missing tenant, revocation and removal during a pass, and restart under the current registry. Execute [TEN-1-GATE-147](../../authority/contracts/TEN-1/extracted/TEN-1_Test_Gates_v2.1.0.json#L1257) through the actual Ash action and PostgreSQL 18.7 constrained role with FORCE RLS and `app.current_org_id` unset. With multiple active registrations prove only the single authorized row and required fields are available. Compare denial for existing and absent registrations, including missing, revoked, stale, unverifiable, ordinary user, tenant and unrelated global_ops contexts. Check allowed and denied audit and restricted diagnostics. Verify other Ash reads, registry writes and business access reject missing tenant. With raw SQL test fixtures as that same role verify row and count denial outside the transaction, forged caller context and a later transaction, and no second registration or business row within the authorized transaction. Verify INSERT, UPDATE and DELETE fail in both contexts and inspect unchanged rows. Test no caller-selected lookup, listing, counts, joins, or public route. Prove explicit org handoff, restart revalidation and both commit orders against registry revocation. Verify bounded batch/duration/cadence/concurrency, wake-up, duplicate ticks, stopped or stalled delivery queue and approved retry/stop limits for the selected driver. Exercise time-based admission with slow sequential requests, a stalled operation at the pass boundary, regular ticks during each longer retry delay, and the transport-acceptance proof in Decision 4. Pause after release of the DB checkout before actual send start and across the original pass's send-start cutoff, race duplicate handoff and deliver a reply at the hard pass deadline. Exercise both notification stages.
- Crash before and after recovery/intent commit and before alert publication. Repeat with lost reply, restart dedupe and crash after final refusal commits but before escalation. Exhaust each recipient and prove bounded retry, stop, retained actionable custody and one authorized escalation where reachable. For each stage, admit a publisher with at least one slot remaining, then reselect at the new revision while its token is unexpired. The second publisher must spend no slot and send nothing. Separately race for the last slot, reject stale replies, and race success against final refusal or escalation. Kill the publisher after admission commits and before the external call, including on the final slot of each stage. For alert and escalation under the supervised OTP driver, pause after the publisher's last preliminary authority check and before transport acceptance. In separate cases retire the token, advance the stage to escalation where applicable, revoke the registration, expire the token under DB time without retiring it, or remove and re-register the tenant. Resume and assert zero transport calls whenever invalidation wins. A new registration cannot authorize an attempt admitted under the old revision. For each stage under the supervised OTP driver, also race concurrent handoffs of the same still-valid token and repeat a handoff using that token while it is still valid. Assert at most one application-level transport request per token without relying on recipient deduplication. Keep the separate case with an authorized request already in flight. On restart the spent slot is not refunded. Retire the expired attempt within the existing cap and retain actionable custody, escalating or stopping as appropriate. Test both commit orderings with registry revocation for disposition and each stage's admission, retirement after expiry or lost reply, and exhaustion. Include an in-flight reply after revocation and restart custody. Run the proof with the supervised OTP driver. Unrelated authorized intents progress with delivery and cursor unchanged.

### AshOban/Oban compatibility

- TICK-72 executes [OBQC-1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L809) and [OBQC1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L351). Assert loaded `AshOban.build_trigger/3` and `AshOban.run_trigger/3`, compile `trigger` and `schedule` as `AshOban.Trigger` and `AshOban.Schedule`, and check generated behavior against the exact 0.10.3 profile. Confirm registration and execution of `AshOban.Verifiers.VerifyModuleNames`, a valid naming fixture and an invalid fixture whose verifier warning fails CI. Reject unprofiled loaded versions and failed export, entity or verifier checks. TICK-76 adds a Ticketing CI negative with omitted `scheduler_module_name` and `scheduler_cron false` in the generated worker fixture.
- TICK-72 qualifies the configured wrapper under [OBQC1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L290) and [OBQC1-ENGINE-ACK-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L381), with an isolated evidence fixture and stock Basic comparator. TICK-78 repeats on the real generated worker. Prove executor retry via `error_job/3` and exhaustion via `discard_job/2`, and inspect persisted retry, discard and distinct error-bearing cancel. Sanitize before any write. Prove the wrapper does not send an error-bearing acknowledgement through Basic's formatter. During the producer `:DOWN` path verify ordinary shutdown cancellation only with trusted evidence that rules out matching non-retryable disposition. The reconciler child owns deadline disposition.
- TICK-72 inventories every instance and maintenance route to the shared database, prefix and table. Verify effective services, normalized legacy aliases, plugin lists and custom maintenance paths. Use aged eligible fixtures for rescue below and at the limit and for pruning completed, cancelled and discarded jobs. In an isolated positive control on the same table/prefix, prove a leader ran the operation, the tick ran and the batch limit admitted the fixtures. With the approved topology, prove those rows cannot be touched even by an instance serving another queue. If the inventory is incomplete or selective pruning is needed, stop under §13;
- TICK-72 performs the bounded call-site audit and negative tests for reachable single and bulk cancel, including executing jobs, delete, retry, update and conflict replacement of protected fields. Prove attempts, routing, identity and state stay unchanged. Ordinary staging, retry and snooze must still progress to a new fetch with rescue and pruning disabled. Inject a progression failure. A scheduled or retryable row that stops progressing is nonterminal and must fail the TICK-72 rollout gate, with Decision 3 required for any recovery that cannot wait for ordinary progression;
- TICK-72 and TICK-78 exercise producer `:shutdown` below and at max attempts and pre-action source failures with valid and invalid tenants. Verify propagated correlation and applied retry, cancel or discard only when trusted evidence authorizes it. Indeterminate classification or correlation must leave the acknowledgement unconfirmed under the same shared deadline. TICK-72 proves queue persistence only. TICK-78 proves the generated branch behavior and stale or missing-row rejection. The reconciler child proves deadline disposition separately;
- stable generated module names;
- `scheduler_cron false`;
- TICK-76 covers first deployment with no previous worker or queued legacy jobs. Test and record the initial version and a sanitized fixture of the exact persisted payload shape as the compatibility baseline;
- for every later deployment, use `obqc1.verify_job_versioning` in CI to replay the current fixture and a sanitized fixture from the actual immediately previous deployment against the current worker. Record the prior deployed source commit SHA and fixture digest in CI evidence and preserve the fixture for the next check. If shapes are incompatible, resolve the canonical drain, transform or versioned-worker prerequisite before activation;

TICK-79 blocks rollout until the configured engine qualifies under OBQC1-ENGINE-ACK-001 and the existing OBQC-1 job-versioning gate passes for current and actual previous deployment jobs. Verify the configured wrapper can process prior jobs with trusted correlation and the preserved generated profile. If a prior job lacks verifiable evidence, stop activation until an authorized drain, transform or versioned worker is proven. Do not infer a prior fixture or silently accept an unsigned job. First-deployment handling requires evidence of both no prior worker deployment and no queued legacy jobs.

TICK-76 qualifies the explicit timeout on the actual loaded generated worker, including pre-handler setup, post-handler completion or monitored exit and transfer to acknowledgement. TICK-72 qualifies the staging and skew measurement boundaries. Use the owner-approved Decision 4 caps before accepting the cutoff. TICK-78 repeats the loaded timing proof with real claim, dispatch and recovery, including row-lock contention, database timeout, stalled commit and the monitored timeout's detached acknowledgement. The 60-second modeled worker phase budget does not cap a stalled infrastructure commit or lock release. If qualification cannot demonstrate the cap through the actual loaded paths, stop activation and revise the envelope for owner review.
- unknown payload version rejected;
- framework reserved keys cannot be replaced;
- complete args remain under absolute size cap;
- equivalent unique jobs from two organizations create separate rows through Basic, using the same worker, queue and logical inputs apart from tenant identity. Exercise a same-tenant conflict to prove uniqueness is active. If replacement is configured, exercise it and verify the other tenant's row is unchanged;
- fresh-write outbox jobs read the primary and persist only references in the versioned Ticketing payload. In isolated non-outbox fixtures, prove the minimal-subset guard and exercise primary read when that subset is impermissible. In a fresh-write export fixture, reject a non-ID argument below 2,048 bytes and IDs-only arguments above 2,048 bytes but within the generic OBQC-1 limit. Verify neither set persists;
- inspect the exact §14 partial index via `pg_catalog` and verify the integrations limit against the per-node, global and queue bounds;
- TICK-76 proves the loaded trigger's explicit recovery callback and TICK-72 qualifies enforcement when the executor uses its fallback.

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

**Reconciler documentation impact.** UPDATE the §23 paths already listed. In `ticketing/docs/platform/runtime.md`, record the periodic driver, approved tenant input, cadence, capacity, failure backoff and isolation from delivery, pause and rollout. Document the conservative pending cutoff, the TICK-90 false-positive recovery cost and the suppressed scheduled-execution counter. Record the shared lock order, 2,000 ms work budget and observed-hold alert, and the transaction-end evidence required for detached acknowledgement. In `database.md` and `tenancy-and-authorization.md`, record the deadline and fence evidence, constrained-role FORCE RLS and no queue-row dependency. In `testing-and-quality-gates.md`, record the reconciler matrix, races, crash restart, ordering, execution freshness and failed-pass isolation proofs. CREATE the existing planned `outbox-and-job-delivery.md` and `JIP-T0-02A.md` handoff with the owner scope decision, approved lifecycle/bounds and verified merged-main evidence. Document only merged behavior. Do not create Occurrence or admission-policy dossiers in 02A.

The platform database and tenancy docs must record the queue exception and constrained role alongside the FORCE RLS boundary for the three outbox tables. The runtime and outbox docs must describe approved framework access, tenant-partitioned uniqueness, the worker tenant handoff, pool and topology limits, primary-read and export limits, and safe persisted job fields. The testing docs and handoff must reference the exact contention, retry and discard evidence, index inspection, PostgreSQL 18.7 FORCE RLS and upsert results, the provenance of worker compatibility fixtures, and any open production rollout prerequisite. The handoff also records the exact merged main SHA, JIP, dependency versions, migrations and remaining producer prerequisites.

## 24. Risks and implementation stop conditions

### Installed authority and TICK-72 qualification stops

**Configured engine.** [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L979), [OBQC1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L290) and [OBQC1-ENGINE-ACK-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L381) require the configured framework-owned Basic 2.24.2 wrapper. Stock Basic appends `attempt`, `at` and formatted text on retry, discard and cancel-with-error. Use it only as a comparison. Require structured full ERR-1 before persistence, same-execution confirmation after lost reply and a single finite acknowledgement budget across executor and producer. Stop TICK-72 if the wrapper cannot meet these requirements on the exact loaded paths. [ERR-1 record](../../authority/contracts/ERR-1/extracted/ERR-1_Contract_v2.0.1.json#L434), [Basic formatter](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L577-L590)

**Generated worker capability.** [OBQC-1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L809) and [OBQC1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L351) pin the actual exports, compiled entities and registered verifier for the retained generated profile. Explicit names, including the scheduler when disabled, are a Ticketing CI requirement. Stop if the declared trigger or generated behavior cannot meet the exact loaded profile. [TEN-1-OUTBOX-REGISTRY-001](../../authority/contracts/TEN-1/extracted/TEN-1_Contract_v2.1.0.json#L505) and [TEN-1-GATE-147](../../authority/contracts/TEN-1/extracted/TEN-1_Test_Gates_v2.1.0.json#L1257) separately govern the reconciler's dedicated registration read. They grant no queue access to the reconciler and no registry access to generated schedulers.

### Scope and sequencing

Dependency resolution, the stock migration and the canonical partial index can be evaluated independently of error serialization. TICK-73's FORCE RLS and TICK-74's dedupe/cursor upsert proofs do not consume job errors or depend technically on their shape. In the current work graph, both still wait on TICK-72. Keep the migration boundary approved under Decision 4 on 2026-12-04. Retain the 18.7 gates and default sequence. No early-start scope is proposed. TICK-78 owns the selected engine's governed evidence integration and actual terminal-path proofs.

The following are technical proof obligations, not permission to improvise:

**Ash transaction + Oban insertion:** implementation must prove the Oban row participates in the same PostgreSQL transaction as the outbox rows.

**Expiry-aware Ash upsert:** implementation must prove `OutboxDedupeKey` can atomically replace only an expired reservation using database time under concurrency.

**Cursor atomicity:** implementation must prove sequence allocation and delivered-cursor CAS under concurrent requests.

**AshOban worker proof:** TICK-76 verifies the actual generated entry before TICK-77. TICK-78 verifies the guarded final-error path, the live-lease recovery and durable intent followed by the sanitized discard record from the same execution. A fixture, source inspection or sanitized application log cannot substitute for the persisted generated-worker evidence.

If any proof fails, stop the affected implementation and return to JIT. Do not replace it with direct Repo/raw SQL/ad-hoc workers without reviewed JIP amendment.

Production delivery transport remains deliberately deferred. That becomes a blocker only when a future producer attempts to activate a production mapping.

## 25. Derivative spec requirement

[SPEC-T0-02A v0.1.1](../specs/SPEC-T0-02A_v0.1.1.md) is the derivative SPEC accepted by the owner on 2026-12-04. The proposed Plane descriptions in the planning PR are review material. The orchestrator reconciles them against the live graph under the approved JIP and accepted SPEC, then applies the independent review, merged-main and dependency gates before promoting any child.

## 26. Definition of Done

JIP-T0-02A is complete only when:

- this JIP was explicitly approved;
- required derivative spec and Plane decomposition were completed;
- AshOban and Oban decisions were implemented without unrelated upgrades;
- TICK-73's three Ash resources and the Outbox domain are implemented. The reconciler child separately implements the fourth resource, `ReconcilerRegistration`, under the approved TEN-1 route.
- all tenancy/RLS constraints pass;
- finite-window event dedupe passes;
- stream ordering and cursor CAS pass race tests;
- the outbox lifecycle and all invalid transitions pass;
- same-transaction dedupe/cursor/event/Oban insertion is proven, including forced Basic advisory-lock contention;
- queue access, cross-organization uniqueness, index, concurrency and replication bounds pass the §22 gates;
- retry, discard, cancel-with-error, crash and exhaustion tests pass, including sanitized persisted records and the full ERR-1 field set required by current authority. Use the selected wrapper and unchanged generated profile. A departure from either selection or from ERR-1 requires a new owner decision.
- TICK-73 FORCE RLS and both TICK-74 upserts pass the constrained-role PostgreSQL 18.7 gates;
- TICK-78 proves the owning-worker final write and real queue outcomes. The reconciler child proves outbox-only expiry with a durable blocked-head alert and no job insertion or cursor advance.
- the periodic outbox reconciler proves governed outbox expiry evidence, both accepted-race cases, bounded fair progress, single-winner fencing, no dispatch on refetch after committed delivery or recovery, lawful retry dispatch after committed release while delivery stays eligible, cross-tenant isolation, crash idempotence and predecessor ordering;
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

Hex still lists AshOban 0.10.3 and Oban 2.24.2 as its latest stable candidates at this refresh. Their declared ranges accommodate the installed Ash 3.39.1, Ecto SQL 3.14.0 and Elixir 1.20.4. TICK-72 must resolve and audit the actual lock and verify the certified generated worker profile. Keep AshPostgres and governed Ash actions for persistence and transaction ownership. The existing defer decisions for Signals, Temporal Resources, AshStateMachine, Reactor, AshPaperTrail/AshArchival and Ash Storage still apply. AshPhoenix has no new outbox responsibility. [AshOban metadata](https://hex.pm/api/packages/ash_oban/releases/0.10.3), [Oban metadata](https://hex.pm/api/packages/oban/releases/2.24.2)

Stock Basic 2.24.2 can return a conflict-marked job when it cannot acquire a uniqueness lock even though it inserted no row. It also formats attempt errors on retry and discard. Treat these as distinct failure paths in the acceptance tests. Prove the selected integration can obey the existing atomicity and new storage rules before relying on it. [Oban Basic source](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex), [Oban job formatting](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/job.ex#L577-L590)

### Owner decision record

The owner recorded the 2026-12-04 selections on Plane parent TICK-70. TICK-89 is installed at `881a115aafdc55f52d7a7602170b212e793ca47c` via merged PR #78. OBQC-1 2.4.0 is the owner's minor release. The owner approved this packet under Decision 4 on 2026-12-04 after independent review r30 PASS. Implementation remains non-READY pending the orchestrator readiness gate.

1. **Decision 1: one framework-owned wrapper around Oban Basic 2.24.2.** Installed [OBQC-1-QUEUE-STORAGE-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L979) and [OBQC1-ENGINE-ACK-001](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L381) govern the selected wrapper, unchanged ERR-1 fields, committed classification, bounded acknowledgement and idempotent confirmation. Keep queue DML inside the framework and governed state access inside authorized Ash actions. Qualify trusted pre-action correlation and the shared finite bound. A departure from the selected wrapper, generated profile or ERR-1 representation requires a new owner decision.
2. **Decision 2: installed capability correction.** [OBQC-1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L809) and [OBQC1-ASH-CAP-002](../../authority/contracts/OBQC-1/extracted/OBQC-1_Test_Gates_v2.4.0.json#L351) govern the retained 0.10.3 profile, explicit module names and loaded-code checks in §22.
3. **Decision 3 owner selections.** Retain the four 2026-12-03 selections below. The additions dated 2026-12-04 select the wrapper for early discard, the supervised OTP tick and a dedicated governed transactional registration store.

   1. **Recovery only.** Fenced transition of an expired head to `recovery_required` with a durable sanitized alert intent in the same transaction. Keep identity, cycle and cursor. Leave successors blocked. Defer replay and all re-enqueue to a later JIP.
   2. **First observation.** The reconciler initializes exactly one DB-time window for a verified pending head. Reselect after a failed or rolled-back deadline write. Enqueue and cursor advancement do not initialize deadlines.
   3. **Outbox deadline only for unresolved terminal outcomes.** Cancel, exhaustion or queue completion provides no event mutation authority. The live owning worker retains its classified final write with the unexpired-lease guard.
   4. **Owner-provisioned tenant registry.** Explicit registrations with a separate authorized and revocable system context. Revalidate each pass and enforce removal, revocation and restart rules in §16.

   - **Early discard uses the Decision 1 wrapper.** A generated-profile change and early `cancelled` outcome were not selected. TICK-72 qualifies the exact loaded engine against stock Basic, including atomic insertion, queue fences, sanitized persistence, trusted correlation, classified discard and the finite end-to-end acknowledgement bound. Use an isolated evidence fixture at TICK-72 because OutboxEvent lands later. TICK-76 proves initial/previous payload compatibility, direct tenant-bound enqueue and actual generated-worker behavior on the same engine and profile. TICK-77 records and verifies the original execution/claim fence and retains classified outcome handling. TICK-78 connects the authorized primary Ash evidence read and proves all live post-commit, uncertain-acknowledgement and lost-acknowledgement cases under §16. An unavailable or ambiguous evidence read fails closed. A verified ordinary retry or cancellation remains subject to the existing policy. Engine callbacks do not grant tenant authority or direct access to OutboxEvent.
   - **Driver: supervised tenant-bound OTP tick.** Use a dedicated supervised execution path isolated from delivery. Prove the connection budget and a live wake-up with delivery stalled, bounded failure/restart/stop and no retry on denied tenant context. Keep traffic class and explicit retry profile `recovery`, with exponential backoff and jitter. See the approved bounds in Decision 4. TICK-79 records the effective configuration and isolation evidence. [OBQC-1 traffic and retry rules](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L834)
   - **Dedicated registry store.** The canonical route is installed in [TEN-1-OUTBOX-REGISTRY-001](../../authority/contracts/TEN-1/extracted/TEN-1_Contract_v2.1.0.json#L505), with [TEN-1-GATE-147](../../authority/contracts/TEN-1/extracted/TEN-1_Test_Gates_v2.1.0.json#L1257) for constrained-role Ash and SQL proof. Apply the sole capability-gated, audited global_ops registry read with DB authorization for one active registration per pass. Switch to explicit org scope before any tenant data access. Decision 4 approved the schema, policy design and exact paths on 2026-12-04. The exact DB-verifiable registry authorization representation requires separate owner approval. The one-row FORCE RLS and transaction-authorization proofs remain qualification requirements.

   **Capability evaluation, 2026-12-03.** At that evaluation, the baseline included Ash 3.39.0 and AshPostgres 2.16.0. See §3 for the patched baseline. Hex stable metadata listed AshOban 0.10.3 and Oban 2.24.2 as the selected but uninstalled prerequisites. This is source and API evidence. TICK-72 still owns resolved lock/audit and loaded-code qualification evidence.

   - **ADOPT: Ash and AshPostgres governed action on the §3 baseline.** Keep per-tenant authorization, explicit system context, FORCE RLS and transaction-local tenant setup. Use the tenant option on `Ash.transact/3` and database-enforced version/CAS under the same transaction as each guarded write. A failing predicate or write rolls back that candidate. Process memory or a scheduler singleton does not arbitrate worker/reconciler races. Existing Ash stack, migrations and focused proof suffice to evaluate the mechanism. Exact new schema costs depend on the selected representation. [Ash transaction documentation](https://hexdocs.pm/ash/3.39.0/Ash.html#transact/3), [Ash optimistic lock](https://hexdocs.pm/ash/3.39.0/Ash.Resource.Change.OptimisticLock.html)
   - **REJECT: AshOban 0.10.3 generated scheduled trigger and tenantless scheduled-action fan-out.** `scheduler_cron`, `where`, `read_action` and `list_tenants` can narrow and stream records, then enqueue generated work. The trigger scheduler can accept a static single-element `list_tenants` and a bounded filtered read. Its control job still lacks a certified single-tenant identity, OBQC-1 prohibits governed tenant-resource access from it, and it streams before separate inserts. A scheduled-action worker supports explicit `args["tenant"]`, which differs from the prohibited tenantless fan-out and first-tenant fallback. That support does not authorize using scheduled actions as this increment's periodic driver. The separate delivery trigger stays `scheduler_cron false` with the certified tenant/payload and no serialized actor. [AshOban trigger DSL](https://hexdocs.pm/ash_oban/0.10.3/dsl-ashoban.html#oban-triggers-trigger-scheduler_cron), [generated scheduler](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L237-L273), [explicit-tenant scheduled worker](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_action_workers.ex#L85-L151), [OBQC tenant rule](../../authority/contracts/OBQC-1/extracted/OBQC-1_Contract_v2.4.0.json#L956)
   - **REJECT as the required driver: Oban 2.24.2 Cron job calling an Ash action.** Its static crontab and leader-based enqueue can supply configured args, but a Cron job supplies no tenant or actor authority by itself. Even a separately authorized per-tenant job would rely on queue persistence, staging and fetch on the same shared Oban system the reconciler must tolerate failing. Its insert is separate from the governed event transaction, Cron leadership cannot fence delivery races and repeated ticks still need CAS. Leave Cron off for this increment. [Oban Cron](https://hexdocs.pm/oban/2.24.2/Oban.Cron.html)
   - **SELECTED: supervised tenant-bound OTP tick.** OTP supervises the runner and wakes one registry-scoped pass without an Oban enqueue. Restart loads current authority. Durable CAS still decides write and send races. Decision 4 approved the capacity and exact wiring paths on 2026-12-04. [GenServer](https://hexdocs.pm/elixir/1.20.4/GenServer.html), [Supervisor](https://hexdocs.pm/elixir/1.20.4/Supervisor.html)

   **Shared queue and ownership.** Keep the shared-table and maintenance locks. TICK-73 owns the deadline and alert fields on the existing resource under the approved Decision 4 fields and exact paths. The owner selected a dedicated governed transactional registration store. Decision 4 approved its schema, exact paths and the reconciler child's schema ownership on 2026-12-04. TICK-78 owns the live worker and persisted failure proofs. The reconciler child owns the registry, deadline disposition and notification recovery. No READY transition follows from the Decision 3 selections alone.

4. **Approval, bounds and schema.** On 2026-12-04, the owner approved the JIP, SPEC, every bound, the exact file allowances and migration/snapshot paths, and the narrow §11 transaction timeout exception. Qualification remains required. A failed qualification blocks activation and follows the existing stop and review process. Under §7, any change to an approved bound, schema, exact path or other locked decision requires owner reapproval. The exact signing configuration and key custody require separate owner approval. Transport sequencer feasibility remains a qualification gate. The exact DB-verifiable registry authorization representation requires separate owner approval. The one-row FORCE RLS and transaction-authorization proofs remain qualification requirements. TICK-89 is installed. TICK-90 is Done with the accepted fenced race and no authority successor. The owner recorded the two-second application-work budget interpretation on 2026-12-04.

   - **Pending window.** Under Decision 4 approval dated 2026-12-04, use a 4,200-second (70-minute) minimum window for a pending head, measured from first authorized observation in DB time. After a lawful worker release, use the latest of the immutable first-observation deadline, the release DB timestamp plus 4,200 seconds, and any later certified not-before bound recorded by that governed release. Approved envelope: 3,600 seconds for the sixth retry base, up to 360 seconds of positive jitter (10%), up to 30 seconds of pre-claim snooze, 30 seconds shared acknowledgement latency, 30 seconds aggregate node clock skew, 30 seconds staging lag, 60 seconds whole-worker time before acknowledgement and 60 seconds margin. The sum is 4,200 seconds. TICK-72 certifies the acknowledgement, staging and skew caps below. TICK-76 proves the whole-worker budget and the configured jitter and snooze maxima. If any certified cap is higher, recalculate the window and obtain Decision 4 approval before activation. This bounds one scheduling interval, including the longest certified backoff. Repeated executions can still schedule after the observation or release interval, as TICK-90 accepts. TICK-72 qualifies acknowledgement and actual queue timing under the approved caps. TICK-76 qualifies the explicit retry-jitter cap and maximum pre-claim snooze. Preserve pending-head recovery only after the effective cutoff and claimed-head recovery only after the original lease expires. If qualification requires a larger envelope, propose the correspondingly longer window and obtain Decision 4 approval before activation.

   - **Whole-worker timing.** Decision 4 approved the 60-second allowance on 2026-12-04. Configure explicit AshOban trigger `timeout 50_000` in the approved TICK-76 trigger file. AshOban 0.10.3 defaults to `:infinity` and generates no override for it. Oban starts the timer after worker resolution and before perform, then cancels it after result normalization and before acknowledgement. Qualify 5 seconds from committed fetch to timer installation for launch and untimed setup, at most 50 seconds from timer installation through actual perform and normal cancellation or timeout signal, and at most 5 seconds of remaining runtime/exit observation before acknowledgement starts. Measure with monotonic spans on the configured worker and producer, including pre-handler and post-handler paths. If setup fails before a timer is installed, measure fetch commit to acknowledgement entry under the same overall bound. The timer alone does not enforce these margins. Prove timeout abort/rollback and that the qualified application-controlled phases meet the envelope, including a missing timer. Observe infrastructure-stall overruns separately. TICK-78 repeats these measurements with real claim, dispatch, recovery, database lock contention and detached-timeout acknowledgement. Measure confirmed commit/abort and lock release as separate endpoints. Record infrastructure overruns and verify acknowledgements wait for confirmed transaction end or remain unconfirmed. The separate acknowledgement budget starts at acknowledgement entry. Stop activation if the loaded paths cannot enforce the caps under the installed generated-worker profile. If a profile change is needed, return to the owner. [AshOban timeout generation](https://github.com/ash-project/ash_oban/blob/419b2c6cc0a0f7f5e6851af5cabba98a2a3ad09f/lib/transformers/define_schedulers.ex#L405-L423), [Oban executor ordering](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/queues/executor.ex#L69-L93).

   - **Database timeout exception.** On 2026-12-04, Decision 4 approved §11's static `SET LOCAL transaction_timeout = '1500ms'` behind the existing governed delivery and disposition transactions only. The exception applies only to transaction setup before acquiring governed locks. It is an application-work backstop. Require the same backend's zero session default at BEGIN, then arm 1,500 ms via the local assignment before locks, as verified in §11. Reading the GUC alone cannot qualify it. Commit and abort completion remain observed endpoints without a hard wall-clock cap. Keep normal tenant/RLS and authorization, lock and lifecycle operations in Ash. TICK-77 and the reconciler child use the approved OutboxEvent action path for the shared setup. TICK-78 qualifies rollback through the existing scoped worker tests. Any additional path needs exact approval. No app-wide Repo hook or deployment setting is proposed.

   - **Staging and skew endpoints.** TICK-72 measures the approved 30-second staging/progression allowance on the qualified topology. Start at the later of visibility of the committed retry or snooze schedule and the DB-time instant at which the actual stager's local clock first makes the persisted `scheduled_at` due. Record the available-state commit and finish at the next executing fetch commit, so queue progression before worker launch is included. Qualify the approved 30-second aggregate skew allowance using DB UTC samples bracketing both the acknowledging node's clock when it writes `scheduled_at` and the stager's clock at its eligibility predicate. Budget the maximum positive writer offset plus the magnitude of the maximum negative stager offset, including sampling uncertainty and qualified clock steps. Measure both normal and fallback staging. Basic uses node-local time for retry/snooze scheduling and the due predicate. Demonstrate the staging and skew caps independently. A failed or unbounded observation leaves the envelope unqualified. [Basic staging predicate](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L147-L164), [Basic retry and snooze scheduling](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L256-L292).

   - **Accepted race, TICK-90 (Done).** Use the independent framework acknowledgement and fenced outbox disposition in §16. The owner accepted false-positive recovery with a conservative cutoff, normal queue acknowledgement and worker suppression after committed recovery. No authority successor, shared schedule lock, acknowledgement-path renewal, queue-backed veto or new blocking edge is required.

   - **OTP bounds.** Under Decision 4 approval dated 2026-12-04, tick every 30 seconds with at most one active pass per deployment and one checked-out DB connection across the pass and any reply transaction. Reserve delivery capacity in the measured connection budget. A pass handles one tenant, scans at most 100 rows in two seconds and makes at most 20 deadline/disposition writes within its monotonic 10-second hard deadline. Ten sends is a ceiling. Admission and new send start close when 2.5 seconds remain. Reserve two seconds for transport and 0.5 seconds for handoff and cleanup. After admission closes, an accepted request may finish within the hard deadline. At the hard deadline stop waiting, cancel unsent work and keep admitted tokens without refund. Keep an accepted request in custody until a fenced reply or token retirement. An immediate reply uses a bounded transaction through the same connection coordinator if budget remains and the checkout is free. A reply at or after the hard deadline cannot start work for the expired pass. Defer observation to a later authorized bounded pass only while the same token and revision remain valid, or retire it as unconfirmed. A reply callback never opens a concurrent checkout or extends a pass. External I/O holds no checkout. Tokens expire after 15 DB-time seconds. Failed candidates count toward the limits and independent work gets a fair scan.
   - **Retry and acceptance bounds.** Under Decision 4 approval dated 2026-12-04, use at most three pass retries with a 15/30/60-second recovery prefix and jitter capped at 60 seconds. The 30-second regular tick may handle other eligible work and may revisit a failed item only after its durable retry not-before using the same budget. After a lost reply or token expiry, the authorized retirement transaction sets the next due time from its DB-time commit plus the next jittered stage delay. A final refusal applies the same rule at the fenced failure write when allowance remains. Unconfirmed due time stays ineligible, with actionable custody at exhaustion. Notification caps remain four alert and three escalation attempts including the first send. Restart preserves custody and due times.

   - **Transport boundary proposal.** The acceptance requirements are approved. The mechanism remains unqualified and subject to the feasibility gate. Recommend qualifying a fenced transport sequencer whose actual request-acceptance operation consumes the token exactly once as it starts the request. Use the DB transaction to reserve durable single-use custody and release its checkout before external I/O. Every registry/custody invalidation and actual start must serialize through the same sequencer, with fencing across nodes and restart. At actual acceptance require the original revision, current stage, unused token, time strictly before the original pass's send-start cutoff and a conservative DB-time bound still before token expiry. Starting the request and irrevocably consuming the token must be one acceptance operation ordered against invalidation. A second send operation after preflight fails Decision 4 feasibility. Reject if the DB-time bound or the original pass cutoff cannot be established after a handoff or restart. A pause after DB release triggers this same acceptance decision. A preflight result or queued command grants no send authority. A crash after reservation cannot reopen that token. An alternative is a transport ingress that itself participates in a shared transactional authority for request acceptance, token consumption and revocation. It needs a compatible recipient and explicit integration scope. The assigned work must demonstrate feasibility before the owner approves the selected mechanism's exact components and paths. Prove real acceptance with a controllable recipient for both stages, including pause after DB release with retirement, escalation, revocation, removal/re-registration or expiry winning, duplicate handoff, an admitted sender paused past its original pass's send-start cutoff even with a live token, and a reply at the hard pass boundary. Verify zero starts after invalidation, at most one start per token, and at most one DB checkout across reply and pass work with no checkout during external I/O. Keep activation blocked until the selected route meets these qualification gates and the owner approves its exact components and paths. Keep the 120-second claim lease and 60-second whole-worker allowance and 50-second generated timer.
   - **Registry design.** The reconciler child owns the registry schema, registration and revocation actions and integration proofs. It is the first consumer and must prove revocation and disposition in one transaction. No separate child is proposed. Place `Ticketing.Outbox.ReconcilerRegistration` in `Ticketing.Outbox` as a tenant-scoped AshPostgres resource in the outbox database, with one row per `org_id`, active status and monotonically increasing revision. Use org-first identity, FORCE RLS and transaction-local tenant context. Private governed `register` and `revoke` actions require an explicitly authorized owner-provisioning actor, explicit tenant and audit. Revocation retains the row and bumps its revision. Re-registration bumps the same revision. Private `registration_for_update` requires the authorized scoped reconciler system context and locks or compares the revision in the same DB transaction as the outbox write. Reject wrong or absent tenant and unauthorized roles by default. Use the dedicated governed `registration_for_pass` Ash read with the independent transaction authorization and one-row PostgreSQL policy in TEN-1-OUTBOX-REGISTRY-001. Keep capability, restricted audit and output controls. The migration path is approved. The exact DB-verifiable registry authorization representation requires separate owner approval. The one-row FORCE RLS and transaction-authorization proofs remain qualification requirements. No general cross-tenant read, public CRUD or scheduler-driven enumeration is proposed.
   - **Execution binding.** TICK-73 owns the representation and migration. Store the trusted Oban execution tuple as existing `claim_job_id`, approved `claim_job_attempt` and approved `claim_job_attempted_at_utc` with UTC microseconds. Bind it to the claim generation in the claim transaction. Basic persists node-clock `attempted_at` on fetch and checks it in acknowledgement. Force a same-row refetch with equal `attempted_at` and attempt number after a node clock step or under two node clocks. Include the Basic snooze/decrement and refetch path if the wrapper delegates snooze. Prove stale completion and other stale acknowledgements cannot change the newer execution's queue row, and carry the stale governed-write check into TICK-77/78. TICK-72 stops if the exact wrapper cannot disambiguate the executions. Return for owner approval of a certified equivalent, such as an owner-pending wrapper-minted, persisted execution token. This candidate is not selected and any additional storage or paths need approval. TICK-77 compares the exact tuple and generation, and TICK-78 verifies the final-error read and trusted evidence lookup use it. If qualification cannot distinguish executions reliably, stop and return for approval of a certified equivalent. Use the approved `last_error_retryable` on the same OutboxEvent to bind committed classification to that original execution. The existing `request_id` stays the governed correlation for valid events. No new job payload fields. [Basic fetch and acknowledgement](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L107-L143) · [Basic acknowledgement fence](https://github.com/oban-bg/oban/blob/v2.24.2/lib/oban/engines/basic.ex#L580-L585)

   - **Signing key custody proposal.** Only the wrapper insertion callback may ask the trusted signer to sign at fresh job binding. Verification is read-only and limited to the engine paths that validate framework evidence. Use separate private signing and verification-only access. The normal executor and detached `:DOWN` task both reach the wrapper through the same trusted Oban instance configuration and resolve the verifier from that runtime context, independent of enqueue process-local state. If the signer is unavailable, roll back enqueue. If verifier material is absent, invalid or unavailable, leave the acknowledgement unconfirmed within the existing bound. Do not guess correlation, read governed state on invalid input or fall back to an unsigned write. The owner provisions secret-manager references by variable name only, proposed `TICKETING_OUTBOX_JOB_SIGNING_KEY_REF` and `TICKETING_OUTBOX_JOB_VERIFY_KEYSET_REF`. No provisioned values enter this packet, jobs, logs or fixtures. The exact signing configuration and key custody require separate owner approval. Any new integration scope also requires owner approval. TICK-72 qualifies signer/verifier availability and access separation on both acknowledgement paths during its assigned work.
   - **Recovery boundary.** Preserve all exclusions on replay, replacement cycles, delivery-replay accounting, alternate deadline writers and non-owning terminal consumers. Notification admission, counter and token remain in scope. No new queue, public API or deployment file is proposed.

### Decision 4 approved exact allowances

The owner approved these exact allowances and timestamped paths on 2026-12-04. If generation produces different paths, return those exact paths for review before adding them.

- **TICK-72 engine and qualification:** `ticketing/lib/ticketing/outbox/sanitizing_oban_engine.ex`, `ticketing/priv/repo/migrations/20261204085000_install_oban_and_available_priority_index.exs`, `ticketing/config/config.exs`, `ticketing/config/runtime.exs`, `ticketing/config/test.exs`, `ticketing/test/ticketing/outbox/sanitizing_oban_engine_test.exs`, `ticketing/test/support/outbox/engine_evidence_fixture.ex`. Use the approved shared engine configuration in `config.exs`, guarded runtime activation in `runtime.exs`, and an isolated fixture configuration in `test.exs`. The stock Oban/index migration sorts before the TICK-73 resources migration. Storing ERR-1 records in the existing `oban_jobs.errors` array needs no engine migration or Ash snapshot. The approved pre-action correlation design uses existing `oban_jobs.meta` and adds signing authority to `insert_job/3` inside the approved engine module. Signing-key custody remains gated. TICK-75 would supply the private scoped context through its existing governed enqueue boundary. Qualify that boundary before use and return any required new path, storage or callback scope for Decision 4 approval. TICK-72 exposes a private evidence-reader callback in `Ticketing.Outbox.SanitizingObanEngine` and qualifies it with the isolated fixture. The approved engine and runtime paths also cover qualification of the private signer and shared verification configuration. Submit any additional signing paths and persistence for Decision 4 approval before implementation. TICK-78 wires the static authorized primary Ash implementation via the approved runtime configuration. The callback runs only after identity and reference validation. Invalid inputs may use only verified framework correlation and cannot invoke the governed callback.
- **TICK-73 execution binding and classification evidence:** `ticketing/lib/ticketing/outbox/outbox_event.ex`, `ticketing/priv/repo/migrations/20261204090000_tick73_outbox_resources.exs`, `ticketing/priv/resource_snapshots/repo/outbox_events/20261204090003.json`, `ticketing/priv/resource_snapshots/repo/outbox_dedupe_keys/20261204090001.json`, `ticketing/priv/resource_snapshots/repo/outbox_stream_cursors/20261204090002.json`. Use the approved binding and classification fields in the initial OutboxEvent migration/snapshot, not a separate engine table.
- **TICK-76/77/78 engine integration and tests:** shared `ticketing/lib/ticketing/outbox/outbox_event.ex` for the generated trigger, claim binding and the private primary Ash evidence action. Use the existing OutboxEvent path for the approved static transaction timeout setting in governed delivery and disposition only, before acquiring locks, under the Decision 4 exception approved 2026-12-04. Qualify it under §11. TICK-76 uses the approved `ticketing/lib/ticketing/outbox/delivery_backoff.ex` for the explicit recovery callback and shared policy. TICK-76 uses its approved generated-worker test path for the omitted-scheduler-name CI negative. Use the approved `ticketing/config/runtime.exs` for TICK-78's static evidence-reader binding to the TICK-72 callback. Use the approved `ticketing/test/ticketing/outbox/generated_delivery_worker_test.exs`, `ticketing/test/ticketing/outbox/delivery_claim_test.exs`, and `ticketing/test/ticketing/outbox/delivery_recovery_test.exs` respectively.
- **Reconciler child, registry schema and tests:** `ticketing/lib/ticketing/outbox/reconciler_registration.ex`, `ticketing/lib/ticketing/outbox.ex` for domain registration only, `ticketing/priv/repo/migrations/20261204091000_outbox_reconciler_registrations.exs`, `ticketing/priv/resource_snapshots/repo/outbox_reconciler_registrations/20261204091001.json`, `ticketing/test/ticketing/outbox/reconciler_registration_test.exs`. Add this as the fourth Ash resource, separate from TICK-73's three tables. Keep the dedicated governed read, registration/revocation actions and policy in the approved resource. The previous removal of `outbox.ex` for general reconciler wiring stands. The approval covers dedicated resource registration only.
- **Reconciler child, OTP, disposition and publication:** retain the approved ceiling `ticketing/lib/ticketing/outbox/reconciler.ex`, `ticketing/lib/ticketing/outbox/reconciler_driver.ex`, `ticketing/test/ticketing/outbox/reconciler_test.exs`, `ticketing/test/ticketing/outbox/reconciler_driver_test.exs` and conditional `ticketing/lib/ticketing/application.ex`, `ticketing/config/runtime.exs`, `ticketing/lib/ticketing/outbox/outbox_event.ex`. Registry/pass and alert publication proof stay in these boundaries. Keep the race proof within the approved test paths. Any additional transport scope needs authority and approved exact paths. This packet does not authorize it. TICK-79 keeps §23's documentation paths.

**Routine orchestrator check.** Reconcile each approved scope with the existing live Plane file allowance as part of implementation handoff. The predecessor [JIP](JIP-T0-02A_v0.2.1.md) §§5–6, 21–23 and [SPEC](../specs/SPEC-T0-02A_v0.1.0.md) §§8–10 provide scope and documentation paths. Return any required widening to decision 4.

### Changelog from v0.2.1

- Pin installed authority and retain merged TICK-71 as implementation evidence. Retain MAINT-02 and the PostgreSQL 18.7 proof gates.
- Record the shared queue exception, forced initial enqueue contention proof, canonical job storage and queue controls, and their resolution through the installed TICK-89 clauses and gates.
- Record the 2026-12-03 Decision 3 selections. Add bounded tenant reconciliation, first-observation deadlines and durable blocked-head notification. Defer replay and remove the alternate hold, replacement and terminal-consumer branches.
- Assign live worker and queue evidence to TICK-78 and all periodic disposition/publication to the reconciler child. Record the 2026-12-04 engine, OTP, registry and capability decisions. Pin installed TICK-89 authority. Record TICK-90's closed decision and required accepted-race fixture. Record Decision 4 owner approval and SPEC acceptance on 2026-12-04 after independent review r30 PASS at `bed8108ee3426e5a1cb38d74b2e1496aeafe9046`. Signing-key custody, transport sequencer feasibility and the orchestrator readiness gate remain required.
- Leave the predecessor byte-for-byte intact.

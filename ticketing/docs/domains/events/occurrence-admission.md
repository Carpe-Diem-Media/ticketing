# Occurrence admission policy and creation

> Nature and status: Derived implementation documentation. It describes merged code and does not define product semantics.
>
> Last verified main SHA: `30af968ec2c379267b6fe8794fb2ebf2cb3f294c`
>
> Governing JIP: [JIP-T0-02B v0.1.1](../../../../planning/jips/JIP-T0-02B_v0.1.1.md) with its [TICK-98](../../../../planning/jips/JIP-T0-02B-TICK-98.md), [TICK-123](../../../../planning/jips/JIP-T0-02B-TICK-123.md) and [TICK-100](../../../../planning/jips/JIP-T0-02B-TICK-100.md) supplements.
>
> Authority: EVT-2 3.1.1, EVT-1 3.0.0, IAM-1 4.2.0, TEN-1 2.1.0, LOCKS-1 3.0.0 and ERR-1 2.0.1, last changed at `a2dda0ec7872ba253934e7bb4a73074fe1be0fea`.

An organizer sets one admission policy per organization, then creates root Occurrences under an existing Event. Each successful create also stores one outbox event and its signed delivery job in the same transaction. No production code calls either entry point yet, and no worker delivers the job.

The [02B handoff](../../handoffs/JIP-T0-02B.md) records the PRs, CI runs and remaining work.

## Entry points and authorization

| Entry point | Operation | IAM capability |
| --- | --- | --- |
| `Ticketing.Events.set_occurrence_admission_policy/2` | `EVT-2.set_occurrence_admission_policy` | `evt.occurrence.admission_policy.manage` |
| `Ticketing.Events.create_occurrence/2` | `EVT-2.create_occurrence` | `evt.occurrence.create` |

Both accept a human `org_owner` or `org_admin` with active scope `org`. Each call repeats the full proof inside its own transaction, in this order:

1. An active Membership in the requested organization. Failure returns `ERR_NOT_FOUND`, so a caller cannot learn that another organization exists.
2. The User, then the Session. Failure returns `ERR_UNAUTHENTICATED / IAM_SESSION_EXPIRED`. The Session read compares expiry with PostgreSQL UTC `clock_timestamp()`. It rejects a Session that expired between transaction start and that check. The action does not check expiry again after waiting for the Event lock.
3. The active role assignment and the capability. Failure returns `ERR_FORBIDDEN`.

A call without an authenticated actor returns `ERR_UNAUTHENTICATED` before any read.

The underlying Ash actions are private. They require a reference that only the running entry point holds in its process, so a direct Ash call is forbidden even with a real organizer actor.

## Admission policy

[`OccurrenceAdmissionPolicy`](../../../lib/ticketing/events/occurrence_admission_policy.ex) has one row per organization, keyed by `org_id`. It holds `max_check_in_early_seconds` and `max_check_in_late_seconds` as exact non-negative integers. Zero is valid.

A policy starts absent. The first set inserts it, and each later set replaces both values in one upsert. There is no default row, delete action or terminal state, and a set emits no event. A replacement applies to later creates only. Stored Occurrence windows do not change.

Invalid values return `ERR_VALIDATION / EVT_ADMISSION_POLICY_INVALID` and leave the previous state unchanged.

## Occurrence shape and lifecycle

[`Occurrence`](../../../lib/ticketing/events/occurrence.ex) has primary key `(org_id, occurrence_id)`. The only implemented transition is absent to `scheduled`, with `version` and `lock_version` at 1. The status constraint lists later statuses, but no action moves to them.

This increment creates roots only. `depth_level` is 0, and database checks keep the parent and supersession columns null. `workshops_require_primary_access` must be true and `standalone_allowed` must be false. `capacity_max` accepts 1 to 200,000.

The checkout window is required and ordered when `reentry_policy` is `scan_out_required`. For other policies the action stores null checkout bounds.

The check-in window must satisfy all of these, compared in whole microseconds. Equality passes.

- It opens no later than it closes.
- It opens at most `max_check_in_early_seconds` before the start.
- It closes at most `max_check_in_late_seconds` after the end.

The database checks only that the window opens no later than it closes. The action compares it with the policy. The Event may have any status, and the create neither changes the Event nor compares its status. The code does not enforce an order between start and end or between the sales bounds.

## Create transaction

[`CreateOccurrence`](../../../lib/ticketing/events/actions/create_occurrence.ex) runs one outer `Ash.transact` in this order:

1. Prove and authorize the organizer.
2. Validate the input.
3. Read the Event without a lock. A missing or foreign Event returns `ERR_NOT_FOUND`, with or without a policy.
4. Read the policy once and check the window.
5. Register the event descriptor against the installed EVT-1 registry.
6. Start the time limit.
7. Lock the Event row with `FOR UPDATE`.
8. Count the Event's Occurrences in a separate statement.
9. Insert the Occurrence.
10. Enqueue the outbox event, then check the deadline once more before commit.

The Event lock serializes creates for one Event, so the count is exact. An Event holds at most 2,000 Occurrences. At the limit the create returns `ERR_PRECONDITION` and writes nothing.

[`OccurrenceCreateTransaction`](../../../lib/ticketing/events/occurrence_create_transaction.ex) contains the only direct Repo access in this path, which JIP §7 approves. It requires Read Committed isolation and a zero `transaction_timeout`, then runs `SET LOCAL transaction_timeout = '1500ms'`. The action also checks a 1,500 ms deadline between steps. PostgreSQL disables the timer before it flushes the commit, so the limit does not cover that flush.

### Repeated calls

The action generates a new UUIDv7 for every call. Two identical calls create two Occurrences and two events. There is no idempotency key, implicit replay or automatic retry.

## Atomic effects

A successful create commits five effects together:

1. The Occurrence row.
2. The dedupe reservation for `[org_id, occurrence_id, version]`, active for 45 days.
3. The stream cursor for `[org_id, event_id]`, inserted or advanced by one.
4. The `OutboxEvent`, in state `pending`.
5. The initial Oban job, with its signed binding.

The [descriptor](../../../lib/ticketing/events/occurrence_created_descriptor.ex) fixes event type `ticketing.occurrence.created.v1`, topic `ticketing.occurrence` and source `urn:ticketing:evt-2`. The payload holds `occurrence_id`, `event_id`, `starts_at_utc`, `timezone` and `version`.

Any failure before commit rolls back all five. An existing cursor returns to its previous sequence.

## Failure results

| Cause | Result |
| --- | --- |
| No admission policy | `ERR_PRECONDITION / EVT_ADMISSION_POLICY_MISSING` |
| Check-in window outside the policy | `ERR_VALIDATION / EVT_CHECK_IN_WINDOW_OUT_OF_POLICY` |
| Other invalid input | `ERR_VALIDATION` |
| Deadlock or serialization failure | `ERR_CONFLICT / LOCKS_DEADLOCK_OR_SERIALIZATION` |
| Unique violation outside enqueue | `ERR_CONFLICT / LOCKS_UNIQUE_VIOLATION` |
| Active dedupe reservation | `ERR_CONFLICT / EVT_IDEMPOTENCY_REPLAY` |
| Passed deadline, transaction timeout from the create's own timer, or lock timeout | `ERR_TIMEOUT` |
| RLS denial outside enqueue | `ERR_NOT_FOUND` |
| Canceled query, lost connection, lost commit reply or other unclassified error | `ERR_INTERNAL` |

PostgreSQL reports `57014` for both a statement timeout and an external cancellation. That code does not prove a timeout, so the create returns `ERR_INTERNAL` for both, as the TICK-123 supplement requires.

**Callers must not retry an unkeyed `create_occurrence` after an uncertain commit.** A lost commit reply can return `ERR_INTERNAL` even when all five effects committed. Retrying can create a second Occurrence and a second event.

The action attaches verified Event and Occurrence IDs to the final debug message as Logger metadata and to the span if an Ash tracer is configured. Production logs at `info`, and the default formatter prints only `request_id` from the metadata. Printing both IDs requires debug logging and a formatter or handler that emits `event_id` and `occurrence_id`. The IDs can help locate a row, but they do not prove the transaction committed. Public errors and metrics omit them.

## Tenant isolation and database enforcement

`occurrence_admission_policies` and `occurrences` both have `ENABLE` and `FORCE ROW LEVEL SECURITY`. Their `tenant_context_isolation` policy compares `org_id` with the transaction-local `app.current_org_id` in `USING` and `WITH CHECK`. Without a tenant, reads return no rows. The runtime role owns neither table and cannot bypass RLS.

`occurrences_event_fkey` references `events` by `(org_id, event_id)` without a cascade. An Occurrence therefore cannot reference another organization's Event, and an Event with Occurrences cannot be deleted. The Occurrence primary key is its only unique constraint.

The [policy migration](../../../priv/repo/migrations/20261204100000_occurrence_admission_policies.exs) and [Occurrence migration](../../../priv/repo/migrations/20261204100100_occurrences.exs) add these tables without seed or backfill rows.

## Proof

The tests use committed transactions, separate PostgreSQL connections and the constrained runtime role. The [outbox tests](../../../test/ticketing/events/occurrence_outbox_test.exs) compare all five effects from an independent connection after each failure. T numbers refer to section 6 of the TICK-100 supplement.

| Behavior | Evidence |
| --- | --- |
| Policy values, replacement, concurrent sets, denials, RLS and rollback | [`occurrence_admission_policy_test.exs`](../../../test/ticketing/events/occurrence_admission_policy_test.exs) |
| Root creation, field sources, window equality and repeats | [`occurrence_test.exs`](../../../test/ticketing/events/occurrence_test.exs), "creation", "admission window" and "input" |
| Hidden Events, denied identities, Session expiry before the liveness read and direct action calls | `occurrence_test.exs`, "concealment and authorization" |
| Forced RLS, composite foreign key and row checks | `occurrence_test.exs`, "database enforcement" |
| Two contenders at 1,999 Occurrences, one commit and one `ERR_PRECONDITION` | `occurrence_test.exs`, "the per-Event limit" |
| Five effects invisible before commit and exact after it | `occurrence_outbox_test.exs`, "a committed create" |
| Event lock, count and insert waits, and a real deadlock | T1 to T5 |
| Conflicts in every enqueue write, a stalled enqueue and dedupe replay | T18 |
| Real `statement_timeout` and `pg_cancel_backend` on the Event lock | T9 |
| The same two cancellations during the enqueue cursor write | "a real statement timeout during an enqueue write is internal" and "a real external cancellation during an enqueue write is internal" |
| An older job for the same event | "a conflict-only insertion rolls back the create and keeps the older job" |
| Commit timeout, withheld commit error, lost commit reply and late deadline | T10 to T13 |
| Event lock hold below 2,000 ms and pool recovery | T24 |

T12 withholds the reply after PostgreSQL commits. The caller receives `ERR_INTERNAL`, one insert has run, and all five effects are visible. T11 withholds a commit error instead and also returns `ERR_INTERNAL`, but no effect exists.

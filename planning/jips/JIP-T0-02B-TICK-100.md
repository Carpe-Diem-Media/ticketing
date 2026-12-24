# JIP-T0-02B supplemental amendment, TICK-100 transaction errors

State: DRAFT. This text grants no approval, readiness, implementation or merge authority.
Supplements: [JIP-T0-02B v0.1.1](JIP-T0-02B_v0.1.1.md), the [TICK-98 order amendment](JIP-T0-02B-TICK-98.md) and the [TICK-123 supplement](JIP-T0-02B-TICK-123.md). All three stay byte-identical. Section 8 lists the text this supplement proposes to replace.
Parent: TICK-97. Ticket: TICK-100, in Backlog.
Prepared: 2026-12-24.

## 1. Decision requested

TICK-123 D3 left five points for this re-Grill. The proposed answer is one change in `create_occurrence.ex`: a producer error scope that keeps the first typed Repo error raised outside enqueue and otherwise translates the producer's Ash error by ERR-1 `mappings.ash_3`. `outbox.ex` does not change. This supplement asks for approval of:

- **P1.** The producer scope sits inside `Outbox.with_enqueue_errors/1` and around the whole outer `Ash.transact`, commit included.
- **P2.** The error table in section 4, including `23505` as `ERR_CONFLICT / LOCKS_UNIQUE_VIOLATION`, and the ERR-1 Ash translation that applies when no stronger evidence exists. A genuine Ash `Invalid` is `ERR_VALIDATION`.
- **P3.** `ERR_TIMEOUT` only when the transaction provably cannot commit. A missing reply is always `ERR_INTERNAL`.
- **P4.** A final work-deadline check before `COMMIT`, with the 2,000 ms lock hold proved by measurement.

The five D3 points:

| D3 point | Answer |
| --- | --- |
| 1. Wrap the whole transaction | Accepted. See P1 |
| 2. Read enqueue failures from the wrapper | Accepted. The producer never inspects enqueue's Ash error |
| 3. Provisional event, lost commit reply | Accepted. `ERR_INTERNAL`, no retry |
| 4. Tagged producer failures | Accepted, with two additions. The scope stores the failure and rebuilds the tag after `Ash.transact`, because a nested Ash action can wrap the original tag. It also translates an untagged Ash error from producer work, so that error no longer becomes `ERR_INTERNAL` by default |
| 5. Database errors outside enqueue | Decided by P2 and P3, without another `outbox.ex` change |

## 2. Baseline

| Item | Value |
| --- | --- |
| GitHub `main` | `e2149465802740486f7b6daa156b7dcda0f7a681`, merge of PR #102 |
| TICK-98 | Merged by PR #102, final head `46a53544aa31e08eff6f1e160c2fb4943754d1ef` |
| `ticketing/lib/ticketing/outbox.ex` | Blob `a6b316ff320538c33a58925c10d2781d1048333c` |
| Main CI | Push run 51588683848 succeeded at that SHA on PostgreSQL 18.7: 428 application tests and 26 partitioned database tests passed. Dialyzer reported 0 errors and 0 skipped |
| 02B v0.1.1 SHA-256 | `184e0686a09014ef824d68b3c6e60533a57cf89743ed5a446d6583c605f38391` |
| TICK-98 order amendment SHA-256 | `a5a609c0d16805f966431737c05b520df3020745f128af6eadf33b2ead7e8581` |
| TICK-123 supplement SHA-256 | `1847e343c226d6d6e0a2bbcc5c666f497dc45195a7b12be18f81685cb66c511f` |
| Authority | CANON-1 2.0.23, last authority commit `a2dda0ec7872ba253934e7bb4a73074fe1be0fea`. ROADMAP and the active T0 tracer have not changed since that commit |
| EVT-2 3.1.1 contract SHA-256 | `5ecc3c5eb56a3fc0f0071a5d63b4ab954c9e01c2c8b316aafd3f3cd2d371b7af` |
| LOCKS-1 3.0.0 contract SHA-256 | `a3d4274f20931d2f11b7bea80937e7c2fd4ff96fb413344a7db1a4235e31ecb2` |
| ERR-1 2.0.1 contract SHA-256 | `20354a92f5bb46cf94a0c12adb115614e01d922a5cbc288cd1b72ceaf9f971a5` |
| TEN-1 2.1.0 contract SHA-256 | `1f1c9a0f69b79262d95c680999c101a3b07b3926e1f1237bc69d0af54578c5d6` |
| Locked stack | ash 3.42.1, ash_postgres 2.16.0, ecto and ecto_sql 3.15.0, postgrex 0.23.1, db_connection 2.10.3, telemetry 1.4.3 |
| Database baseline | PostgreSQL 18.7 |

The merged `outbox.ex` blob is the one sections 3 to 5 were written against. The author compared those sections with it again.

The orchestrator reported these Plane facts on 2026-12-24. The author had no Plane access and did not check them.

- TICK-76, TICK-96, TICK-98 and TICK-99 are Done. TICK-98 closed under comment `9de86a45`.
- TICK-100 is in Backlog. Its four dependencies are complete and this re-Grill is pending.
- Comments `8ba15137` and `de5e27a4` record delegated technical approval of the TICK-98 and TICK-123 supplements. They are Plane comment IDs, not git objects. The merged supplement files still say DRAFT. Neither comment approves this supplement.

### Technology and references, refreshed 2026-12-24

| Item | Finding | Decision |
| --- | --- | --- |
| ash, ash_postgres, ecto, ecto_sql, postgrex, db_connection, telemetry | Each locked version is the latest stable Hex release and is not retired | Keep |
| oban 2.24.2 | 2.24.3 is available. 02A pins 2.24.2 | DEFER, as the TICK-98 amendment records |
| PostgreSQL 18.7 | Current minor release of 18. 19.0 is also stable | Keep 18.7. A major upgrade is separate work |
| Ash capabilities | `Ash.transact`, `lock(:for_update)` and governed actions cover this change. No Ash feature found here keeps the SQLSTATE of a failed write | ADOPT the existing stack. No new extension |
| Store Blueprint, `main` at `221daa06adeec714d60a2b397dd06c8c915b63f1` | `variant_signature.ex` and `inventory_reservations.ex` match the typed `unique_violation` code, then return Store errors for rules on their own columns | REFERENCE_ONLY. Typed matching agrees with P2. The Store error codes do not apply |
| LiveFrames | No UI | NOT_APPLICABLE |

## 3. Evidence

S1 to S8 come from reading the merged code, the locked dependencies and the PostgreSQL 18.7 source. The author ran no database, test or probe.

**S1. The wrapper cannot classify producer errors.** In the merged `outbox.ex`, its slot records only while `enqueue/4` runs. Any other database error leaves the slot empty and becomes `ERR_INTERNAL`. An exact top-level `UnknownError` holding `{:outbox_producer, reason}` passes through.

**S2. `BEGIN` and `COMMIT` are visible.** Ecto passes its query logger to `DBConnection.transaction`. `DBConnection` logs begin, commit and rollback through it in the calling process. A failed commit is logged with the query text `commit`, then raised. A rollback is logged with the query text `rollback`.

**S3. Rollback can add a second error.** After a producer failure, a broken `ROLLBACK` logs another error. `DBConnection` keeps the original reason if that error is a connection error, and raises it if it is a `Postgrex.Error`. Either could hide a validation failure if the scope treated it as evidence.

**S4. A received `25P04` precedes the commit record.** In PostgreSQL 18.7 `CommitTransaction` runs deferred triggers, then holds interrupts, disables the transaction timer, and only then calls `RecordTransactionCommit` (`xact.c` lines 2358, 2372 and 2381). `ProcessInterrupts` ignores a pending timeout once the setting is zero (`postgres.c` line 3495). `SET LOCAL` reverts before interrupts resume (`xact.c` lines 2482 and 2522). With a zero default, a `25P04` therefore means the transaction did not commit. With a nonzero default, that proof fails.

**S5. The timer does not cover the commit flush.** The same lines show that no server timer runs during `RecordTransactionCommit`. The 500 ms between the two budgets is a margin, and nothing enforces it.

**S6. `SET LOCAL` starts the timer only if none is running.** `assign_transaction_timeout` leaves an active timer alone. This is the second reason for the zero-default check in 02B §7.

**S7. The Event lock cannot raise `55P03` through `NOWAIT`.** AshPostgres renders `lock(:for_update)` as `FOR UPDATE OF`. `NOWAIT` and `SKIP LOCKED` are separate options.

**S8. AshPostgres returns several database failures as Ash errors.** In `data_layer.ex` 2.16.0:

- A unique, check or foreign key violation that matches a constraint on the changeset becomes `InvalidAttribute`, class `Invalid` (`constraints_to_errors`, from line 3958). An unmatched one becomes `Ecto.ConstraintError`, which Ash wraps as class `Unknown`.
- `22021` and a parameter encoding failure become `Invalid` errors (lines 3736 and 3778).
- `55P03` becomes `Ash.Error.Invalid.Unavailable`, also class `Invalid` (line 3633).

The Ash class alone therefore cannot separate a `23505` or `55P03` from a validation failure. `Ash.transact` returns `Ash.Error.to_ash_error(error)`, which can be a leaf or a class container.

**What TICK-98 already proves.** Its merged tests in `enqueue_test.exs` pass on 18.7. E7 covers a received `25P04` during an enqueue write, E8 a real lock timeout, and E10 a dropped `COMMIT` reply with all five effects committed. They use a test-only producer. They do not cover the Occurrence producer, or a `25P04` returned as the reply to `COMMIT`.

## 4. Decisions

### P1. Producer scope (IMPLEMENTATION_LOCKED, proposed)

```text
Outbox.with_enqueue_errors(fn ->
  with_producer_errors(fn ->
    Ash.transact([Occurrence, outbox resources], create_in_transaction, tenant: org_id)
  end)
end)
```

**Scope.** It is one process-dictionary entry under a key private to `create_occurrence.ex`, holding a mode and one slot. The slot is in one of three states:

- Empty.
- A canonical result, held as a fixed `%{code, subcode}` map. It comes from a P2 typed row that names a specific code, or from a failure the producer decided. The first one wins and nothing replaces it.
- `:unclassified`, for a query error with no such row. A canonical result may replace it. It never replaces a canonical result, and it never decides the outcome while an Ash error is available to translate.

The slot never holds SQLSTATE, SQL, parameters, message text, constraint names or a stacktrace.

**Handler.** One static function under its own identifier listens to `[:ticketing, :repo, :query]`.

- It records only in the owning process, only for `Ticketing.Repo` and only for an error result.
- It ignores the query text `rollback`, which removes the S3 noise.
- It returns normally for every event shape and adds no logging.
- It never touches the enqueue slot, so TICK-98 E12 still holds.

**Modes.**

| Mode | Entered | Effect |
| --- | --- | --- |
| `:open` | Before `BEGIN` | Records. A `25P04` is `:unclassified` |
| `:armed` | After the 02B §7 helper confirms Read Committed and a zero default, and `SET LOCAL` succeeds | Records. A `25P04` becomes `ERR_TIMEOUT` |
| `:enqueue` | Just before `Outbox.enqueue/4` | Records nothing |

Only a returned `{:ok, event}` changes `:enqueue` back to `:armed`. After a failed enqueue the producer scope stays silent, so it cannot relabel that failure, even if enqueue has lost its own handler.

**Producer failures.** Every failure the producer decides goes through one function. It writes the slot, then returns the D3 tagged error from the callback.

**Result.** The scope rescues `Postgrex.Error`, `DBConnection.ConnectionError` and exceptions that `Ash.Error.ash_error?/1` recognizes. After `Ash.transact` returns or raises, it applies the first matching row:

| Mode and producer slot | Transaction result | Scope returns |
| --- | --- | --- |
| Any mode, canonical result or `:unclassified` | `{:ok, _}` | The tag with `ERR_INTERNAL`. A confirmed commit contradicts the failure, so neither is claimed |
| Any mode, empty | `{:ok, occurrence}` | Unchanged |
| Any mode, canonical result | Error or rescued exception | A new top-level tag holding the slot value |
| `:enqueue`, no canonical result | Error or rescued exception | An untagged error. The wrapper uses its own slot, or `ERR_INTERNAL` if that is empty. The scope does not translate an enqueue error |
| `:open` or `:armed`, empty or `:unclassified` | Error or rescued exception | A new top-level tag holding the P2 Ash translation |

The scope never searches a nested Ash error for the tag. The outer wrapper checks its own slot first, so an enqueue failure takes precedence. Other exceptions continue to the caller, as in D3.

**Cleanup and handler loss.** An `after` block removes the scope on return, raise, throw and exit. The static handler stays attached.

- If the handler is missing and cannot be attached before `BEGIN`, the action returns `ERR_INTERNAL` without opening a transaction.
- If it is lost later, a confirmed commit is still a success, because the producer discards no query error itself.
- If it is lost later and the transaction fails, the result table above still applies unchanged. A canonical result already in the slot comes first. Without one, outside `:enqueue`, the whole P2 translation applies, so an Ash `Invalid` with no leaf override or `Forbidden` error is `ERR_VALIDATION` and an unknown error is `ERR_INTERNAL`. Lost telemetry does not override ERR-1 `mappings.ash_3`. The scope does not infer a `23505` or `55P03` that the handler did not record, even though S8 shows that either can arrive as `Invalid`.

### P2. Error table (CONTRACT_LOCKED codes, IMPLEMENTATION_LOCKED recognition, proposed)

This covers every Repo call from `BEGIN` through `COMMIT` except those inside `Outbox.enqueue/4`. That includes the tenant setting, identity reads, Event check, policy read, timer helper, Event lock, count and Occurrence insert.

| Typed evidence | Result | Reason |
| --- | --- | --- |
| `40P01`, `40001` | `ERR_CONFLICT / LOCKS_DEADLOCK_OR_SERIALIZATION` | LOCKS-1 `deadlock_policy` |
| `23505` | `ERR_CONFLICT / LOCKS_UNIQUE_VIOLATION` | LOCKS-1 `error_mapping.unique_violation` and `lock_primitives.preferred[db_unique_constraint]`. ERR-1 registers the subcode |
| `25P04` in `:armed` | `ERR_TIMEOUT` | S4 and P3 |
| `55P03` | `ERR_TIMEOUT` | Only a lock timeout can raise it, given S7. If any producer SQL can raise it another way, stop |
| `42501` | `ERR_NOT_FOUND`, no subcode | TEN-1-HIDE-001. See below |
| `57014` | `:unclassified` | Its cause is ambiguous, as in TICK-123 D2. Ash reports it as `Unknown`, so the result is `ERR_INTERNAL` |
| Any other error, including `25P04` in `:open`, pool checkout failure and connection loss | `:unclassified` | The Ash translation below decides. With no known Ash class it gives `ERR_INTERNAL` |

**`23505`.** This row applies to a typed `23505` outside enqueue. The Occurrence insert is the only producer write, and its org-first primary key is the only unique constraint in 02B §6. A collision can therefore come only from a generated UUID in the same tenant, and it reveals nothing about another tenant. The result names no constraint or ID. The action does not retry. A later deliberate call allocates a new ID. A `23505` inside enqueue stays `ERR_INTERNAL` under the approved wrapper, and an active dedupe reservation stays `ERR_CONFLICT / EVT_IDEMPOTENCY_REPLAY`.

**Event check order.** 02B §6 resolves the policy after the membership, session, capability and Event checks. The producer therefore reads the Event by `(org_id, event_id)`, without a lock, before it reads the policy. A missing, foreign or RLS-hidden Event returns no row and gives `ERR_NOT_FOUND` with no subcode. This holds even when the organization has no policy, so `EVT_ADMISSION_POLICY_MISSING` is returned only after the Event is found. The later lock read checks the Event again. If it returns no row, the result is the same `ERR_NOT_FOUND`, before the count.

**`42501` concealment.** A `42501` can mean RLS denial or a missing grant. The typed code does not separate them, and TEN-1-HIDE-001 requires `ERR_NOT_FOUND` for the first. The producer returns that code for both, with no subcode and nothing that names the cause. The tenant setting and the inserted `org_id` come from the same verified value, so neither cause is expected at runtime.

**Governed failures.** The producer classifies these itself and uses 02B §8 unchanged: membership, session, role, input, policy, window and cap results.

**Ash error translation (CONTRACT_LOCKED).** ERR-1 2.0.1 `mappings.ash_3` governs any producer Ash error that has no canonical result in the slot. It covers every producer read and write outside enqueue. The scope:

1. Normalizes the returned or rescued value to an Ash class container with `Ash.Error.to_error_class/1`.
2. Inspects the container and every nested `errors` entry, at any depth. The container class alone is not enough.
3. Applies the first matching row:

| Order | Found in the container or any nested error | Result |
| --- | --- | --- |
| 1 | `Ash.Error.Query.NotFound` | `ERR_NOT_FOUND`, no subcode |
| 2 | `Ash.Error.Invalid.Timeout` | `ERR_TIMEOUT`, no subcode |
| 3 | `Ash.Error.Invalid.TenantRequired` | `ERR_FORBIDDEN / TEN_TENANT_CONTEXT_MISSING`, internal only |
| 4 | Class `Forbidden` | `ERR_FORBIDDEN` |
| 5 | Class `Invalid` | `ERR_VALIDATION` |
| 6 | Anything else, including `Framework` and `Unknown` | `ERR_INTERNAL` |

ERR-1 requires each of these results. Its algorithm derives the more specific code from nested errors, so the leaf overrides come before the classes. `Forbidden` comes before `Invalid` under its aggregate rules. ERR-1 does not rank two different leaf overrides found together, so this draft uses the order in which `translation_algorithm` lists them. Putting `NotFound` first also agrees with TEN-1 concealment.

- **Overall precedence.** A canonical slot result comes first. It holds the typed database codes and the governed domain results, such as `23505`, `55P03`, `42501` and the session failures. The translation comes next, and `ERR_INTERNAL` is the last row.
- **Data-layer validation.** Row 5 includes an `Invalid` that AshPostgres builds after the producer's own checks passed, such as a check violation declared on the resource. The query event for it leaves the slot `:unclassified`, which does not stop the translation. An undeclared constraint arrives as `Unknown` and gives `ERR_INTERNAL`.
- **Concealment.** The producer proves membership and tenant before the insert and records those failures itself, so rows 3 and 4 do not report a tenant mismatch. A tenant-scoped HTTP boundary must still apply ERR-1 `tenant_hidden_http_boundary`, which turns row 3 into a uniform `ERR_NOT_FOUND`. This increment adds no HTTP boundary.
- **Timeout leaf.** The producer sets no Ash timeout, so row 2 is not expected. Such an error ends the callback before `COMMIT`, which satisfies P3. Adding an Ash timeout needs a re-Grill.
- **Sanitizing.** The scope matches modules and classes only. It returns the code and subcode, and drops messages, fields, values, constraint names and the nested errors.

**Enqueue atoms at the action boundary.** These follow 02B §8:

| Wrapper result | Action result |
| --- | --- |
| `:EVT_CONTEXT_MISSING` | `ERR_BAD_REQUEST / EVT_CONTEXT_MISSING` |
| `:EVT_INVALID_TYPE` | `ERR_VALIDATION / EVT_INVALID_TYPE` |
| `:EVT_IDEMPOTENCY_REPLAY` | `ERR_CONFLICT / EVT_IDEMPOTENCY_REPLAY` |
| `:ERR_NOT_FOUND`, `:ERR_VALIDATION` | Same code, no subcode |
| Any other atom | `ERR_INTERNAL` |

**EVT-2 check.** `create_occurrence.errors` lists only `ERR_PRECONDITION` and `ERR_VALIDATION`. This draft reads the EVT-2 `errors` lists as non-exhaustive. The installed contracts support that reading:

| EVT-2 action | Listed | Also required elsewhere |
| --- | --- | --- |
| `create_occurrence` | `ERR_PRECONDITION`, `ERR_VALIDATION` | IAM-1 gates it with `evt.occurrence.create`, and a role failure is `ERR_FORBIDDEN` |
| `create_event` | `ERR_NOT_FOUND`, `ERR_VALIDATION`, `ERR_CONFLICT` | IAM-1 gates it with `evt.event.create`, and a role failure is `ERR_FORBIDDEN` |
| `set_occurrence_admission_policy` | `ERR_FORBIDDEN`, `ERR_VALIDATION` | IAM-1 requires `ERR_UNAUTHENTICATED` for an invalid Session. TEN-1 requires `ERR_NOT_FOUND` for a tenant mismatch |
| `open_occurrence_sales` | `ERR_FORBIDDEN`, `ERR_NOT_FOUND`, `ERR_PRECONDITION` | The same IAM-1 Session rule |

An exhaustive reading would make EVT-2 contradict IAM-1 and TEN-1 on these actions. No text found in EVT-2, ERR-1, CS-0 or LINT-0 calls the lists exhaustive. The gate `EVT2_T0_SETUP_ACTION_ERROR_CODES` compares the contract JSON and runs authority tests. It does not check runtime results. The merged policy setter already returns codes outside its list, and 02B §8 does the same for this action. The supplement adds no EVT-2 code. If the reviewer reads the lists as exhaustive, that is an `AUTHORITY_GAP` against 02B §8 as well, and the ticket stops.

### P3. Which outcomes are confirmed (IMPLEMENTATION_LOCKED, proposed)

| What the caller received | Outcome | Result |
| --- | --- | --- |
| Error on `BEGIN` | No work ran | Section P2 |
| Typed server error on a statement | The transaction cannot commit | Section P2 |
| Work deadline passed, `COMMIT` not sent | Cannot commit | `ERR_TIMEOUT` |
| Typed `25P04` as the reply to `COMMIT`, in `:armed` | Did not commit, by S4 | `ERR_TIMEOUT` |
| `COMMIT` acknowledged | Committed | Success |
| `COMMIT` sent, no reply or connection lost | Unknown | `ERR_INTERNAL` |
| Connection lost earlier without a typed error | No confirmed cause | `ERR_INTERNAL` |
| Ash error that ended the callback, `COMMIT` not sent | Cannot commit | P2 translation |

Elapsed time never turns a missing reply into `ERR_TIMEOUT`, even after 1,500 ms.

The action makes no automatic retry in any row. ERR-1 marks `ERR_TIMEOUT` as always retryable, so it must appear only where commit is ruled out. ERR-1 also marks `ERR_INTERNAL` as conditionally retryable. For this unkeyed action EVT-2 `repeat_semantics` applies, and callers must not retry it after an uncertain commit.

### P4. Deadline and lock hold (IMPLEMENTATION_LOCKED, proposed)

1. Finish authorization and static validation, then the unlocked Event check, then the policy read and window checks.
2. Check isolation and the zero timeout default.
3. Start the monotonic 1,500 ms deadline, then send `SET LOCAL transaction_timeout = '1500ms'`.
4. Lock the Event, count, insert and enqueue. Check the deadline before each of these steps.
5. Check the deadline once more after the create returns, as the last step before the callback ends and `COMMIT` is sent.

An expired check records `ERR_TIMEOUT` and rolls back. SQL stays within the approved 02B §7 limit of two setting reads and one `SET LOCAL`.

The budget runs from before the lock request, so waiting for the lock uses it up. Two limits remain:

- The 2,000 ms hold needs measurement because of S5. Qualification stops if any run exceeds it.
- Neither budget limits how long the caller waits for a missing reply. The driver's own checkout timeout governs that. This draft changes no client timeout.

### Rejected alternatives

- Extending the enqueue slot to the whole transaction changes `outbox.ex` and the approved E12 result.
- Parsing the driver header, as the TICK-99 setter does, relies on an owner clarification limited to that ticket.
- Mapping Ash error classes without the typed slot loses the SQLSTATE and mislabels `23505`.
- Returning `ERR_INTERNAL` for every unexplained `Invalid` contradicts ERR-1 `mappings.ash_3`.

## 5. Scope and paths

Every path is already in the 02B-2 row of §27. No path is added.

| Path | On `main` | Role here |
| --- | --- | --- |
| `ticketing/lib/ticketing/events/actions/create_occurrence.ex` | Absent | Scope, handler, error table, Ash translation, result mapping, deadline checks |
| `ticketing/lib/ticketing/events/occurrence_create_transaction.ex` | Absent | The approved timer helper only |
| `ticketing/test/ticketing/events/occurrence_test.exs` | Absent | Governed failure tests |
| `ticketing/test/ticketing/events/occurrence_outbox_test.exs` | Absent | Transaction tests and their fixtures |

The rest of the §27 allowance is unchanged by this supplement:

- `ticketing/lib/ticketing/events.ex`, exists
- `ticketing/lib/ticketing/events/event.ex`, exists
- `ticketing/lib/ticketing/events/occurrence_admission_policy.ex`, exists
- `ticketing/lib/ticketing/events/occurrence.ex`, absent
- `ticketing/lib/ticketing/events/occurrence_created_descriptor.ex`, absent
- `ticketing/lib/ticketing/identity/authorization.ex`, exists
- `ticketing/lib/ticketing/identity/checks/can_create_occurrence.ex`, absent
- `ticketing/priv/repo/migrations/20261204100100_occurrences.exs`, absent
- `ticketing/priv/resource_snapshots/repo/occurrences/20261204100101.json`, absent

`outbox.ex` and `enqueue_test.exs` are outside the allowance. The TICK-98 test helpers are private to `enqueue_test.exs`, so TICK-100 must write its own in `occurrence_outbox_test.exs`.

Ash actions, AshPostgres, policies, tenancy, RLS and transaction ownership stay as 02B §§5 to 7 define them. There is no new dependency, setting, event, error code, savepoint or persistence path. Store Blueprint stays `REFERENCE_ONLY` and LiveFrames is `NOT_APPLICABLE`.

Documentation Impact: CREATE this supplement if approved. `ticketing/docs/` is UNAFFECTED until 02B-3.

## 6. Acceptance tests

Run on PostgreSQL 18.7 with the constrained runtime role, the real TICK-76 trigger and committed connections. Seed earlier Occurrence, dedupe, cursor, event and job rows. After each failure, compare those rows and the five effects from an independent connection. The five effects are the Occurrence, dedupe reservation, cursor change, OutboxEvent and job. Test-owned triggers and lock-holding sessions create the faults.

| ID | Test | Required result |
| --- | --- | --- |
| T1 | Event lock: another session holds the Event row past 1,500 ms | Typed `25P04`, `ERR_TIMEOUT`, no effects |
| T2 | Event lock: the same contention with a shorter `lock_timeout` set by the test | Typed `55P03`, `ERR_TIMEOUT`, no effects |
| T3 | Count: another session holds `ACCESS EXCLUSIVE` on `occurrences` past the budget | `25P04` on the count, `ERR_TIMEOUT`, no effects |
| T4 | Insert: another session holds `SHARE` on `occurrences`, so the count passes and the insert waits | `25P04` on the insert, `ERR_TIMEOUT`, no effects |
| T5 | Insert: a real two-session deadlock with the producer as victim | Deadlock conflict, no effects, the peer commits |
| T6 | Insert: `40001` raised by a trigger, since Read Committed gives no natural case | Serialization conflict, no effects |
| T7 | Insert: a trigger replaces the new ID with a seeded same-tenant ID, causing a real `23505` | `ERR_CONFLICT / LOCKS_UNIQUE_VIOLATION`, one attempt, seeded row unchanged. The same ID in another tenant causes no conflict |
| T8 | A `23505` inside an enqueue write | `ERR_INTERNAL`, not `LOCKS_UNIQUE_VIOLATION` |
| T9 | Real `statement_timeout` and real `pg_cancel_backend` on a producer statement | `ERR_INTERNAL` for both, no effects |
| T10 | `COMMIT` timeout: a deferred constraint trigger sleeps past the budget | Typed `25P04` as the `COMMIT` reply, `ERR_TIMEOUT`, no effects |
| T11 | The T10 timeout with the server's error message withheld from the client | `ERR_INTERNAL`, no effects |
| T12 | The database commits and the reply is dropped | `ERR_INTERNAL`, no retry, all five effects visible |
| T13 | The deadline expires after enqueue returns, seen by the final check | `ERR_TIMEOUT`, `COMMIT` never sent, no effects |
| T14 | A nonzero timeout default, and separately Repeatable Read | `ERR_INTERNAL` before the Event lock. A `25P04` in `:open` is also `ERR_INTERNAL` |
| T15 | Connection failure on `BEGIN` | `ERR_INTERNAL`, no effects |
| T16 | A tagged failure returned inside the nested create, wrapped by Ash | The exact producer code and subcode |
| T17 | A validation failure decided by the producer, then a failing `ROLLBACK`, once as a connection error and once as a typed error. Then an Ash `Invalid` from the insert with the same two rollback failures | The validation result for both producer cases. For the `Invalid`, `ERR_VALIDATION` after the connection error. The typed rollback error replaces the Ash error (S3), so that case is `ERR_INTERNAL` |
| T18 | `40P01`, a real `25P04` and an active dedupe reservation inside enqueue | The wrapper's result each time. The producer slot stays empty |
| T19 | Producer handler missing, not attachable, lost before a genuine Ash `Invalid` (the declared check violation in T26), lost before the T27 unknown error, and lost before a good commit | Reattached, then `ERR_INTERNAL` with no transaction, then `ERR_VALIDATION` with no effects, then `ERR_INTERNAL` with no effects, then success |
| T20 | Enqueue handler lost, then a database error inside enqueue | `ERR_INTERNAL`. The producer does not supply a class |
| T21 | Return, raise, throw and exit, each followed by a second create. Errors in another process | No scope remains, the next call works, and the slot is unaffected |
| T22 | Marker values in venue, parameters, constraint names, Ash error fields and messages, and database error text | Absent from results, both slots, telemetry metadata added by this action, and captured logs |
| T23 | Missing Event and foreign Event, each with and without a configured policy, and `42501` on the insert | Identical `ERR_NOT_FOUND` with no subcode. A visible Event without a policy returns `EVT_ADMISSION_POLICY_MISSING` |
| T24 | Lock hold for success, T10, T13 and stalled enqueue, measured on an independent waiter for the same Event | From before the holder's lock request to the waiter's acquisition, under 2,000 ms, with pool reuse afterwards |
| T25 | Inspect the SQL the producer issues | No `NOWAIT` or `SKIP LOCKED`, and only the approved setting SQL |
| T26 | Data-layer validation: a real violation of a check constraint declared on the resource, after the producer's checks passed. Separately, an `Invalid` with an empty slot | `ERR_VALIDATION` for both, no effects, no constraint name. The first leaves the slot `:unclassified` |
| T27 | Unclassified fault: a trigger raises a typed error that has no P2 row and that Ash returns as `Unknown` | `ERR_INTERNAL`, no effects |
| T28 | Producer Ash errors as a bare leaf, a container and nested containers: each leaf override, `Forbidden` with `Invalid`, `Invalid` with `Unknown`, `Framework`, and `NotFound` with `Forbidden`. Repeat with `:unclassified` in the slot, and with each canonical typed result in the slot | The P2 translation order without a canonical result, and the same with `:unclassified`. The canonical result when one is present |

T1 to T5, T7, T9 to T12 and the declared check in T26 need the real server behaviour. Injected errors do not replace it. All other 02B §9 and §27 tests stay required, including the 1,999-Occurrence race, deliberate repeats and session expiry.

## 7. Unverified assumptions and gaps

None of T1 to T28 has run. TICK-98 results do not count toward them.

**Assumptions for TICK-100 to prove on 18.7:**

- A1. The client reads `25P04` before it sees the closed socket when `COMMIT` is the first statement to report it. TICK-123 and TICK-98 E7 observed this for ordinary writes only. If the message is lost, the correct result is `ERR_INTERNAL`.
- A2. The query event for a failed `BEGIN` or `COMMIT` still carries the typed `Postgrex.Error`. This comes from source only.
- A3. Each producer read and write raises its query event in the calling process.
- A4. Commit normally finishes within the 500 ms margin.
- A5. An Ash error from the nested create reaches the scope with its class and leaf modules intact. TICK-123 F2 observed this route for enqueue only.

**Gaps:**

- G1. S5 means a slow commit flush can exceed the 2,000 ms cap in production. 02B §7 already accepts measured qualification and adds no runtime limit. This draft does not claim one.
- G2. Closed. The orchestrator reports that the independent review of head `e8f27942cb25cca3fe94020cb86d031513635e9a` accepted the EVT-2 error-list reading in P2.
- G3. Closed. The orchestrator reports that the same review accepted `42501` as `ERR_NOT_FOUND`. It can also hide a missing database grant.

That review required changes to the Ash `Invalid` handling. Plane comment `1ef63500` on TICK-100 records it. The orchestrator also reports Plane finding `77d3675e` against head `9454e591397d0deb6605335ead8ae5fcf6c9c2ad`: an `Invalid` after handler loss must stay `ERR_VALIDATION`. This revision answers both and still needs its own review.

**Stop and return for a re-Grill if** a typed error is missing at a required point, a result needs message text or elapsed time, `outbox.ex` or another path must change, another unique constraint appears on `occurrences`, a run exceeds 2,000 ms, or a pinned blob, library version or contract changes.

## 8. Proposed text changes

These apply only on approval. Until then the current text governs.

**Add to the end of 02B §7:**

> TICK-100 runs its whole outer transaction, commit included, inside a producer error scope in `create_occurrence.ex`, which runs inside `Outbox.with_enqueue_errors/1`. The scope records the first typed Repo error or producer failure outside enqueue and returns it as the D3 producer tag. If it has no canonical result, it normalizes the producer's Ash error, inspects every nested error and applies ERR-1 `mappings.ash_3`, so a genuine `Invalid` is `ERR_VALIDATION`. An unclassified query error does not prevent that translation. The scope does not translate enqueue errors. An enqueue failure takes precedence. `25P04` is `ERR_TIMEOUT` only after the helper has verified a zero default and armed the timer. `57014` and any missing reply are `ERR_INTERNAL`. The producer checks its 1,500 ms deadline a final time before `COMMIT`. It makes no automatic retry.

**Add one row to 02B §8:**

> | Unique violation (`23505`) on the Occurrence insert | `ERR_CONFLICT / LOCKS_UNIQUE_VIOLATION`. No automatic retry. A unique violation inside enqueue stays `ERR_INTERNAL`. |

**02B §8, first row.** Append to the condition cell: "or `42501` from a producer statement".

**02B §8, invalid input row.** Append to the condition cell: "or an Ash `Invalid` error from producer work, including data-layer validation, with no leaf override, `Forbidden` error or canonical result".

**02B §8, timeout row.** Append to the result cell: "A producer `57014` outside enqueue is not confirmed and returns `ERR_INTERNAL`."

**02B §9 and the 02B-2 row of §27.** Add: "Pass T1 to T28 of the TICK-100 supplement." The file cell does not change.

**TICK-123 D3.** The sentence in point 4 saying an untagged Ash error from the Event lock, count or Occurrence insert becomes `ERR_INTERNAL` no longer applies to TICK-100, because the producer scope tags the translated result first. Point 5 is decided here. The sentence saying TICK-100 may need another `outbox.ex` change no longer applies.

## 9. Open gates and rollback

- [x] TICK-98 is merged, main CI passed, and section 2 pins the commit and the `outbox.ex` blob.
- [ ] A fresh non-author reviewer checks the exact text of this revision.
- [ ] P1 to P4 are approved or rejected, and the decision is recorded under the authority `planning/WORKFLOW.md` requires.
- [ ] The planning PR is merged and `main` is verified.
- [ ] The orchestrator reconciles Plane and applies the normal readiness gate.

Before TICK-100 starts, this supplement can be withdrawn and D3 point 5 stays open. After it merges, disable new producer entry before reverting, and keep committed Occurrences, outbox rows and jobs, as 02B §9 requires.

# JIP-T0-02B supplemental amendment, TICK-123 enqueue error evidence

State: DRAFT. This text grants no approval, readiness, implementation or merge authority.
Supplements: [JIP-T0-02B v0.1.1](JIP-T0-02B_v0.1.1.md) and the [TICK-98 order amendment](JIP-T0-02B-TICK-98.md). Both files stay byte-identical. Section 6 lists the text this supplement proposes to replace.
Parent: TICK-97. This ticket: TICK-123, in Planning. It blocks TICK-98 by addressing the open condition in section 7 of the order amendment.
Prepared: 2026-12-24.

## 1. Decision requested

`Ticketing.Outbox.enqueue/4` must report a deadlock, a serialization failure or a confirmed timeout by its canonical code. The locked libraries discard that information before enqueue can read it. This supplement asks the owner to approve four choices for TICK-98:

- **D1.** Capture the first typed database error through synchronous Ecto query telemetry, in the calling process only, while enqueue runs.
- **D2.** Return `ERR_INTERNAL` for every PostgreSQL `57014`, because its cause is ambiguous. This changes acceptance text in 02B.
- **D3.** Add one private wrapper that owns the outer transaction, with a typed pass-through for the producer's own failures.
- **D4.** Add one path, `sanitizing_oban_engine.ex`, for one option that disables a nested Oban retry.

## 2. Baseline

| Item | Verified value |
| --- | --- |
| GitHub `main` | `b2656fb9612c023ed5de5b71d10a1d6a014146d5`, merge of PR #100. Its push CI, run 51565880260, was still in progress when this was prepared |
| Product code | Unchanged since `160810121e69bf9000222aba67ef1f5e9fbedadd` |
| 02B v0.1.1 SHA-256 | `184e0686a09014ef824d68b3c6e60533a57cf89743ed5a446d6583c605f38391` |
| 02A v0.2.2 SHA-256 | `a5306788a47867b88ab96b5290d45edba84b9e6b4d2fa809a9678c48d1ee66b5` |
| TICK-98 order amendment SHA-256 | `a5a609c0d16805f966431737c05b520df3020745f128af6eadf33b2ead7e8581` |
| Authority | CANON-1 2.0.23, last authority commit `a2dda0ec7872ba253934e7bb4a73074fe1be0fea` |
| LOCKS-1 3.0.0 contract SHA-256 | `a3d4274f20931d2f11b7bea80937e7c2fd4ff96fb413344a7db1a4235e31ecb2` |
| ERR-1 2.0.1 contract SHA-256 | `20354a92f5bb46cf94a0c12adb115614e01d922a5cbc288cd1b72ceaf9f971a5` |
| Locked stack | ash 3.42.1, ash_postgres 2.16.0, ash_oban 0.10.3, splode 0.3.3, oban 2.24.2, ecto and ecto_sql 3.15.0, postgrex 0.23.1, db_connection 2.10.3, telemetry 1.4.3 |
| Database baseline | PostgreSQL 18.7 |

| File at this `main` | Git blob |
| --- | --- |
| `ticketing/lib/ticketing/outbox.ex` | `1b32c5ac31c5886fa69988793d08ebae75fcf32f` |
| `ticketing/lib/ticketing/outbox/sanitizing_oban_engine.ex` | `c58b7c74aacd2138911e9e1701c547f9fc111080` |
| `ticketing/test/ticketing/outbox/enqueue_test.exs` | `3e6c7c1512efefacc4d8f92cdfbcf952dbfd8adb` |
| `ticketing/test/ticketing/outbox/sanitizing_oban_engine_test.exs` | `b06c966557f9de2caf74c653dd507058b3c1582b` |

The orchestrator supplied the Plane states and edges. The planning author had no Plane access and did not check them.

## 3. Evidence

### The probe

The orchestrator reports that the owner's TEST-only diagnostic approval is Plane comment `0b44258e` and that the diagnostic is complete. It ran against a disposable TEST partition on PostgreSQL 18.6 and changed no repository file. The author read its scripts and logs and did not rerun it.

| Log | SHA-256 | Content |
| --- | --- | --- |
| `results-real.log` | `7b8326d9a9c84f5b04de7ca50a5b7036a417249dd1d9f05575b18083a6fc30c6` | Real server errors in Ash writes |
| `results-sim.log` | `0d2833e6fcf7ba289865daff176db2ebaf3e77cea17bd1d30f86ca402c775401` | Trigger-raised errors on temporary copies of the tables |
| `results-pool1.log` | `94b185afa1f291f9cfd7c6dd4a07a2d056fbe60e6a894ebc5a2830cb088414be` | Job insert errors on a pool of one connection |

"Observed" below refers to these logs. "Source" means the locked dependency source.

### Findings

**F1. The Ash writes lose the typed error.** AshPostgres passes the raised `Postgrex.Error` to `Ash.Error.to_ash_error`, and Splode stores formatted text in `UnknownError` (source). Real `40P01` in the cursor write and real `40001` in the dedupe write reached the nested producer as `UnknownError` holding a string, and standalone callers got `ERR_INTERNAL` (observed). `55P03` is the exception and becomes `Ash.Error.Invalid.Unavailable`.

**F2. A nested failure does not return through enqueue.** Ash rolls back to the outermost transaction with a throw. The producer's outer `Ash.transact` receives the raw Ash error, and the `case` in `enqueue/4` never runs (observed). Existing atom failures take the same route and arrive as `UnknownError` holding `{:outbox_enqueue, code}`.

**F3. The two job writes fail in different ways.**

- The binding update raises a typed `Postgrex.Error`. The rescue in `insert_initial_job` names only `RuntimeError` and `KeyError`, so the exception crosses the private boundary, both standalone and nested (observed).
- The job insert also raises a typed error first, but F4 then hides it. `Oban.insert!` ends with a `RuntimeError`, which enqueue rescues as `ERR_INTERNAL` (observed).

**F4. Oban Basic retries inside the aborted transaction.** The sanitizing engine opens its transaction with `retry: 0`, then calls `Basic.insert_job` with the caller's unchanged options. Basic opens a nested transaction that uses the default retry budget (source).

| Path, `40P01` and `40001`, standalone and nested | Basic attempts | First typed error | Afterwards |
| --- | --- | --- | --- |
| `enqueue/4` as merged | 2 | Followed by two connection errors | Backend connection lost |
| Controlled `Oban.insert(..., retry: false)` | 1 | Raised to the caller | Same backend retained, no temporary rows left |

The second attempt fails in the client because the transaction is already rolling back, so the 20 attempts allowed by the defaults were not reached. Oban documents this hazard and recommends `retry: false` for nested calls.

**F5. Two Oban queries discard their own errors** (source, not observed). `acquire_lock` turns any error into `:locked`. The result of `pg_notify` is ignored, so enqueue could return a provisional success from a transaction that can no longer commit.

**F6. Telemetry carries the typed error.** In every completed fault case the query event ran in the calling process and still held the `Postgrex.Error` struct. A scope in that process survived the Ash rollback and was removed afterwards.

**F7. `57014` does not identify its cause.** A real `statement_timeout` and a real `pg_cancel_backend` produced the same code, severity, file, routine and set of fields. Among the non-message fields the probe compared, only the PostgreSQL source line differed, 3444 against 3464. That number can change with any server build.

**F8. `25P04` arrives as a typed error.** A real `transaction_timeout` produced a structured `25P04`, both during a blocked write and on the first write after an idle period. A connection error followed on the rollback.

### Limits of the evidence

- PostgreSQL 18.6 shows feasibility only. TICK-98 must qualify every behaviour on 18.7.
- Four simulated job insert cases failed in the probe's own cleanup because the connection was lost. They prove nothing about classification. The `results-pool1.log` runs supersede them.
- The `retry: false` runs passed the option to `Oban.insert` directly. They did not run `enqueue/4` or the proposed engine edit.
- Real faults covered the cursor and dedupe writes only. The event, job insert and binding faults were simulated on temporary tables, which do not copy RLS, foreign keys or triggers.
- The zero row counts had no seeded earlier rows and no producer row. The probe did not test five-effect rollback, a lost commit reply, F5, or the constrained role as a separate check.
- `40001` needed Serializable isolation. The occurrence producer uses Read Committed.

## 4. Decisions

### D1. Bounded telemetry evidence (IMPLEMENTATION_LOCKED, proposed)

- The scope lives in the caller's process dictionary. The handler records only while `enqueue/4` is running, only for `Ticketing.Repo`, and only in that process.
- One slot holds one fixed internal value, and the first write wins. `40P01` and `40001` store `:conflict`. `25P04` and `55P03` store `:timeout`. Every other query error, including `57014` and a connection error, stores `:other`. Enqueue's existing atom failures go in the same slot.
- The handler matches the typed `code` field. It never reads or parses message text, and it keeps no SQLSTATE, SQL, parameter, source line or stacktrace. It adds no logging.
- A filled slot overrides a provisional success, which covers F5. Ash still performs every rollback. The code does not catch or inspect the rollback throw.
- `insert_initial_job` also rescues `Postgrex.Error` and `DBConnection.ConnectionError` and returns the existing `ERR_INTERNAL` failure, so Ash rolls back. The slot supplies the classification.
- The handler is one static function under a fixed identifier. It must return normally for every event shape, because Telemetry detaches a handler that raises. Enqueue confirms that it is attached, or attaches it, before the first write. If that fails, enqueue returns `ERR_INTERNAL` without writing. If the handler is lost during a call, the result is `ERR_INTERNAL`.

Rejected alternatives: a typed rescue alone misses F1. Message parsing is prohibited by 02B §7, and the TICK-99 clarification does not cover enqueue. Catching the rollback throw relies on a private shape and yields formatted text. Direct Repo writes break the Ash boundary. An upstream fix that keeps the exception in the Ash error would be a better source and can replace the handler later.

### D2. Fail closed on `57014` (IMPLEMENTATION_LOCKED, proposed)

Every `57014` returns `ERR_INTERNAL` with full rollback. Enqueue does not compare elapsed time, read the source line, or arm a deadline with new SQL.

Check against authority:

| Source | What it says | Result |
| --- | --- | --- |
| LOCKS-1 `error_mapping.timeout` | A timeout maps to `ERR_TIMEOUT`, retryable `always`. It does not say how to recognise one or mention `57014` | A confirmed timeout keeps `ERR_TIMEOUT`. The text does not require a guess |
| ERR-1 `mappings.ash_3` | `Ash.Error.Invalid.Timeout` maps to `ERR_TIMEOUT`. An error with no known class falls back to `ERR_INTERNAL` | An ambiguous cancellation takes the fallback |
| 02B §§7, 8, 9 and 27 | A real statement timeout must return `ERR_TIMEOUT` | Conflicts with D2 and needs the amendment in section 6 |

No installed text checked here forbids D2. The conflict is with the approved 02B packet, which the owner can amend. If the reviewer or owner reads LOCKS-1 as requiring every real statement timeout to surface as `ERR_TIMEOUT`, that is an `AUTHORITY_GAP`. The `57014` part then stops, the section 6 timeout text is not applied, and TICK-98 stays blocked on it. D1, D3 and D4 can still be reviewed.

Cost of D2: a real statement timeout during enqueue looks like an internal error to the caller. Enqueue has no statement deadline today. PSC-1 caps `statement_timeout` for public pools at 3,000 ms, so this outcome will become reachable when that setting is applied. PSC-1 pool settings and the API-0 request deadline remain separate obligations, and this supplement does not satisfy or change them.

The other signals keep their 02B meaning:

- **`25P04`.** A received typed error is a confirmed server transaction-timeout abort and returns `ERR_TIMEOUT`. Connection loss without it returns `ERR_INTERNAL`.
- **`55P03`.** It returns `ERR_TIMEOUT`, as 02B §8 requires for a confirmed lock timeout. The merged enqueue statements request no `NOWAIT` lock, so a configured `lock_timeout` is the expected source. TICK-98 must confirm that for the generated and library SQL. If another source is reachable, `55P03` returns `ERR_INTERNAL` and the ticket returns for a re-Grill. The probe captured the typed error but did not apply this mapping.
- **`Ash.Error.Invalid.Timeout`.** Enqueue sets no Ash action timeout. Adding one would run outside this design and needs a re-Grill.

### D3. Outer wrapper and producer pass-through (IMPLEMENTATION_LOCKED, proposed)

Add one `@doc false` function to `Ticketing.Outbox`, provisionally `with_enqueue_errors/1`. It takes a function that runs the complete outer `Ash.transact`, including commit or rollback.

| Condition, checked in this order | Wrapper returns |
| --- | --- |
| Slot is `:conflict` | `{:error, %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}}` |
| Slot is `:timeout` | `{:error, %{code: "ERR_TIMEOUT", subcode: nil}}` |
| Slot is `:other` | `{:error, :ERR_INTERNAL}` |
| Slot is an existing enqueue atom | `{:error, atom}`, unchanged |
| The transaction returned `UnknownError` holding exactly `{:outbox_producer, reason}` | `{:error, {:producer, reason}}` |
| `{:ok, value}` | `{:ok, value}` |
| Anything else, including a raised `Postgrex.Error` or `DBConnection.ConnectionError` | `{:error, :ERR_INTERNAL}` |

- `reason` is an atom, or a map with exactly `code` (string) and `subcode` (string or nil). Any other shape becomes `ERR_INTERNAL`. The producer is responsible for using registered ERR-1 codes. The wrapper discards raw Ash errors.
- The producer returns its failure as `{:error, UnknownError.exception(error: {:outbox_producer, reason})}` from inside `Ash.transact`. This is the form enqueue already uses for its own atoms.
- An `after` block removes the scope on return, raise, throw and exit. Other exceptions continue to the caller.
- Standalone `enqueue/4` uses the same function around its own transaction and commit. Nested `enqueue/4` joins the scope.
- Nested `enqueue/4` without a scope fails with `ERR_INTERNAL` before its first write and rolls back the outer transaction. Opening a second scope, or opening one inside a transaction, also fails before the function runs. No product code calls enqueue in a transaction today. The nested callers found are in `enqueue_test.exs`, which TICK-98 may edit.

**What TICK-100 must do.** Its re-Grill must accept or change these points:

1. Wrap its whole outer transaction, commit included, in `with_enqueue_errors/1`.
2. Read enqueue failures from the wrapper's result. In the observed nested failures, control never returned to the producer.
3. Treat `{:ok, event}` inside the transaction as provisional. Treat a lost commit reply as an unconfirmed `ERR_INTERNAL` and do not retry.
4. Return its own typed failures in the tagged form. An untagged Ash error from its Event lock, count or Occurrence insert becomes `ERR_INTERNAL`, so it must classify validation, precondition and hidden-resource results before that point.
5. Decide how to classify a database error raised outside enqueue. That includes a `25P04` first reported by a producer statement or by `COMMIT` after enqueue returned. 02B §8 still requires `ERR_TIMEOUT` for a confirmed transaction timeout, and this wrapper does not supply it there. TICK-100 may need another approved change to `outbox.ex`.

### D4. Disable the nested retry (IMPLEMENTATION_LOCKED, proposed)

In `insert_bound/5`, change only the options passed to Basic:

```elixir
Basic.insert_job(conf, changeset, Keyword.put(opts, :retry, false))
```

This overrides any `:retry` from the caller. The outer `retry: 0` and the global Oban configuration stay as they are. The edit must ship with the D1 rescue. Without it, the job insert would raise its typed exception across the private boundary, as the binding update already does.

The path belongs to the approved 02A TICK-72 allowance, so the extension needs explicit owner approval. No other line in that file may change.

### D5. Overhead

The probe timed the handler's return path for an unscoped call in a loop of one million calls. It reported 47 ns per call, and the comparison loop reported 79 ns. The handler measured faster than its own baseline, so the figures show only a rough scale. They exclude Telemetry dispatch and a real enqueue. This supplement sets no threshold and requires no benchmark.

### D6. Diagnostic status

The TEST diagnostic was approved and completed under comment `0b44258e`. That approval covers no further database work. Its 18.6 results support D1 to D4 as feasible. They do not count toward TICK-98 acceptance, which requires PostgreSQL 18.7. The workstation 18.6 exception recorded in 02A v0.2.2 ended on 2026-12-17.

## 5. Scope

| Path | Status | Change |
| --- | --- | --- |
| `ticketing/lib/ticketing/outbox.ex` | Already allowed by 02B §27 | D1, D3 and the widened private error type |
| `ticketing/test/ticketing/outbox/enqueue_test.exs` | Already allowed by 02B §27 | All new fixtures and tests |
| `ticketing/lib/ticketing/outbox/sanitizing_oban_engine.ex` | **Proposed addition** | The one D4 expression |

`sanitizing_oban_engine_test.exs` stays unchanged and must pass. Nothing changes in migrations, dependencies, configuration, resources, actions, policies, tenancy, RLS, events, public API or runtime SQL. There is no new retry, savepoint, independent commit or persistence path. Outbox resources keep their current Ash actions, actor and tenant checks, AshPostgres data layer and transaction ownership.

**Writer freeze.** The freeze in section 5 of the order amendment would also cover `sanitizing_oban_engine.ex`. The readiness and pre-merge blob checks, and the record of merged blobs, then apply to all three paths. TICK-93 implementation still waits for TICK-98.

References: Oban 2.24.3 stays deferred as the order amendment records. No new Ash capability or dependency is adopted. The Store Blueprint classification remains `REFERENCE_ONLY` and LiveFrames remains `NOT_APPLICABLE`.

Documentation Impact: CREATE this file. `ticketing/docs/` is UNAFFECTED until 02B-3 records the merged behaviour.

## 6. Proposed text changes

These replacements take effect only on owner approval. Until then the current text governs.

**02B §7, first paragraph of "Private enqueue error prerequisite".** Replace "within the two approved paths in §27" with "within the three approved paths in §27".

**02B §7, second bullet.** Replace:

> A confirmed statement timeout is `ERR_TIMEOUT`. PostgreSQL `57014` alone identifies a canceled query. Establish the timeout from the actual controlled statement-deadline path or typed timeout classification.

with:

> PostgreSQL `57014` identifies a canceled query and does not confirm a timeout. Enqueue returns the sanitized `ERR_INTERNAL` for it, including when a statement timeout was the actual cause, and rolls back all effects.

The rest of the bullet, including the `25P04` and connection-loss rules, stays.

**02B §8, timeout row.** Keep the row. Append to its result cell: "An enqueue `57014` is not confirmed and returns `ERR_INTERNAL` under the TICK-123 amendment."

**02B §9, producer test.** Replace:

> Run a separate confirmed statement-timeout test and assert `ERR_TIMEOUT` and all five effects rolled back.

with:

> Run separate real statement-timeout and external-cancellation tests during enqueue. Assert `ERR_INTERNAL` and all five effects rolled back for each.

**02B §27, 02B-0 row.** Add `ticketing/lib/ticketing/outbox/sanitizing_oban_engine.ex` to the file cell, limited to D4. Compare the test cell as follows:

| Check in the 02B-0 row | Now | Proposed |
| --- | --- | --- |
| `40P01` and `40001` inside the real enqueue writes, canonical conflict | Required | Unchanged |
| Constrained role, real TICK-76 trigger, test-only producer write | Required | Unchanged |
| Rollback of all five effects with earlier rows unchanged | Required | Unchanged |
| Real statement timeout on the enqueue path | Required, result `ERR_TIMEOUT` | Still required, result `ERR_INTERNAL` |
| External cancellation of the enqueue statement | Not listed | Added, result `ERR_INTERNAL` |
| Real `25P04` on the enqueue path | Not listed in the row. §7 requires the mapping | Added, result `ERR_TIMEOUT` |
| Lost commit reply, checked from an independent connection | Required | Unchanged |
| No raw database material, existing regressions pass | Required | Unchanged |
| One Basic attempt on a job insert failure | Not listed | Added |

The 02B-2 row's phrase "02B-0 conflict, statement-timeout and lost-acknowledgement cases" stays and refers to the amended results.

**TICK-98 order amendment.** In section 5, the freeze and blob checks cover the third path. In section 6, the statement-timeout bullet takes the amended result. In section 9, a TICK-98 revert covers three files. Nothing else changes.

## 7. TICK-98 acceptance tests

Run these on PostgreSQL 18.7 with the constrained runtime role, the real TICK-76 trigger, committed connections and a test-only producer row. Before each rollback test, seed earlier dedupe, cursor, event and job rows and compare them afterwards. The five effects are the producer row, dedupe reservation, cursor change, OutboxEvent and job. Standalone cases have no producer row.

| ID | Test | Required result |
| --- | --- | --- |
| E1 | Structured `40P01` and `40001` injected at the dedupe, cursor, event, job insert and binding writes, standalone and nested | Exact conflict map. All five effects rolled back |
| E2 | A real two-session deadlock during an enqueue write | The victim gets the conflict map and rolls back. The other session's committed rows are intact |
| E3 | The E1 job insert failures, through `enqueue/4` | One Basic attempt, the original error classified, the same backend retained |
| E4 | Failure of the advisory-lock query, and separately of `pg_notify` | The first failure is classified. No reported success, and rollback |
| E5 | A real `statement_timeout` during an enqueue write | `ERR_INTERNAL`. All five effects rolled back |
| E6 | A real `pg_cancel_backend` during an enqueue write | `ERR_INTERNAL`. All five effects rolled back |
| E7 | A real `transaction_timeout` with a received `25P04` | `ERR_TIMEOUT`. All five effects absent from an independent connection |
| E8 | A real `lock_timeout` | `ERR_TIMEOUT`. All five effects rolled back |
| E9 | Connection loss before commit, with no typed error | `ERR_INTERNAL`, no timeout or abort claimed, and no retry |
| E10 | The database commits and the reply is lost, with the producer owning the transaction | `ERR_INTERNAL`, no retry, and all five effects visible from an independent connection |
| E11 | Producer pass-through with an atom, a code map and an invalid shape, and nested enqueue without a scope | The section 4 results. The unscoped call writes nothing |
| E12 | Query errors in another process, and in the same process outside enqueue | The slot is unaffected |
| E13 | Return, raise, throw and exit, then a second enqueue. Handler missing before the call | The scope is gone and the next call works. The handler is reattached, or enqueue fails before writing |
| E14 | Marker values in parameters, payload and database error text | Absent from results, raised errors, the slot and captured logs |
| E15 | Existing atom failures, standalone and nested through the wrapper | The same atoms as today |

Injected errors do not replace the real server behaviour in E2 and E5 to E8. E10 must drop the reply after the server commits. A mocked result is not enough. The test may inspect the outcome from the second connection, but runtime code may not.

Also required: the unchanged engine tests, `mix precommit`, `mix check`, `mix check.types`, exact-head CI and a fresh non-author review.

## 8. Stop conditions and rollback

Stop and return for a targeted re-Grill if:

- telemetry misses the first typed error at any required write on 18.7;
- a result needs message text, a source line, elapsed time, a private throw shape or a fourth path;
- a retry, savepoint or partial effect appears;
- a pinned blob, locked version, governing contract or parent packet changes.

Before TICK-98 starts, this supplement can be withdrawn and the section 7 condition of the order amendment stays open. After TICK-98 merges, revert its three files together. Reverting only the engine edit restores the retry in F4, and reverting only `outbox.ex` exposes the raised job error. If TICK-93 has merged, keep its `ReconcilerRegistration` line. If TICK-100 has merged, it depends on the wrapper and must be handled first.

## 9. Open gates

- [ ] The push CI run for `main` at the section 2 SHA succeeds.
- [ ] A fresh non-author reviewer records PASS on the exact PR head, including the D2 authority check.
- [ ] The owner approves or rejects D1, D2, D3 and D4 explicitly. D2 changes approved acceptance text, and D4 adds a path.
- [ ] The owner's approval of the TICK-98 order amendment is recorded. The merged file still says DRAFT.
- [ ] The planning PR is merged and `main` is verified.
- [ ] The orchestrator reconciles Plane and completes the three-path writer check. Only then may TICK-98 be considered for Ready.

TICK-100 separately decides point 5 under D3 in its own re-Grill.

# JIP-T0-02B implementation handoff

> Derived implementation evidence for [JIP-T0-02B v0.1.1](../../../planning/jips/JIP-T0-02B_v0.1.1.md). It does not define product semantics.
>
> Last verified main SHA: `30af968ec2c379267b6fe8794fb2ebf2cb3f294c`
>
> Plane: parent [TICK-97](https://app.plane.so/symphony-development/browse/TICK-97), documentation item [TICK-101](https://app.plane.so/symphony-development/browse/TICK-101).

02B adds the tenant admission policy, root Occurrence creation and an atomic outbox enqueue. The [Occurrence admission dossier](../domains/events/occurrence-admission.md) describes the behavior. Production delivery is not enabled.

## Governance

Plane records the approvals. The three merged supplement files still print their draft status.

| Document | Plane approval |
| --- | --- |
| [JIP v0.1.1](../../../planning/jips/JIP-T0-02B_v0.1.1.md) | TICK-97 comment `2d151dbc` |
| [TICK-98 order supplement](../../../planning/jips/JIP-T0-02B-TICK-98.md) | TICK-97 comment `8ba15137` |
| [TICK-123 error supplement](../../../planning/jips/JIP-T0-02B-TICK-123.md) | TICK-123 comment `de5e27a4` |
| [TICK-100 supplement](../../../planning/jips/JIP-T0-02B-TICK-100.md) | TICK-100 comment `1a99e8f5` |
| Test-only scope amendment for TICK-100 | TICK-100 comment `d0786f0b` |

The installed authority is CANON-1 2.0.23 with EVT-2 3.1.1, EVT-1 3.0.0, IAM-1 4.2.0, TEN-1 2.1.0, LOCKS-1 3.0.0, ERR-1 2.0.1 and OBS-1 2.9.1. The last commit that changed `authority/` is `a2dda0ec7872ba253934e7bb4a73074fe1be0fea`.

## Merged changes

| Item | PR and reviewed head | Merged main | Plane closeout |
| --- | --- | --- | --- |
| TICK-99, 02B-1, admission policy | [#91](https://github.com/Carpe-Diem-Media/ticketing/pull/91), `581e52dacbee50f5e00a8d6c74ec320a7279fd5f` | `3b0f7d53405653d5ef92d8c8bf8daa9a813d9823` | `c36730ca` |
| TICK-98, 02B-0, typed enqueue errors | [#102](https://github.com/Carpe-Diem-Media/ticketing/pull/102), `46a53544aa31e08eff6f1e160c2fb4943754d1ef` | `e2149465802740486f7b6daa156b7dcda0f7a681` | `9de86a45` |
| TICK-100, 02B-2, Occurrence create | [#104](https://github.com/Carpe-Diem-Media/ticketing/pull/104), `631b5de77a257cff123f66bd5f6ebbf321244dfd` | `30af968ec2c379267b6fe8794fb2ebf2cb3f294c` | `a8d686be` |

For #102 and #104 the reviewed head and merged main have the same tree. For #91 the trees differ because `main` had moved, so its push run is the evidence for the merged result.

## CI evidence

GitHub Actions ran every row on PostgreSQL 18.7. `bootstrap` and `check_types` passed in each run.

| Item | PR run | Push run on merged main | Full suite | Partition suite |
| --- | --- | --- | --- | --- |
| TICK-99 | [47357652997](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47357652997) | [47359116753](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47359116753) | 255 passed | 26 passed |
| TICK-98 | [51586054613](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51586054613) | [51588683848](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51588683848) | 428 passed | 26 passed |
| TICK-100 | [51641574227](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51641574227) | [51644389813](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51644389813) | 486 passed | 26 passed |

Run 51644389813 covers the integrated increment. Its 486 tests include the focused policy, Occurrence and outbox files and the in-repository authority check. The dependency audit found no retired packages or advisories, the generated-migration check passed, and Dialyzer reported zero errors.

That run measured these Event lock holds against a limit of 2,000 ms:

| Case | Hold |
| --- | --- |
| Successful create | 33 ms |
| Slow commit | 1,504 ms |
| Deadline passed after enqueue | 1,504 ms |
| Stalled enqueue | 1,505 ms |

The separate "Authority checks" workflow runs only when authority paths change. 02B changed none.

## Effect, RLS and rollback proof

- Policy sets are atomic. Conflicts, timeouts and cancellations leave the previous pair unchanged.
- Occurrence creation and its four outbox effects are invisible to other sessions before commit and exact after it.
- Conflicts injected into the dedupe, cursor, event, job and binding writes roll back all five effects.
- A real `statement_timeout` and a real `pg_cancel_backend` during an enqueue write return `ERR_INTERNAL` and roll back all five effects.
- If Oban finds an older job for the same event, the create returns `ERR_INTERNAL` and rolls back. The older job stays.
- A lost commit reply returns `ERR_INTERNAL` with no retry, and all five effects exist.
- `occurrence_admission_policies` and `occurrences` enforce forced RLS against a runtime role that owns neither table.
- The composite foreign key rejects another organization's Event and blocks deletion of an Event that has Occurrences.
- Two contenders at 1,999 Occurrences produce one commit and one `ERR_PRECONDITION`.
- Two identical calls produce two Occurrences and two events.

The [dossier](../domains/events/occurrence-admission.md#proof) maps each behavior to its tests.

## Author reports outside CI

The [PR #104](https://github.com/Carpe-Diem-Media/ticketing/pull/104) author ran these checks on local PostgreSQL 18.6. They are diagnostic, and TICK-101 did not repeat them.

- The outbox file passed 38 tests, and the two enqueue cancellation tests passed 11 further runs.
- `mix precommit` passed 486 tests.
- The first `mix check` passed 485 of 486. An intermittent failure at `sanitizing_oban_engine_test.exs:680` was the exception, and a full rerun passed 486.
- An earlier author report, at `788e6be`, covers migration down and up. No one has independently verified a local down and up run.

Plane tracks the local DEV database incident separately. This handoff makes no claim about DEV state.

## Remaining work before production use

- No production handler maps `ticketing.occurrence.created.v1`, and Oban queues are off. Committed jobs stay pending.
- Periodic recovery is missing. TICK-93 owns it, and TICK-121 and TICK-122 block TICK-93.
- Rollout qualification is missing. TICK-79 owns it.
- Handler mapping and queue activation require full T0-02A closeout, including TICK-93 and TICK-79. Production use of the producer also requires an authorized handler mapping.
- Shared platform documentation for the outbox waits for T0-02A closeout.
- The 1,500 ms timer does not cover PostgreSQL's commit flush, so a slow flush can hold the Event lock beyond 2,000 ms.
- Callers must not retry an unkeyed `create_occurrence` after an uncertain commit. A retry can duplicate the Occurrence and its event.
- Production logs at `info`. The action attaches verified IDs as debug metadata, but the default formatter prints only `request_id` from that metadata. Printing the IDs requires both debug logging and a formatter or handler that emits `event_id` and `occurrence_id`. The span requires a configured Ash tracer. Neither ID proves the transaction committed.
- A business REST create needs the replay protection that JIP §26 defers.

Before any operational rollback, disable new producer entry. Preserve committed Occurrences, outbox rows and pending jobs. A schema downgrade that removes live data needs a separate owner decision.

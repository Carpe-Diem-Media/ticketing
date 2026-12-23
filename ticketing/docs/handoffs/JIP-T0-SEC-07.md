# JIP-T0-SEC-07 implementation handoff

> Derived implementation evidence for [SEC-07 v0.1.0](../../../planning/jips/JIP-T0-SEC-07_v0.1.0.md), approved from draft revision 2.
>
> Last verified main SHA: `0df690c4e1126bc83bcedf6674b9b564348d516d`

## Scope and sequence

The [TICK-117](https://app.plane.so/symphony-development/browse/TICK-117) owner decision `1ea41fdb-e946-4ca7-a7aa-4e2d6083bb06` allowed [TICK-118](https://app.plane.so/symphony-development/browse/TICK-118) to merge before the planning PR because the baseline failed the dependency audit. This exception applies only to SEC-07 and waives no check. TICK-118 passed independent Sol review and Master Gate inspection before merge.

| Change | Reviewed head and CI | Merged main and CI |
| --- | --- | --- |
| [#97 implementation](https://github.com/Carpe-Diem-Media/ticketing/pull/97) | [`687eb9a9c957f2e8724160e8622fc988e0208d48`](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51428030126), passed | [`0df690c4e1126bc83bcedf6674b9b564348d516d`](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51430658908), passed |

The reviewed head and merged main have the same tree, `a6ca9395d5bddf99234992f3fc18d9764825e6f1`.

## What changed

The change raised the Postgrex requirement in [`mix.exs`](../../mix.exs) from `~> 0.22.4` to `~> 0.23.1` and updated six lock entries. Together they resolve 19 audit findings.

| Package | Before | After | Findings resolved |
| --- | --- | --- | --- |
| `ash` | 3.41.0 | 3.42.1 | 5 |
| `ash_phoenix` | 2.3.26 | 2.3.27 | 1 |
| `mint` | 1.11.0 | 1.12.1 | 6 |
| `phoenix_live_view` | 1.2.16 | 1.2.18 | 3 |
| `plug` | 1.20.4 | 1.21.0 | 3 |
| `postgrex` | 0.22.4 | 0.23.1 | 1 |

The merged [lockfile](../../mix.lock) has SHA-256 `d510d4243af2234e266f159d43b7ccf7a17dc3b8d0e457a288b907fb51116000`. [The JIP](../../../planning/jips/JIP-T0-SEC-07_v0.1.0.md#release-and-regression-evidence) lists the advisories. Application source, migrations, generated references and workflows stayed unchanged.

Plug 1.21.0 lowers the default JSON and in-memory multipart parser limits from 8 MB to 1 MB. The endpoint uses those defaults. The public router has only `GET /` and no upload endpoint.

Reverting the update would restore the advisory-affected lock.

## Verification

[Candidate CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51428030126) and [merged-main CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51430658908) both passed `bootstrap` and `check_types`. On PostgreSQL 18.7 the full suite passed 276 tests and the partition suite passed 26. The audit found no retired packages or security advisories at that run. Dialyzer reported zero errors.

Local checks used the shared TEST PostgreSQL 18.6. The focused suite passed 78 tests, `mix precommit` and `mix check` each passed 276, and `mix check.types` reported zero errors. The first `mix precommit` run passed 275 of 276. `Ticketing.ContractAuthorityTest` failed because the local Python environment lacked `jsonschema`, and the later run passed. CI is the acceptance evidence for PostgreSQL 18.7.

## Remaining work

- Reconcile [PR #96](https://github.com/Carpe-Diem-Media/ticketing/pull/96) and TICK-104 with the new Ash version. Both need fresh review and any applicable approval.
- TICK-78 stays blocked until that work and its own readiness gate pass. This handoff does not grant readiness.

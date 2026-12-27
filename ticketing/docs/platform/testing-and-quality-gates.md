# Testing and quality gates

> Nature and status: Derived implementation documentation. This document records current verification mechanics and merged baseline evidence; it does not define product semantics.
>
> Last verified implementation main SHA: `1ec8499333517af01aa9d4e94e848162632a2bd6`
>
> Governing JIPs: JIP-T0-00 / Plane TICK-1, approved; JIP-T0-01 v0.1.6 / Plane TICK-25, TICK-26, TICK-28, TICK-29 and TICK-54; JIP-T0-SEC-01 v0.1.0 / Plane TICK-57 as historical security evidence; JIP-T0-SEC-03 v0.1.0 / Plane TICK-61 as the Bandit and Tidewave security restoration; JIP-T0-SEC-04 v0.1.0 / Plane TICK-80 and TICK-81 as historical dependency-security evidence; JIP-T0-SEC-05 v0.1.0 / Plane TICK-91 and TICK-92 for the earlier Ash, ash_sql and yaml_elixir update. [JIP-T0-SEC-06 v0.1.0](../../../planning/jips/JIP-T0-SEC-06_v0.1.0.md) governed the previous security baseline (TICK-102 and TICK-103). [JIP-T0-SEC-07 v0.1.0](../../../planning/jips/JIP-T0-SEC-07_v0.1.0.md) governed the preceding security baseline (TICK-117 and TICK-118). [JIP-T0-SEC-08](../../../planning/jips/JIP-T0-SEC-08_v0.1.0.md) governs the current security baseline (TICK-141, TICK-142 and TICK-144).
>
> Plane work includes TICK-6, TICK-7, TICK-8, TICK-9, TICK-13, TICK-14, TICK-17, TICK-25, TICK-26, TICK-28, TICK-29, TICK-53, TICK-54, TICK-56, TICK-57, TICK-60, TICK-61, TICK-62, TICK-80 and TICK-81.
>
> Relevant merged PRs include [#40 (TICK-25)](https://github.com/JCSchoeman96/ticketing/pull/40), [#42 (TICK-54)](https://github.com/JCSchoeman96/ticketing/pull/42), [#45 (TICK-26)](https://github.com/JCSchoeman96/ticketing/pull/45), [#47 (SEC-01)](https://github.com/JCSchoeman96/ticketing/pull/47), [#51 (SEC-03)](https://github.com/JCSchoeman96/ticketing/pull/51), [#55 (TICK-28)](https://github.com/JCSchoeman96/ticketing/pull/55), and [#70 (SEC-04)](https://github.com/Carpe-Diem-Media/ticketing/pull/70).

## Mix aliases

The aliases below are defined in `ticketing/mix.exs`.

| Command | Current coverage |
| --- | --- |
| `mix precommit` | Checks UsageRules sync drift, formatting, compilation with warnings as errors, and ExUnit. |
| `mix check` | Checks UsageRules sync drift, `mix hex.audit`, formatting, compilation with warnings as errors, `mix ash.codegen --check`, `mix contract.authority`, ExUnit, Credo strict, Sobelow with `--private --exit Medium`, and a DEV asset build. |
| `mix check.types` | Runs Dialyzer with short output. |

## CI workflows

The application workflow in [`.github/workflows/ci.yml`](../../../.github/workflows/ci.yml) has two jobs. `bootstrap` starts a job-owned `postgres:18.7-alpine` service, runs application setup and `mix check.ci`, then runs the partitioned TEST smoke suite with `MIX_TEST_PARTITION=1`. `check_types` runs `mix check.types` as a separate Dialyzer job.

The approved baseline is PostgreSQL 18.7. The tenant-context version assertion accepts 18.6 or 18.7. The workstation exception expired on 2026-12-17. On 2026-12-23 DevCore still reported 18.6 on both local clusters. [TICK-86](https://app.plane.so/symphony-development/browse/TICK-86) tracks the workstation follow-up. SEC-07 uses PostgreSQL 18.7 CI as acceptance evidence. [MAINT-02](../handoffs/JIP-T0-MAINT-02.md) records exact-run evidence and follow-up.

The path-filtered [authority workflow](../../../.github/workflows/authority.yml) runs for changes under `authority/` and selected governance files. It runs authority tests, contract manifest verification, CANON pin verification, and a strict canonical audit. Application CI also invokes `mix contract.authority` through `mix check.ci`.

## Runtime qualification for JIP-TICK-126

The current toolchain is Elixir 1.20.5 and OTP 29.2.1, with Mix requiring `~> 1.20.5`. [PR #108](https://github.com/Carpe-Diem-Media/ticketing/pull/108) records the author's fresh dependency and application rebuild, local checks and clean release build. Exact-head [CI run 51912462614](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51912462614) passed bootstrap and Dialyzer on the PR candidate with PostgreSQL 18.7. The candidate and merged main have the same tree.

Merged-main [CI run 51914634622](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51914634622) attempt 1 failed one of 486 application tests after a 1 ms connection checkout timeout in `sanitizing_oban_engine_test.exs`; the partition step was skipped. Dialyzer passed. Attempt 2 reran bootstrap without a code change and passed 486 application tests and 26 partition tests on PostgreSQL 18.7, dependency audit and authority verification. The successful Dialyzer result remained from attempt 1. The intermittent failure remains unresolved; a passing retry does not explain it. Local PostgreSQL 18.6 results are diagnostic, not the PostgreSQL 18.7 acceptance evidence. See the [handoff](../handoffs/JIP-TICK-126.md) for provenance and limitations.

## Security dependency gate

`mix hex.audit` is part of the ordinary `mix check` gate and runs separately in application CI. A dependency baseline subject to a known Hex security advisory is not an acceptable green baseline. Security-driven dependency movement still follows the repository's JIT/JIP prerequisite discipline; the audit gate does not authorize unrelated upgrades or feature adoption.

JIP-T0-01 v0.1.5 historically established Ash 3.37.2, AshPostgres 2.15.2, and transitive `ash_sql` 0.8.4. A later dependency refresh (commit `2fa4a87`) moved them to Ash 3.37.6, AshPostgres 2.16.0, and `ash_sql` 0.8.9; SEC-04 then moved Ash to 3.39.0. JIP-T0-01 v0.1.6 did not change dependencies. Downgrading to the advisory-affected Ash 3.36.1 / AshPostgres 2.15.1 combination is not an accepted rollback path.

JIP-T0-SEC-01 v0.1.0 historically established Bandit 1.14.0 after the October 26 advisory set. JIP-T0-SEC-03 v0.1.0 superseded that version after the October 28 Bandit advisory and the Tidewave advisory. A later dependency refresh (commit `2fa4a87`) moved Bandit to 1.15.0. The current requirements/resolutions are:

- Bandit requirement `>= 1.15.0 and < 2.0.0-0`, locked 1.16.0;
- Tidewave requirement `>= 0.9.2 and < 1.0.0`, locked 0.9.2 and `only: :dev`.

The SEC-03 implementation changed exactly those two dependency declarations and exactly those two lock entries. No unrelated dependency moved in SEC-03. Bandit 1.14.0 and Tidewave 0.9.1 are not accepted rollback targets.

SEC-04 updated seven packages to address the eleven advisories listed in [JIP §3](../../../planning/jips/JIP-T0-SEC-04_v0.1.0.md#3-security-evidence). Post-merge [CI run 47075868784](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47075868784) passed bootstrap, including `mix hex.audit`, and `check_types` on `736dae4843810c9b95b728d5d267e7a4e1e92ecb`. This is historical audit evidence, not a claim about future advisory feeds. See the [SEC-04 handoff](../handoffs/JIP-T0-SEC-04.md) for runtime evidence and accepted dashboard limitation.

SEC-05 updated Ash, `ash_sql`, and `yaml_elixir`. Merged-main [CI run 47291099378](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47291099378) passed bootstrap, including a clean `mix hex.audit`, and `check_types`. This records the advisory feed at that run. See the [SEC-05 handoff](../handoffs/JIP-T0-SEC-05.md).

SEC-06 resolved nine audit findings across five packages. Ash 3.41.0 also required compatible Ecto and Ecto SQL versions. [Merged-main CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/48891109496) found no retired packages or advisories at that run. The [SEC-06 handoff](../handoffs/JIP-T0-SEC-06.md) records both PRs, the generated reference correction and PostgreSQL 18.7 test results.

SEC-07 resolved 19 audit findings across six packages. Exact-head [CI run 51428030126](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51428030126) passed `bootstrap` and `check_types` on `687eb9a9c957f2e8724160e8622fc988e0208d48`. It found no retired packages or advisories at that run, and passed 276 full-suite tests and 26 partition tests on PostgreSQL 18.7. Merged main has the same tree. Its [CI run 51430658908](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51430658908) passed both jobs with the same full and partition test counts. See the [SEC-07 handoff](../handoffs/JIP-T0-SEC-07.md).

## SEC-08 qualification and historical failures

At main `459472671913143203e50406e00595807c949096`, [attempt 1 bootstrap](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52018550461/job/160837229032) failed the outbox deadline test with a 1 ms deadline. Its cause remains unproven. [Attempt 2 bootstrap](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52018550461/job/160849975167) passed the isolated Identity cases but stopped at six Ash advisories, before that test. A later green run does not explain the earlier failure.

[PR 116](https://github.com/Carpe-Diem-Media/ticketing/pull/116) merged as `1ec8499333517af01aa9d4e94e848162632a2bd6`. On that main SHA, [bootstrap](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52085827125/job/161052927334) passed the audit, both Stage 1a isolated Identity cases (7 each, 2 excluded each), 490 tests in each of `mix check.ci` and `mix precommit`, and 26 partition tests on PostgreSQL 18.7. [Types](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52085827125/job/161052926998) reported zero errors or skips. [Authority](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52085827071/job/161052926749) passed 338 tests and a strict audit of 58 ZIPs and 739 edges. Master Gate recorded separate database-free locked fetches and audits in DEV and TEST at the head, tested merge and merged main. These are historical results, not a guarantee about a later advisory feed or changed candidate. See the [SEC-08 handoff](../handoffs/JIP-T0-SEC-08.md) for the queue build profile, event correction and rollout limits.

## Security runtime evidence

SEC-03 verified the dependency changes without adding a high-memory exploit harness to Ticketing:

- ordinary HTTP through `TicketingWeb.Endpoint` returned successfully;
- a JSON body reached `Plug.Parsers`, and malformed JSON was rejected with 400;
- the existing `/live` WebSocket path completed a 101 upgrade;
- local DEV Tidewave access succeeded;
- a foreign Host without Origin was rejected with 403 and did not expose local path/configuration metadata;
- production dependency listing excluded Tidewave;
- Bandit upstream fix commit `327bb02ff84171237e1aeff787930debd16155ee` was reviewed, including its heap-limited regression test that interleaves one-byte HTTP/2 DATA frames across 16 streams.

The approved JIP treated a separate bounded Ticketing HTTP/2 body smoke as optional when upstream protocol regression coverage plus Ticketing endpoint/body-parsing compatibility evidence were sufficient. No unbounded load or exploit test was introduced.

## Identity verification coverage

The merged TICK-25 test suite covers the implemented Identity substrate, including:

- canonical resource shapes, nullability, identities and relationships;
- governed liveness/probe interface scope;
- active/non-revoked Membership and RoleAssignment reads;
- active, non-revoked, unexpired Session liveness;
- Session read-only posture and exclusion of sensitive `token_hash` from the liveness read;
- test-only owner fixture boundary;
- generated migration and resource-snapshot inspection;
- exact PostgreSQL catalog order of all four required org-first tenant indexes;
- constrained-runtime RLS behavior for Membership, Session and RoleAssignment;
- no-tenant, wrong-tenant and correct-tenant visibility cases;
- global physical UUID lookup not bypassing tenant RLS for Session and RoleAssignment.

TICK-26 consumes this substrate through governed interfaces; it does not replace the TICK-25 persistence/RLS evidence.

## Event-create verification coverage

The merged TICK-26 suite covers the organizer-to-draft-Event boundary, including:

- `org_owner` success;
- `org_admin` success;
- Membership proof before every other organizer business-row read;
- the same PostgreSQL backend transaction through the Event insert;
- authoritative user/session/organization/membership/role binding;
- active Session and database-time expiry behavior;
- forged-role denial;
- platform/support denial;
- invalid or mixed active-scope denial;
- cross-tenant information hiding;
- protected Event fields not being caller writable;
- canonical initial draft values and database-owned timestamps;
- rollback leaving no Event and not mutating Session state;
- database-enforced duplicate and concurrent uniqueness outcomes;
- the removed `persist_draft` action being unavailable;
- a fabricated human organizer actor being unable to call the remaining `create_event` action and insert an Event without the persisted proof chain.

The TICK-63 forged-persona reproducer was used as the negative proof that the earlier two-action candidate was vulnerable and was converted into permanent regression coverage for the corrected single-action boundary.

TICK-28 adds supplemental integrated evidence beyond TICK-26 core TDD: Membership/Session/RoleAssignment failure permutations, direct runtime SQL tenant isolation, backend/GUC continuity, tenant-context cleanup after commit/rollback/exception and pool reuse, and emitted log/metric-label privacy checks. It verifies existing TICK-26 behavior and adds no product semantics.

### Reviewed TICK-28 verification evidence

PR #55 was reviewed at final head `b94273073e51f9e21416d6bf90f31df4e68af185` against base `d8af2c0cccfe65e9b643558c66d621666474e3dd`. The documentation-only PR #54 preceded it; PR #55 changed only CI selection and tests. No application code, configuration, migration, dependency, canonical authority or JIP/spec changed.

Exact-head [CI run 40904871784](https://github.com/JCSchoeman96/ticketing/actions/runs/40904871784) passed on that head. It reported 119 normal ExUnit tests, 26 partitioned PostgreSQL 18.6 tests, Credo across 243 modules/functions with no issues, and Dialyzer with zero errors, skips or unnecessary skips. The application verification also passed `mix check`, including authority verification and the configured Sobelow gate.

After PR #55 merged as `25a6a0956d7bb81214e348c7511132f5297d0fc5`, merged-main [CI run 40912494436](https://github.com/JCSchoeman96/ticketing/actions/runs/40912494436) passed. Its bootstrap job passed application verification and partitioned PostgreSQL 18.6 verification; `check_types` / Dialyzer passed. The run reported 119 normal tests, 26 partitioned tests, Credo with no issues and Dialyzer with zero errors, skips or unnecessary skips.

Implementation-session local evidence recorded the targeted TICK-28 suite at 8 passed, `mix check` at 119 passed, `mix precommit` at 119 passed, and `mix check.types` at zero errors, skips or unnecessary skips. These local results supplement the exact-head and merged-main CI evidence; CI is the acceptance evidence for PostgreSQL 18.6.

The [T0-01 implementation handoff](../handoffs/T0-01.md) records the complete coverage and the supplementary Tidewave/DEV inspection limitation.

## Reviewed TICK-26 implementation evidence

PR #45 was independently reviewed at exact implementation head `9d1f652e898f8793e48c4242d34a6acf54c99e07` against base `b55c435f8dfd17bd46a0e10f6e1d11c4d7185269`. The exact diff contained 14 files and no dependency-file changes.

Exact-head CI run [40880231442](https://github.com/JCSchoeman96/ticketing/actions/runs/40880231442) completed successfully before merge. That run verified:

- `mix check` passed;
- `mix hex.audit` found no retired or security-advisory packages;
- canonical authority verification reported CANON-1 2.0.18 and the active T0 tracer;
- `mix ash.codegen --check` passed without generated-state drift;
- application ExUnit: 111 passed;
- Credo strict: no issues;
- Sobelow completed at the configured Medium-or-higher failure threshold, with only existing Low Confidence findings in adjacent infrastructure;
- partitioned PostgreSQL 18.6 Repo smoke: 18 passed;
- `mix check.types` / Dialyzer passed.

Builder-local evidence on the same implementation tree additionally recorded 31 focused Event tests passing, `mix precommit` passing, `mix hex.audit` clean, `mix ash.codegen --check` clean, PostgreSQL 18.6, and `git diff --check` passing.

PR #45 merged as signed GitHub main commit `a1e3c663ca50e0bf7a92e8860a3d40c452d1368f`. Post-merge push CI run [40883731325](https://github.com/JCSchoeman96/ticketing/actions/runs/40883731325) completed successfully on that exact SHA. Its `bootstrap` job passed application setup, `mix check`, and the partitioned PostgreSQL 18.6 smoke; its separate `check_types` job also completed successfully, including Dialyzer. PR #55 and its merged-main verification later added TICK-28 evidence without changing the Event-create implementation.

## Reviewed SEC-03 implementation evidence

PR #51 was reviewed at exact head `4a84e8aff17abbdd1815a4ed18b97097085c35cd` against base `5f6832e1ef4dd4cbaf49db1a719c8f9923568a79`. Exact-head [CI run 40854236375](https://github.com/JCSchoeman96/ticketing/actions/runs/40854236375) passed before merge. Local implementation verification also passed `mix hex.audit`, `mix check`, `mix check.types`, `mix precommit`, and `git diff --check`, together with the focused HTTP/body/WebSocket/Tidewave security smokes described above.

PR #51 then merged as signed main commit `2bfb68d579d39f05cd626e8c36a365d588cb8cbc`. Merged-main [CI run 40856980337](https://github.com/JCSchoeman96/ticketing/actions/runs/40856980337) completed successfully on that exact SHA.

The merged-main run verified:

- Toolchain: Elixir 1.20.4 / Erlang/OTP 29.1.2.
- PostgreSQL service: 18.6.
- `mix hex.audit`: no retired or security-advisory packages found.
- UsageRules sync, formatting, warnings-as-errors compilation, `mix ash.codegen --check`, and `mix contract.authority`: passed through `mix check`.
- Canonical authority verification: CANON-1 2.0.18 and active tracer `planning/tracers/T0-tenant-scoped-ga-pending-sale.md`.
- Application ExUnit: 80 passed.
- Credo strict: no issues found across 171 modules/functions.
- Sobelow: completed at the configured Medium-or-higher failure threshold; existing low-confidence tooling findings remain observations, not suppressions.
- DEV asset build: passed.
- Partitioned PostgreSQL 18 Repo smoke: 18 passed.
- Dialyzer: `Total errors: 0, Skipped: 0, Unnecessary Skips: 0`.

That is historical merged implementation evidence for SEC-03; later dependency changes have their own verification evidence.

## Historical SEC-01 evidence

SEC-01 remains a historical implementation record rather than the current dependency baseline. PR #47 merged Bandit 1.13.1 → 1.14.0 at main SHA `77ebe45e3d99789b279f7fb5f3b3b106fb660475`, added the permanent HTTP/LiveView WebSocket Bandit runtime smoke, and passed exact-head CI run 40514946850 plus merged-main CI run 40535358726. The later SEC-03 advisory did not invalidate those historical facts; it invalidated Bandit 1.14.0 as an acceptable current or rollback baseline.

## Warning posture

Completed TICK-14 records reviewed upstream/dependency warning families, including OTP `xmerl_ucs` missing-spec warnings during cold PLT construction and `yamerl` deprecated prefix-catch warnings. Current CI also reports the existing Mix `xref: [exclude: ...]` deprecation and several upstream dependency compiler/type warnings. They do not change the green application gate and were not suppressed by TICK-26 or SEC-03.

The low-confidence Sobelow findings remain in existing infrastructure/tooling code. No Medium-or-higher finding failed the configured security check.

## Applying these gates

These aliases and evidence describe the current merged implementation baseline. Future changes run the checks applicable to their scope under repository instructions. Documentation-only maintenance does not create an exception to semantic or implementation verification when code, schema, dependencies, security, or observable behavior also change.

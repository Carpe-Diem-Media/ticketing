# JIP-T0-SEC-05 v0.1.0

- Status: **APPROVED** on 2026-12-04 at reviewed PR #79 head `3f2008736a1a0ba3936bcdb45d0e8ec1d4483353`.
- Approval: The owner approved the packet as drafted and authorized the TICK-91-only sequence in §8. [TICK-91 owner decision](https://app.plane.so/symphony-development/browse/TICK-91), comment `983f8f08-9c80-4027-aa81-b0d08815575a`.
- Date: 2026-12-04
- Plane: [TICK-91](https://app.plane.so/symphony-development/browse/TICK-91), Planning
- Active increment: T0 security prerequisite for downstream planning and execution

## 1. Objective and decision requested

Restore the required Hex audit gate with one atomic implementation child. Resolve the three advised packages to the first fixed releases and preserve the rest of the dependency graph. Keep all required checks active.

## 2. Freshness and authority

GitHub `main` was verified at `881a115aafdc55f52d7a7602170b212e793ca47c` on 2026-12-04. The last commit changing the installed `authority/contracts/` tree is `014f928d40418052d9ffa90aee35eb8d9eea73f6`. Installed CANON-1 is **2.0.22** with 58 active releases and 56 pins. The CANON generation provenance commit is `2e50ccc30d519ed28979e89752d3d7366b0aa616`. The verified manifest SHA-256 is `5c6f54aa1b52c5fc07f2d8ea4e776ccd2178efade39611bc456f146429b40a37`.

The [ROADMAP](../../authority/planning/ROADMAP.md) and [active T0 tracer](../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) govern the pending-sale path. TEN-1 2.1.0, IAM-1 4.2.0 and IAM-2 1.5.0 govern the relevant tenancy and authorization boundary. EVT-1 3.0.0 and OBQC-1 2.4.0 govern downstream T0-02A decisions. The merged regression baseline includes T0-01 and the TICK-71 event descriptor and registry. [SEC-04](JIP-T0-SEC-04_v0.1.0.md) is the dependency-maintenance precedent.

## 3. Security evidence

A fresh `mix hex.audit` on the exact main lock exited 1 with the following three findings and `Found packages with security advisories`. The EEF advisory pages and the published OSV ranges confirm the fixed floors.

| Advisory | Affected baseline | Fix floor | Effect |
| --- | --- | --- | --- |
| [EEF-CVE-2026-140867](https://api.osv.dev/v1/vulns/EEF-CVE-2026-140867), MEDIUM | Ash 3.39.0 | 3.39.1 | Aggregate reads can skip read policies and disclose hidden counts or values. [EEF advisory](https://cna.erlef.org/cves/CVE-2026-140867.html) |
| [EEF-CVE-2026-128360](https://api.osv.dev/v1/vulns/EEF-CVE-2026-128360), LOW | Ash SQL 0.8.9 | 0.9.1 | An aggregate with an explicit tenant can read data in the enclosing query's tenant. [EEF advisory](https://cna.erlef.org/cves/CVE-2026-128360.html) |
| [EEF-CVE-2026-140436](https://api.osv.dev/v1/vulns/EEF-CVE-2026-140436), MEDIUM | yaml_elixir 2.12.2 | 2.13.0 | YAML alias expansion can exhaust BEAM memory. [EEF advisory](https://cna.erlef.org/cves/CVE-2026-140436.html) |

The reports were published between 06:17 and 06:31 UTC on 2026-12-04. The same three findings failed the hosted PR #77 bootstrap audit. The blocker cites [run 47285930898](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47285930898) at `07c7ef2`. The hosted log independently inspected for this packet is [run 47286950907](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47286950907/job/144885821653) at `33d40d7b22b8c0e19a14d2d8dcee4184fc74d2a9`.

## 4. Minimum forward resolution

Three security updates, zero compatibility-only or elective updates. Hex metadata showed these were the latest stable, non-retired releases for the three packages on 2026-12-04.

| Package | Exact target | Evidence |
| --- | --- | --- |
| ash | **3.39.1** | [Hex release](https://hex.pm/api/packages/ash/releases/3.39.1), [maintainer changelog](https://github.com/ash-project/ash/blob/v3.39.1/CHANGELOG.md#v3391-2026-12-04) |
| ash_sql | **0.9.1** | [Hex release](https://hex.pm/api/packages/ash_sql/releases/0.9.1), [maintainer changelog](https://github.com/ash-project/ash_sql/blob/v0.9.1/CHANGELOG.md#v091-2026-12-04) |
| yaml_elixir | **2.13.0** | [Hex release](https://hex.pm/api/packages/yaml_elixir/releases/2.13.0), [maintainer tag comparison](https://github.com/KamilLelonek/yaml-elixir/compare/v2.12.2...v2.13.0). The tag contains no standalone changelog. The [tagged README](https://github.com/KamilLelonek/yaml-elixir/blob/v2.13.0/README.md#limiting-alias-expansion) documents the new parser limit. |

The file allowance is exactly `ticketing/mix.lock`, limited to these three entries. Ticketing's existing `{:ash, "~> 3.39"}` accepts the tested Ash release. Ash SQL and yaml_elixir are transitive dependencies. The unmodified manifest resolved and passed `mix deps.get --check-locked` with the candidate lock. A necessary manifest, source or generated-file change would require a revised scope decision before implementation.

### Dry-run record

The detached worktree started at exact main and used the pinned Elixir 1.20.4 and Erlang/OTP 29.1.2 toolchain. `devcore-project render` supplied the local environment and `devcore-project doctor` confirmed the allocated TEST PostgreSQL 18.6 endpoint. Application commands used this wrapper from the scratch root:

```sh
devcore-project run test -- env MIX_ENV=test MIX_TEST_PARTITION=_sec05_1204 \
  bash -c 'cd ticketing && mise exec -- mix "$@"' _ <mix-task-and-arguments>
```

The first `mix deps.update ash ash_sql yaml_elixir` in the DEV Mix environment failed with `Unknown dependency ash_sql for environment dev` after resolution selected six extra upgrades: Ecto, Ecto SQL, Finch, Igniter, Reactor and Rewrite. No DEV database operation ran. With TEST injection, a scratch-only manifest temporarily selected exact versions for the three fixes and held those six packages at the existing lock versions. The resolver returned:

```text
Upgraded:
  ash 3.39.0 => 3.39.1
  ash_sql 0.8.9 => 0.9.1 (minor)
  yaml_elixir 2.12.2 => 2.13.0
```

After restoring the manifest, `mix deps.get --check-locked` exited 0. Git reported `1 file changed, 3 insertions(+), 3 deletions(-)` for `ticketing/mix.lock`. The candidate lock SHA-256 is `b2cf9eab9c50f144d4c39ba3fe774d32bdf4b2d7c115d9b1e35f16992e939621`.

A second detached checkout at the same base reproduced the identical lock using the original manifest and these commands in `ticketing/` under the DevCore TEST wrapper:

```sh
mise exec -- mix deps.unlock ash ash_sql yaml_elixir
mise exec -- mix deps.get
```

Both exited 0. Hex listed only `ash 3.39.1`, `ash_sql 0.9.1` and `yaml_elixir 2.13.0` under `New:` and kept the other entries. `cmp` confirmed byte equality with the first candidate. Use this narrower unlock and resolve sequence for implementation, then verify exact versions and all untouched entries.

## 5. Reachability and regression boundary

A source search of Ticketing's application, config and tests found no application aggregate declaration or direct aggregate, count or exists query through Ash, explicit aggregate tenant override, direct Ash SQL consumer or YAML parser entry point. The config match for aggregates is a resource DSL setting. yaml_elixir is present through Reactor's optional dependency and retains yamerl 0.10.0. This review found no application path from untrusted YAML to that parser. These findings narrow the Ticketing regression checks. The lockfile audit still requires all three fixes.

The merged Identity and Event paths exercise Ash authorization and the AshPostgres tenant transaction. Preserve trusted session and membership checks, actor and tenant inputs, FORCE RLS, the distinct migration/runtime roles and fail-closed behavior. Test the same-tenant path, missing/cross-tenant denial, Identity liveness and Event write atomicity. A clean audit records package status as of the run. It does not establish an application-level regression for future aggregate features.

## 6. Upgrade impact and capability decisions

- **Ash 3.39.1 / ADOPT as prerequisite.** The published patch hardens aggregate authorization, tenant context and count behavior. The current application uses governed Ash actions and policies. The narrow upgrade introduces no new resource or transaction architecture.
- **Ash SQL 0.9.1 / ADOPT as prerequisite.** This crosses a pre-1.0 minor line. 0.9.0 added per-query repo options and changed query-level aggregate sort/offset and optimized first-aggregate loading. 0.9.1 corrects aggregate tenant propagation. AshPostgres 2.16.0 declares `~> 0.8 and >= 0.8.9`, which accepts 0.9.1 because the two-segment pessimistic constraint permits versions below 1.0. The resolver retained AshPostgres 2.16.0, Ecto 3.14.3, Ecto SQL 3.14.0 and Postgrex 0.22.4. The application uses AshPostgres as its data layer and defines no matching aggregate consumer. Check generated migrations and snapshots as well as actual database-backed behavior. [AshPostgres release requirements](https://hex.pm/api/packages/ash_postgres/releases/2.16.0)
- **yaml_elixir 2.13.0 / ADOPT as prerequisite.** The minor release limits alias expansion and retains the yamerl requirement. The resolved graph retains Reactor 1.0.7 and yamerl 0.10.0.
- **Other capabilities / retain existing selections.** AshPhoenix, Phoenix and LiveView have no new work in this packet. AshOban/Oban qualification belongs to TICK-72. No commerce implementation or frontend design work is proposed, so Store Blueprint and LiveFrames are `NOT_APPLICABLE` for this increment.

### T0-02A baseline reconciliation

At inspected [PR #77 head](https://github.com/Carpe-Diem-Media/ticketing/tree/33d40d7b22b8c0e19a14d2d8dcee4184fc74d2a9), JIP-T0-02A v0.2.2 records owner approval and SPEC-T0-02A v0.1.1 records owner acceptance. Both name Ash 3.39.0 and Ash SQL 0.8.9. Both are on the open planning PR. Treat SEC-05 as security baseline maintenance at the planning level. The selected package versions include two minor-line moves. The Ash SQL move replaces the SEC-04 deferral specifically because the fix starts at 0.9.1.

A targeted semantic re-Grill is unnecessary on the evidence in this packet. The changes preserve the selected data layer and governed ownership model, and the fixes support the existing tenant isolation and read-policy requirements. This conclusion is conditional on unchanged generated schema and governed behavior on verified patched main. AshOban 0.10.3 declares Ash `~> 3.0 and >= 3.36.1` and admits the patch. Actual AshOban/Oban resolution and qualification remain with TICK-72. After SEC-05 merges, the PR #77 owner must refresh the runtime references and exact-head checks and return the refreshed candidate to independent review and the Master Gate. A change to a locked query, worker, authorization, transaction, migration or qualification decision requires targeted re-Grill and owner reapproval before affected work advances.

## 7. Alternatives, decision classes and rollback

- **CONTRACT_LOCKED.** Tenant isolation, actor and policy enforcement, information hiding, governed ownership, transaction boundaries and side effects follow current authority.
- **IMPLEMENTATION_LOCKED after approval.** Three-package lockfile update, existing Ash-native/AshPostgres runtime boundary, no migration and full required checks.
- **IMPLEMENTATION_FREE.** Reproducible resolver mechanics and isolated TEST partition selection within the verified scope.
- **AUTHORITY_GAP.** None identified in the proposed change.

Ash SQL 0.9.0 leaves the tenant advisory open. A broader resolver refresh adds unrelated runtime changes. Both are outside scope, as are audit suppression, workflow or required-check changes, additional dependency or tooling upgrades, app/test changes, generated file edits, database role or infrastructure changes and downstream outbox implementation. A failing candidate stays out of main. After rollout, prefer a forward correction or a separately approved and audited graph that preserves the fix floors. The old lock carries known advisories.

## 8. Verification and acceptance

### Planning evidence

- `python authority/tools/contract_manifest.py verify --root authority` and `python authority/tools/generate_canon.py verify --root authority` returned `VALID`. The authority suite returned `304 passed in 18.02s` with `python -m pytest -q` from `authority/` using a Python environment with the release validation dependencies.
- The baseline audit exited 1 with the three advisories in §3. The candidate audit exited 0 with `No retired or security advisory packages found`.
- `mix compile --warnings-as-errors` exited 0 and ended with `Generated ticketing app`. Dependencies emitted deprecated `xref` and documentation warnings during compilation.
- `mix ash.codegen --check` exited 0 after `Running codegen for AshPostgres.DataLayer...`. Git showed no changes or new files in `ticketing/priv/repo/migrations` or `ticketing/priv/resource_snapshots`.
- With the repository-supported `PYTHON` override set to an interpreter with the authority validation dependencies, `mix contract.authority` exited 0 with `In-repository canonical authority verified`, and `mix test` exited 0 with `Result: 148 passed` on TEST PostgreSQL 18.6. Before setting that interpreter, the authority command and one test failed because the default Python lacked `jsonschema`. Both passed on rerun without any candidate diff change.
- The repository's `MIX_ENV=dev mix usage_rules.sync --check` exited 0 through TEST environment injection, with no generated skill changes. An earlier invocation with `MIX_ENV=test` reported a Phoenix usage rule diff because that environment excludes `phoenix_live_reload`. The DEV Mix task does not require a DEV database connection.

### Owner-approved sequence for TICK-91

On 2026-12-04 the owner authorized a one-off override of the [WORKFLOW Stage 7](../WORKFLOW.md#stage-7--post-merge-readiness-gate) order for TICK-91 only. TICK-92 branches from `main`, goes READY under the Master Gate and merges before planning PR #79. TICK-92 must pass every required check on its exact head and receive a fresh independent Sol `PASS` for that head before the Master Gate merges it.

After the Master Gate verifies patched `main`, update PR #79 from that baseline, rerun the required checks and obtain fresh independent review and Master Gate review before merge. The override applies only to the Stage 7 order. Every required check still applies. The owner granted no required-check exception.

### TICK-92 implementation record

TICK-92 merged on 2026-12-04 as [PR #80](https://github.com/Carpe-Diem-Media/ticketing/pull/80), head `66ca2450e3e4ebffe3009fcf43f5952f75effc33`, merge commit `7fe7e02eb30db7a1c139138a4c2dc28a02604422`. The merged `ticketing/mix.lock` SHA-256 is `b2cf9eab9c50f144d4c39ba3fe774d32bdf4b2d7c115d9b1e35f16992e939621`.

The implementation head passed `CI / bootstrap` with a clean `mix hex.audit` and passed `CI / check_types`. The Master Gate recorded a fresh independent Sol `PASS` for the same head. [Implementation CI run 47289703892](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47289703892)

### Implementation acceptance

1. Refresh and verify main, installed authority, tracer, approved packet, live Plane scope and upstream advisory/retirement data. Check the full dependency graph and exact diff. Keep changes to the three specified lock entries. Run `git diff --check`.
2. Run `mix deps.get --check-locked`, fresh unsuppressed `mix hex.audit`, `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix ash.codegen --check`, `mix contract.authority` and the authority validators. Check the migration and resource snapshot paths and UsageRules sync for drift. Stop on any required change outside the file allowance and return it to the Master Gate.
3. Run the full existing `mix test` suite through DevCore TEST with an isolated partition. Confirm coverage of Identity liveness and authorization, Event creation and rollback, tenant-context cleanup and runtime-role RLS. Record focused evidence where the full suite output does not identify the relevant regressions. Run `mix precommit`, `mix check` and `mix check.types` under repository-supported isolation. Preserve the CI PostgreSQL 18.7 acceptance run. Workstation 18.6 is feasibility evidence under the documented temporary MAINT-02 skew.
4. Require both fresh green exact-head `CI / bootstrap` and `CI / check_types`, plus applicable authority checks. Independent review and the Master Gate verify exact candidate scope, authority, clean audit, generated artifacts, test evidence and any outstanding findings.

## 9. Proposed Plane structure and handoff

Use TICK-91 as the JIP parent. [TICK-92](https://app.plane.so/symphony-development/browse/TICK-92) is the single atomic implementation child for the three-entry lockfile update. Apply the §8 sequence and verify the dependency graph and all other readiness gates. Link the verified fix as the prerequisite for refreshing PR #77 and for the affected T0-02A readiness work, subject to the Master Gate's graph review. Context Docs are this JIP, `ticketing/AGENTS.md`, `ticketing/docs/platform/runtime.md` and `ticketing/docs/platform/testing-and-quality-gates.md`.

Documentation impact for this planning PR is **CREATE** `planning/jips/JIP-T0-SEC-05_v0.1.0.md`. After verified implementation merge, **UPDATE** `ticketing/docs/platform/runtime.md` and `ticketing/docs/platform/testing-and-quality-gates.md` and **CREATE** `ticketing/docs/handoffs/JIP-T0-SEC-05.md`. Other implementation documentation is **UNAFFECTED**. Reconcile the runtime references in `planning/jips/JIP-T0-02A_v0.2.2.md` and `planning/specs/SPEC-T0-02A_v0.1.1.md` separately on PR #77 through its own review gate.

## 10. Definition of Done

The single child meets §8, passes independent exact-head review and the Master Gate and merges under applicable authorization. Verify actual merged main, the exact lock, the clean global audit and the required checks before lifting downstream blockers. Complete the documentation and handoff against that merged SHA. Record the verified evidence and links in TICK-91 before closeout.

## 11. Owner approval record

1. Approved the targets in §4, the lockfile-only boundary and the verification requirements for TICK-92.
2. Accepted the narrow T0-02A baseline maintenance disposition in §6, including downstream runtime reference refresh and re-verification before READY.
3. Authorized the TICK-91-only Stage 7 sequence in §8. All required checks and review gates apply.

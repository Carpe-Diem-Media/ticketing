# JIP-T0-MAINT-02 implementation handoff

> Nature and status: DERIVED IMPLEMENTATION DOCUMENTATION and frozen closeout evidence, not product authority.
>
> Last verified implementation main SHA: `1dc6827d434a57c0ab6271b23934069926e467a4`
>
> Governing JIP: [JIP-T0-MAINT-02 v0.1.0](../../../planning/jips/JIP-T0-MAINT-02_v0.1.0.md); Plane parent TICK-69, implementation TICK-84 and related work item TICK-85.
>
> Governance [PR #72](https://github.com/Carpe-Diem-Media/ticketing/pull/72) merged at `7b82ab3e8625f54c6833d438be6ec3abc68be48b`. Baseline [PR #73](https://github.com/Carpe-Diem-Media/ticketing/pull/73), head `5d689416a76c008ba44d77fe27896ed43ac256ea`, merged at `f439ec286df52cf436aa576c3f6bd06125f2a707`.

## Baseline change

PR #73 changed three files:

- `.github/workflows/ci.yml` pins the disposable CI service to `postgres:18.7-alpine`.
- `AGENTS.md:262` sets the approved T0-00 PostgreSQL baseline to 18.7.
- `ticketing/test/ticketing/platform/tenant_context_test.exs:150` asserts `server_version =~ ~r/^18\.(6|7)(?:\s|$)/`. The owner approved this third file after the JIP §5 literal inventory missed the regex form. The assertion accommodates the temporary workstation exception.

## Verification evidence

The [exact-head CI run 47085106405](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47085106405) passed bootstrap and `check_types`. Its service used image digest `sha256:0115267ab5a509022df9319c77be365cef335adb71556c75f60f5360ee247e71`, and the server startup banner reported PostgreSQL 18.7. The run recorded 119 tests passed, 26 partitioned tests passed, a clean `mix hex.audit`, and Dialyzer with zero errors. The [review record](https://github.com/Carpe-Diem-Media/ticketing/pull/73#issuecomment-7375377590) records exact-head local `mix precommit` with 119 tests passed on workstation TEST 18.6. Authority verification reported 58 contracts and 56 CANON pins VALID in [run 47085106452](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47085106452).

Post-merge main [CI run 47087586533](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47087586533) passed bootstrap and `check_types` at `f439ec286df52cf436aa576c3f6bd06125f2a707`. [Authority checks run 47087586358](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47087586358) passed on the merged candidate.

## Workstation and downstream follow-up

The owner approved a 14-day skew exception under JIP §11. Workstation-owned dev-core shared DEV and TEST were observed at 18.6 and may remain there until 2026-12-17. The owner performs the upgrade; the orchestrator then repeats the constrained TEST version check. At expiry without upgrade evidence, the risk returns to the owner. TICK-86 tracks tightening the version assertion to accept only 18.7 when sanitized TEST 18.7 evidence is available after the owner's workstation upgrade, or when the skew exception expires on 2026-12-17, whichever comes first. TICK-87 tracks the deployment and persistent-environment 18.7 owner follow-up. Deployed versions remain unknown until the owner supplies evidence.

TICK-73 remains gated on this closeout and TICK-72, along with the applicable freshness and dependency checks. On 2026-12-03, the orchestrator carried the JIP §7 item 3 acceptance refinement into TICK-74's live Plane acceptance criteria. On PostgreSQL 18.7, through the approved Ash interfaces and the constrained runtime role under FORCE RLS, both dedupe and cursor upsert paths must prove same-tenant behavior and deny cross-tenant reads or mutations, including missing-tenant denial. Local 18.6 evidence does not satisfy this requirement.

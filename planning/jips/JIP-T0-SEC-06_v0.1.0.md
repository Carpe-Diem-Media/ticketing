# JIP-T0-SEC-06 v0.1.0

**APPROVED** on 2026-12-12. The owner approved revision 3 and the one-time sequence on [TICK-102](https://app.plane.so/symphony-development/browse/TICK-102), decision record `4dae6183-3033-42e5-9e59-6d112fdccc41`. The independently reviewed Plane description has SHA-256 `649dbb0da6750028ccea5f670938c0b3529749c1592d4ec82afd9f8915c7864e` including the trailing newline from `jq -r .description_html`.

Restore the mandatory dependency audit so T0 can proceed. The security update and its generated reference correction form one change.

## Baseline and authority

The implementation baseline is `Carpe-Diem-Media/ticketing` at `3b0f7d53405653d5ef92d8c8bf8daa9a813d9823`. The last contracts commit is `a2dda0ec7872ba253934e7bb4a73074fe1be0fea`. CANON-1 2.0.23, manifest SHA-256 82715160dc4bdf012ca855b4e471d4b71018e485df437f830f5dc7dc3cd4b6f8. The [roadmap](../../authority/planning/ROADMAP.md) and [T0 tracer](../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) remain active. Preserve TEN-1 2.1.0, IAM-1 4.2.0, IAM-2 1.5.0, EVT-1 3.0.0, EVT-2 3.1.1, ERR-1 2.0.1, OBQC-1 2.4.0, DATA-1 2.0.3 and LOCKS-1 3.0.0. JIP-T0-02A v0.2.2, SPEC-T0-02A v0.1.1 and JIP-T0-02B v0.1.1 must be rechecked before resumption.

## Why this blocks delivery

[PR #92 bootstrap](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/48884172256/job/150333389318) and local `mix hex.audit` exited 1 on unchanged main dependencies. The nine findings include a high-severity Phoenix advisory. Review the EEF and OSV records in the table before execution.

The five-package minimum passing the local advisory feed uses Ash 3.40.1. Reject that option because [Ash 3.41.0](https://github.com/ash-project/ash/blob/v3.41.0/CHANGELOG.md) also fixes 140442, 146940, 146747, 146411 and 137156. The changes affect denied reads before transaction hooks, tenant filters, runtime checks and update policies. The baseline DeliveryEntry preparation uses `around_transaction`. A passing audit alone cannot establish compatibility.

## Approved scope

One implementation child updates exactly seven entries in `ticketing/mix.lock` and regenerates one reference.

| Package | Baseline | Approved | Advisories |
| --- | --- | --- | --- |
| `ash` | 3.39.1 | [3.41.0](https://hex.pm/api/packages/ash/releases/3.41.0) | [CVE-2026-118894](https://cna.erlef.org/cves/CVE-2026-118894.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-118894)), [CVE-2026-137446](https://cna.erlef.org/cves/CVE-2026-137446.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-137446)), [CVE-2026-141127](https://cna.erlef.org/cves/CVE-2026-141127.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-141127)) |
| `ecto` | 3.14.3 | [3.15.0](https://hex.pm/api/packages/ecto/releases/3.15.0) | Compatibility only |
| `ecto_sql` | 3.14.0 | [3.15.0](https://hex.pm/api/packages/ecto_sql/releases/3.15.0) | Compatibility only |
| `phoenix` | 1.8.17 | [1.8.18](https://hex.pm/api/packages/phoenix/releases/1.8.18) | [CVE-2026-121807](https://cna.erlef.org/cves/CVE-2026-121807.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-121807)) |
| `phoenix_live_view` | 1.2.15 | [1.2.16](https://hex.pm/api/packages/phoenix_live_view/releases/1.2.16) | [CVE-2026-144442](https://cna.erlef.org/cves/CVE-2026-144442.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-144442)) |
| `decimal` | 3.2.0 | [3.2.1](https://hex.pm/api/packages/decimal/releases/3.2.1) | [CVE-2026-137152](https://cna.erlef.org/cves/CVE-2026-137152.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-137152)) |
| `hpax` | 1.1.0 | [1.1.1](https://hex.pm/api/packages/hpax/releases/1.1.1) | [CVE-2026-129527](https://cna.erlef.org/cves/CVE-2026-129527.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-129527)), [CVE-2026-139970](https://cna.erlef.org/cves/CVE-2026-139970.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-139970)), [CVE-2026-144493](https://cna.erlef.org/cves/CVE-2026-144493.html) ([OSV](https://api.osv.dev/v1/vulns/EEF-CVE-2026-144493)) |

Ash requires Ecto `~> 3.15` and the old Ecto SQL requires Ecto `~> 3.14.0`. The resolver rejected retaining that pair. In an isolated copy with the unchanged manifest, `mix deps.get --check-locked` and `mix hex.audit` passed with only those seven changes. Scratch lock SHA-256 c6c47428a518356edeafdf78ee753e161fefe00969d4e7d7276ed0aba973dcd5. This proves resolution only.

An isolated DEV `mix usage_rules.sync --check` identified only `.agents/skills/phoenix-framework/references/phoenix/ecto.md`. Regenerate the Phoenix `validate_number/2` to `validate_number/3` documentation correction. No manual changes to skills. Compilation in the scratch project passed. The child must pass application tests on the approved versions.

## Compatibility and regression evidence

Revision 3 addresses the independent review of the first draft. The five additional Ash fixes come from the tagged changelog. Their individual affected ranges were unavailable at review. No claim of application exposure follows from those release notes alone.

ADOPT Ash 3.41.0 with the retained AshPostgres 2.16.0, AshOban 0.10.3 and Oban 2.24.2. The new denied-read ordering runs policy checks before `around_transaction`. `DeliveryEntry.prepare/2` requires the same private `ash_oban?` marker as the `read_for_delivery_recovery` policy, plus verified job and tenant identity, before installing its sanitizing hook. The generated lookup provides that marker. No supported denied read relying on that hook was identified. Run `generated_delivery_worker_test.exs` to prove malformed bindings cause no tenant transaction, valid reads stay on the correct tenant and primary, rejected final lookups preserve cancellation, and errors and timeout diagnostics stay bounded. Run `sanitizing_oban_engine_test.exs` and `enqueue_test.exs` to check retry identity, persisted errors, duplicate handling and rollback across the same adapter and job engine.

ADOPT [Ecto 3.15.0](https://github.com/elixir-ecto/ecto/blob/v3.15.0/CHANGELOG.md). The change to implicit transactions for embed-only writes does not replace Ticketing's explicit Ash transactions. Main has no application `embeds_one`, `embeds_many` or `cast_embed` declarations. DateTime casts and query generation can affect persisted session expiry, tenant filtering and worker timing. Under the constrained runtime role run `tenant_context_test.exs`, `create_event_transaction_test.exs` and `occurrence_admission_policy_test.exs`. Require tenant cleanup on backend reuse, liveness after waiting, whole-pair races, rollback, serialization conflicts, lock timeouts, typed commit failures and no leaked error text.

ADOPT [Ecto SQL 3.15.0](https://github.com/elixir-ecto/ecto_sql/blob/v3.15.0/CHANGELOG.md). Stricter migration column options and PostgreSQL JSON and operator fixes require fresh migration replay on isolated PostgreSQL 18.7 CI with unchanged Postgrex 0.22.4, no snapshot drift, and real FORCE RLS, cursor and job storage tests. Reject migration failures or semantic drift. No new migration callbacks, encryption types, adapter read-only mode or other new capabilities. DEFER those features. Phoenix and LiveView keep their existing routes and rendering boundaries. Exercise web controller tests and asset build. Decimal and HPAX remain existing dependencies, with no new money semantics or transport configuration. Check their full graph and audit. Scratch results on local PostgreSQL 18.6 cannot replace the 18.7 CI gate.

## Decisions and boundaries

- **CONTRACT_LOCKED** — Preserve Ash domain/action ownership, actor and tenant validation, RLS, lifecycle, event identity and financial semantics, locking, idempotency, rollback, errors and observability. No new actions, migrations, persistence, event producers, jobs, handlers, public APIs, UI or infrastructure.
- **IMPLEMENTATION_LOCKED** — Apply the specified seven changes and their verified generated reference only. Preserve `mix.exs`, Elixir 1.20.4, OTP 29.1.2, AshPostgres, AshOban, Oban, Postgrex and all other locks. ADOPT the seven stable releases for security and compatibility only. DEFER new framework features. Store Blueprint and LiveFrames are NOT_APPLICABLE to this maintenance decision.
- **IMPLEMENTATION_FREE** — Choose the scratch resolver method and test partition.

No product authority gap identified. Stop on any further drift, changed behavior or unsatisfied evidence and return for review.

## Execution and verification

Plane parent [TICK-102](https://app.plane.so/symphony-development/browse/TICK-102) has one atomic implementation child, [TICK-103](https://app.plane.so/symphony-development/browse/TICK-103). The child requires independent dependency review and Master Gate readiness clearance.

Read this packet, `planning/WORKFLOW.md`, `ticketing/AGENTS.md`, `ticketing/docs/platform/runtime.md`, `ticketing/docs/platform/testing-and-quality-gates.md` and `ticketing/docs/platform/tenancy-and-authorization.md`.

The baseline audit fails on nine advisories. Verify exact diff and package provenance, locked resolution and a fresh unsuppressed audit. Run `devcore-project doctor` and use an isolated TEST partition. Run `mix precommit`, `mix check` and `mix check.types`. Require clean UsageRules, format, compilation, authority, Ash codegen, migrations, Credo, Sobelow and asset checks. Prove role-constrained RLS and tenant cleanup, expired-session denial, admission-policy races and rollback, signed worker identity and denied-read handling, timeout, sanitized diagnostics and web regression. No privilege changes. Require fresh Sol PASS, Master Gate inspection, bootstrap on PostgreSQL 18.7, check_types and applicable authority CI on each exact candidate. Reject an incompatible update. Reverting the atomic change restores the security blocker. No waiver of required checks.

## One-time sequence

The owner approved a change to [Stage 7](../WORKFLOW.md#stage-7--post-merge-readiness-gate) for SEC-06 only. TICK-103 may branch from verified main and merge before the planning PR. Verify patched main and CI, then base the planning PR on that verified commit. Both PRs require all applicable checks, independent exact-head review and Master Gate approval. No check is waived.

## Documentation impact

CREATE `planning/jips/JIP-T0-SEC-06_v0.1.0.md` after review, UPDATE `ticketing/docs/platform/runtime.md` and `ticketing/docs/platform/testing-and-quality-gates.md` and CREATE `ticketing/docs/handoffs/JIP-T0-SEC-06.md` at closeout. Verify merged main, CI and lock before closing the child and parent. Refresh TICK-77 against patched main and rerun its complete checks and independent review before considering TICK-78.

## Implementation evidence

[TICK-103](https://app.plane.so/symphony-development/browse/TICK-103) merged through [PR #93](https://github.com/Carpe-Diem-Media/ticketing/pull/93) after independent review and Master Gate approval of `4886ee105026b4a0295cf8d470555d131bd42aab`. The resulting main commit `15ee5f931efdccb9f889f3e99cb388cf2c974b50` has the same tree and lock digest as the reviewed change. It is the base for this planning PR.

[Candidate CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/48889103339) and [merged-main CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/48891109496) passed bootstrap and `check_types`. Both runs used PostgreSQL 18.7, found no retired packages or security advisories and passed 255 full-suite tests and 26 partition tests. TICK-102 retains the documentation and downstream freshness checks.

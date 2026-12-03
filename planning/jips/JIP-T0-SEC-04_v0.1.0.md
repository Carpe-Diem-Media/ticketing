# JIP-T0-SEC-04 v0.1.0

- Status: **APPROVED**, owner decision 2026-12-03. Implementation readiness, CI, merged-main verification and merge gates remain open; see §11.
- Date: 2026-12-03
- Plane: [TICK-80](https://app.plane.so/symphony-development/browse/TICK-80), Planning
- Active increment: T0 security prerequisite before T0-02A execution proceeds
- Approval: Owner approved on 2026-12-03; see §11.

## 1. Objective and decision requested

Restore Ticketing's Hex audit gate by resolving all eleven advisories reproduced on current main. TICK-80's existing Plug-only scope covers one finding. Recommend making TICK-80 the JIP parent of one atomic implementation child with six security-required updates and one compatibility-required update. This packet is the proposed scope for review.

Owner approval would authorize only the seven package versions in §4 and the Ash requirement change needed to express that baseline. Any necessary additional dependency, generated artifact, application behavior, schema, configuration, or tooling change returns to the control tower for a scope decision. Approval neither dispatches the work item nor authorizes a merge. Scope approval, READY, independent exact-head review, and merge authorization each have their own gate.

## 2. Freshness and authority

`git fetch origin main` verified GitHub `main` at `dedb26fa1507b7f8b53e35afcb5a08ae7ae803b6` on 2026-12-03. That commit includes PR #62, which installed the T0-02A derivative spec. The last commit touching the installed contracts is `96e7b97c33e21ec2f9e1ef2a41cb13588be2a3b5`. Manifest and CANON verification passed against main's artifacts. Installed CANON-1 is **2.0.20** (58 active releases, 56 pins).

| Baseline file | Git blob SHA |
| --- | --- |
| `AGENTS.md` | `169e6b99cb699c4faeaa89892bf82b8199b2d86d` |
| `planning/WORKFLOW.md` | `0b3599281587dba0dde7576e46b8f7e19221b269` |
| `ticketing/AGENTS.md` | `020b5dfe8900d65b3ff83e89c0c37a5b8c7a2614` |
| `authority/AGENTS.md` | `296e1799d52c1f71f711e82a04147cb4f5111726` |
| `authority/planning/ROADMAP.md` | `6c7d6cd09f79eb12803ac1032089cfaa304c6921` |
| `authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md` | `d018703915cff95fb4bf30b02e117b0e2ab0b9fd` |
| `authority/contracts/manifest.json` | `88acda4a454bae2efaf8c23889f414b17c10d926` |
| `ticketing/mix.exs` | `e579fbc767e937f774db6efe4027622771f5c49c` |
| `ticketing/mix.lock` | `f7dbcf86f191cf780086ca3e7ce39e4f1b7d8d3e` |
| `.tool-versions` | `8dfeb9e0135ff2a2e772e572a69aa440c8316349` |

The active T0 tracer governs the pending-sale path. The regression boundary for this prerequisite is the merged T0-01 organizer-to-draft Event path under CANON-1 2.0.20, TEN-1 2.0.1, IAM-1 4.2.0, SEC-1 3.5.0 and EVT-2 3.1.0, as recorded in the installed contract manifest. JIP-T0-02A v0.2.1 and SPEC-T0-02A v0.1.0 govern dependent execution. Their decisions under EVT-1 3.0.0 and OBQC-1 2.2.0 remain binding. This JIP supplies no new canonical decisions.

## 3. Security evidence

On a byte-matching copy of main's project and lock, DevCore DEV invoked `mise exec -- mix hex.audit`. It exited 1 with eleven findings across six packages and zero retirement findings. Severity below follows Hex audit. Fixed floors come from the Hex affected ranges in the linked OSV API records. The minimum column uses the currently installed release line where there are multiple maintenance branches. The Hex package API supplied the newest stable release and retirement records on 2026-12-03. The incumbent, applicable floor and latest stable in each row had no retirement marker.

| Advisory and severity | Current package | Published fixed floors | Minimum on current line or its forward continuation | Latest stable |
| --- | --- | --- | --- | --- |
| [EEF-CVE-2026-124283](https://api.osv.dev/v1/vulns/EEF-CVE-2026-124283), HIGH | ash 3.37.6 | 3.38.0 | 3.38.0 | [3.39.0](https://hex.pm/api/packages/ash) |
| [EEF-CVE-2026-126333](https://api.osv.dev/v1/vulns/EEF-CVE-2026-126333), HIGH | ash 3.37.6 | 3.39.0 | 3.39.0 | 3.39.0 |
| [EEF-CVE-2026-135701](https://api.osv.dev/v1/vulns/EEF-CVE-2026-135701), HIGH | ash 3.37.6 | 3.39.0 | 3.39.0 | 3.39.0 |
| [EEF-CVE-2026-137159](https://api.osv.dev/v1/vulns/EEF-CVE-2026-137159), MEDIUM | ash 3.37.6 | 3.39.0 | 3.39.0 | 3.39.0 |
| [EEF-CVE-2026-120299](https://api.osv.dev/v1/vulns/EEF-CVE-2026-120299), LOW | ash 3.37.6 | 3.38.1 | 3.38.1 | 3.39.0 |
| [EEF-CVE-2026-133555](https://api.osv.dev/v1/vulns/EEF-CVE-2026-133555), HIGH | db_connection 2.10.2 | 2.10.3 | 2.10.3 | [2.10.3](https://hex.pm/api/packages/db_connection) |
| [EEF-CVE-2026-128361](https://api.osv.dev/v1/vulns/EEF-CVE-2026-128361), HIGH | phoenix 1.8.16 | 1.5.16, 1.6.18, 1.7.25, 1.8.17 | 1.8.17 | [1.8.17](https://hex.pm/api/packages/phoenix) |
| [EEF-CVE-2026-129344](https://api.osv.dev/v1/vulns/EEF-CVE-2026-129344), HIGH | phoenix 1.8.16 | 1.5.16, 1.6.18, 1.7.25, 1.8.17 | 1.8.17 | 1.8.17 |
| [EEF-CVE-2026-126334](https://api.osv.dev/v1/vulns/EEF-CVE-2026-126334), MEDIUM | phoenix_live_view 1.2.13 | 1.0.20, 1.1.34, 1.2.14 | 1.2.14 | [1.2.15](https://hex.pm/api/packages/phoenix_live_view) |
| [EEF-CVE-2026-117678](https://api.osv.dev/v1/vulns/EEF-CVE-2026-117678), MEDIUM | idna 7.1.0 | 8.0.0 | 8.0.0 | [8.0.0](https://hex.pm/api/packages/idna) |
| [EEF-CVE-2026-120287](https://api.osv.dev/v1/vulns/EEF-CVE-2026-120287), MEDIUM | plug 1.20.3 | 1.20.4 | 1.20.4 | [1.20.4](https://hex.pm/api/packages/plug) |

Every finding has a published patched Hex release. All eleven clear in the isolated seven-change resolution. Lockfile exposure alone establishes the remediation requirement. The application reachability assessment below determines which behavior needs particular regression attention.

## 4. Minimum forward resolution

S is security-required. C is compatibility-required. E is elective. The recommended resolution is **S6 / C1 / E0**. Hex reported no retirement or advisories for this lock.

| Package | Base to candidate | Class | Reason |
| --- | --- | --- | --- |
| [ash](https://hex.pm/api/packages/ash/releases/3.39.0) | 3.37.6 → 3.39.0 | S | The three latest Ash findings require 3.39.0. Both 3.37.x and 3.38.x leave findings open. |
| [db_connection](https://hex.pm/api/packages/db_connection/releases/2.10.3) | 2.10.2 → 2.10.3 | S | Postgrex 0.22.4 accepts DBConnection `~> 2.9`. |
| [phoenix](https://hex.pm/api/packages/phoenix/releases/1.8.17) | 1.8.16 → 1.8.17 | S | One patch addresses both findings and fits the existing Phoenix requirement. |
| [phoenix_live_view](https://hex.pm/api/packages/phoenix_live_view/releases/1.2.15) | 1.2.13 → 1.2.15 | S | Latest stable release. It carries the 1.2.14 runtime fix, restores generated client type declarations and has identical Hex requirements. |
| [plug](https://hex.pm/api/packages/plug/releases/1.20.4) | 1.20.3 → 1.20.4 | S | First release with corrected multipart byte accounting. |
| [idna](https://hex.pm/api/packages/idna/releases/8.0.0) | 7.1.0 → 8.0.0 | S | First published fix. This requires crossing a major version. |
| [swoosh](https://hex.pm/api/packages/swoosh/releases/1.30.0) | 1.29.3 → 1.30.0 | C | 1.29.3 requires idna below 8.0.0. 1.30.0 is the first forward release and allows idna below 9.0.0. The existing Swoosh requirement accepts it. |

Six vulnerable packages establish a six-lock lower bound. Swoosh is a seventh required change because its existing declaration excludes the only patched idna line. Ash's `~> 3.37.6` is the only manifest requirement that prevents the seven-lock set. Use `~> 3.39` to allow later compatible 3.x releases. The floor is 3.39.0 and the proposed lock selects that exact tested resolution.

[AshPostgres 2.16.0](https://hex.pm/api/packages/ash_postgres/releases/2.16.0) and [Ash SQL 0.8.9](https://hex.pm/api/packages/ash_sql/releases/0.8.9) accept Ash `~> 3.37 and >= 3.37.6`. [AshPhoenix 2.3.26](https://hex.pm/api/packages/ash_phoenix/releases/2.3.26) accepts Ash 3.39.0, Phoenix 1.8.17 and LiveView 1.2.15. The resolver kept all three, along with Spark 2.7.10, Ecto 3.14.3, Ecto SQL 3.14.0, Postgrex 0.22.4, Bandit 1.15.0 and the rest of the prior lock. Ash SQL 0.9.0, Ecto and Ecto SQL 3.15.0, and Postgrex 0.23.0 are available. Keep the existing integration versions for this patch.

### Dry-run record

Ran in a disposable archive of fetched main, with DevCore environment injection from the shared project root:

```sh
devcore-project run dev -- bash -c 'cd "$1/ticketing" && mise exec -- mix deps.get && mise exec -- mix hex.audit' bash "$scratch"
```

The initial baseline fetch preserved the main lock exactly. An earlier trial with temporary exact pins and `mix deps.update ash phoenix phoenix_live_view swoosh db_connection idna plug` audited clean and upgraded five additional packages. Each was **E** and is excluded:

| Package | First trial only | Class |
| --- | --- | --- |
| finch | 0.24.0 → 0.25.0 | E |
| igniter | 0.8.5 → 0.8.6 | E |
| lazy_html | 0.1.14 → 0.1.16 | E |
| reactor | 1.0.7 → 1.0.8 | E |
| rewrite | 1.3.0 → 1.3.1 | E |

For the revised trial, start each run with the exact main lock and the pinned toolchain. In the scratch manifest, change only the Ash requirement. Run from the repository root.

```sh
devcore-project run dev -- bash -c 'cd "$1/ticketing" && mise exec -- mix deps.unlock ash phoenix phoenix_live_view swoosh db_connection idna plug && mise exec -- mix deps.get && mise exec -- mix hex.audit' bash "$scratch"
```

Both `~> 3.39.0` and the proposed `~> 3.39` resolved to byte-identical locks. The lock diff against main changed exactly ash 3.39.0, db_connection 2.10.3, phoenix 1.8.17, phoenix_live_view 1.2.15, plug 1.20.4, idna 8.0.0 and swoosh 1.30.0. The SHA-256 was `6ebd269d5d6cb1141160b93f8113ec83b4bc624418bedfab3a88473303c7b195`. Both global Hex audits exited 0. Compilation, codegen, runtime compatibility and CI for the dependency candidate are implementation gates.

## 5. Application exposure at the baseline

Read-only inspection covered tracked `ticketing/lib`, `ticketing/config`, migrations and the relevant tests. Reachability is a source assessment. Deployment overrides and reachable upstream development-tool internals remain outside this assessment.

| Advisory | Current path and conclusion |
| --- | --- |
| 124283, Ash keyset | Ash sets `default_page_type: :keyset` in `ticketing/config/config.exs:10–15`. The tracked action declarations enable no pagination and accept no cursor input. The Identity liveness reads take IDs and use fixed filters, for example `ticketing/lib/ticketing/identity/session.ex:40`. The production router exposes the home controller at `ticketing/lib/ticketing_web/router.ex:22`. |
| 126333, Ash inverted runtime checks | No `forbid_if` or `authorize_unless` in application policy declarations. Identity uses actor-filtered `forbid_unless`, for example `ticketing/lib/ticketing/identity/org_membership.ex:53`. Event and its authorization helper use `authorize_if` with `SimpleCheck` modules at `ticketing/lib/ticketing/events/event.ex:66` and `ticketing/lib/ticketing/identity/authorization.ex:39`. No matching app policy path identified. |
| 135701, Ash runtime record attributes | Session has a narrowed select including `user_id`, the actor-filter field (`ticketing/lib/ticketing/identity/session.ex:45`, `:69`). Its policy is an expression filter. The two custom checks are strict `SimpleCheck` modules (`ticketing/lib/ticketing/events/checks/trusted_session_actor.ex:4`, `ticketing/lib/ticketing/identity/checks/can_create_event.ex:4`). The governed Event entry point creates a record (`ticketing/lib/ticketing/events.ex:10`). No record-dependent runtime check on a narrowed result or update/destroy path was found. |
| 137159, Ash bulk related reads | No application `Ash.bulk_update` or `Ash.bulk_destroy` path found. Event persistence is a governed single create (`ticketing/lib/ticketing/events.ex:18`, `:29`). |
| 120299, Ash Keyword input | No `Ash.Type.Keyword` or `:keyword` resource input found. The reviewed action declarations include `ticketing/lib/ticketing/events/event.ex:48` and `ticketing/lib/ticketing/identity/session.ex:40`. |
| 133555, DBConnection Stream | DBConnection is transitively present through Postgrex (`ticketing/mix.lock:52`). No app path accepts or enumerates externally supplied DBConnection stream structs. The production router and parser configuration accept ordinary HTTP inputs (`ticketing/lib/ticketing_web/router.ex:22`, `ticketing/lib/ticketing_web/endpoint.ex:51`). |
| 128361, Phoenix Presence | Endpoint registers the LiveView and conditional development reload sockets (`ticketing/lib/ticketing_web/endpoint.ex:14`, `:36`). No app Phoenix Presence module or tracking action takes a client-controlled Presence key. |
| 129344, Phoenix serializer | LiveView WebSocket and LongPoll are configured (`ticketing/lib/ticketing_web/endpoint.ex:14`). No application channel or binary shared-topic broadcast was found. Socket availability alone leaves the required broadcast path unestablished. |
| 126334, LiveView hooks | Public router uses a controller (`ticketing/lib/ticketing_web/router.ex:22`). Development-only LiveDashboard is mounted at `:34–46`. Ticketing defines no protected production `live_session` or app route-level `on_mount` authorization. The production IAM hook bypass is unestablished. Verify the existing development dashboard mount separately. |
| 117678, idna | Swoosh is the locked idna consumer (`ticketing/mix.lock:63`). Swoosh calls `:idna.utf8_to_ascii/1` on the domain during email address rendering. Ticketing uses the local mail adapter by default (`ticketing/config/config.exs:70`) and exposes a development mailbox preview. The source review found no app-facing send path carrying untrusted hostnames. |
| 120287, Plug multipart | **Reachable at the endpoint.** Multipart parsing is enabled on `ticketing/lib/ticketing_web/endpoint.ex:51–54`, ahead of session and router dispatch at `:58–59`. It can consume request resources without an upload action or authenticated route. |

### T0-01 regression boundary

Keep the persisted membership, session, actor and role proof sequence intact. The Event domain supplies actor, tenant and `authorize?: true` to the action in one tenant transaction (`ticketing/lib/ticketing/events.ex:10–34`). Global User and tenant membership, Session, role assignment and Event ownership remain with their existing Ash domains and actions. Tenant RLS remains forced on the three Identity tenant tables and Event (`ticketing/priv/repo/migrations/20261025200030_tick25_identity_resources.exs:89,113,137`, `ticketing/priv/repo/migrations/20261026132000_tick26_events.exs:38`). RLS covers the tenant boundary. Same-tenant actor and role rules still depend on Ash. Verify both layers, including the constrained runtime role. No currently reachable HIGH Ash bypass was identified in this source review.

## 6. Upgrade impact and capability decisions

- **Ash / ADOPT as prerequisite.** 3.37.7 through 3.39.0 changes keyset representation, Keyword casting, runtime policy facts and record attributes, related reads for atomic bulk writes, and atomic/generic transaction behavior. The releases also add authorization tracing and expression validations. Ticketing retains its action and policy DSL, SimpleSat, current cursor posture and event ownership. Changes around generic action rollback and transaction timeout merit the existing no-partial-write checks. [Ash release range](https://github.com/ash-project/ash/compare/v3.37.6...v3.39.0), [Ash 3.39.0 changelog](https://github.com/ash-project/ash/blob/v3.39.0/CHANGELOG.md)
- **AshPostgres, Ash SQL and AshPhoenix / retain current adoption.** AshPostgres 2.16.0 already includes generator and migration behavior in the merged baseline. It and Ash SQL 0.8.9 have an empty base-to-candidate version range. AshPhoenix 2.3.26 also stays locked. Core DSL and policy changes can still affect Ash compilation, generated guidance or the effective inputs to AshPostgres generation. No published migration requirement surfaced in the selected Ash release notes. Output remains unverified until `mix ash.codegen --check` passes and the snapshot and migration diff is empty. Review UsageRules drift separately. [AshPostgres 2.16.0 changelog](https://github.com/ash-project/ash_postgres/blob/v2.16.0/CHANGELOG.md), [Ash SQL 0.8.9 changelog](https://github.com/ash-project/ash_sql/blob/v0.8.9/CHANGELOG.md)
- **Ash SQL 0.9.0 / DEFER.** Applying query sort and offset to aggregates and adding per-query Repo options expand the persistence regression scope. The seven-package trial resolves cleanly with Ash SQL 0.8.9 and patched Ash. [Ash SQL 0.9.0 changelog](https://github.com/ash-project/ash_sql/blob/v0.9.0/CHANGELOG.md#v090-2026-12-03)
- **Phoenix and LiveView / ADOPT patched releases.** Phoenix changes broadcast dispatch, Presence validation, JSON serializer failure isolation and LongPoll handling. LiveView 1.2.14 tightens join handling and changes component source metadata to relative paths. Version 1.2.15 carries the same runtime code and restores generated client type declarations with identical Hex requirements. Expect no database DDL impact. Fresh asset build, compile and HTTP/WebSocket tests cover current integration. No existing UI composition or generated Phoenix template is in scope. [Phoenix changelog](https://github.com/phoenixframework/phoenix/blob/v1.8.17/CHANGELOG.md), [LiveView changelog](https://github.com/phoenixframework/phoenix_live_view/blob/v1.2.15/CHANGELOG.md), [LiveView release comparison](https://github.com/phoenixframework/phoenix_live_view/compare/v1.2.14...v1.2.15)
- **DBConnection, Plug, idna and Swoosh / ADOPT the minimum set.** Verify normal pool checkout, Event rollback, multipart acceptance and bounded request handling, plus the existing mail/test path. Swoosh 1.30.0 permits idna 8.x and also changes dev mailbox, test assertions and ZeptoMail handling. Ticketing has no configured ZeptoMail adapter in the reviewed baseline. [Swoosh changelog](https://github.com/swoosh/swoosh/blob/v1.30.0/CHANGELOG.md)
- **DEFER independent runtime refresh.** Baseline Elixir 1.20.4 and OTP 29.1.2 have newer stable patches 1.20.5 and 29.1.3. Tailwind wrapper 0.5.2 and binary 4.3.5 are current. Keep PostgreSQL 18.6 as the approved baseline. Upstream has 18.7 on the supported line and 19.0 on the new major. TICK-69 owns database security applicability and any prerequisite decision. [Elixir releases](https://github.com/elixir-lang/elixir/releases/tag/v1.20.5), [OTP tags](https://github.com/erlang/otp/tags), [Tailwind releases](https://github.com/tailwindlabs/tailwindcss/releases/tag/v4.3.5), [PostgreSQL supported releases](https://www.postgresql.org/support/versioning/)
- **DEFER capability additions under SEC-04.** AshOban and Oban are absent here. [AshOban 0.10.3](https://hex.pm/api/packages/ash_oban/releases/0.10.3) allows patched Ash, has an Oban `~> 2.24` dependency, and its package metadata permits the current Postgrex. [Oban 2.24.2](https://hex.pm/api/packages/oban/releases/2.24.2) is the current stable release and its metadata permits Ecto SQL 3.14.0 and Postgrex 0.22.4. Resolve and verify their actual graph under TICK-72 after this baseline merges. No new Ash Signals, Temporal Resources, Ash Storage, AshStateMachine, AshPaperTrail, AshArchival or AshAuthentication use. Reactor remains transitive at 1.0.7. No commerce or frontend implementation calls for Store Blueprint or LiveFrames reuse in this packet.

## 7. Alternatives, scope and rollback

**A. Minimum security-only set (recommended).** Use §4. Approve the two-file implementation boundary, `ticketing/mix.exs` and `ticketing/mix.lock`. Verify unchanged authority, lifecycle and data invariants. The core Ash upgrade and the major idna move are the material risks. The additional Swoosh move is required for idna compatibility. Zero E changes are needed to pass the audit.

**B. Broader refresh.** Align more packages with latest stable, including Ash SQL 0.9.0 and the optional transitive updates in the first trial. Refreshing Ecto/Postgrex, Elixir/OTP or PostgreSQL adds data-layer or infrastructure verification. Each elective change needs its own rationale and scope decision. The seven-change trial clears the observed advisories without those changes. Retain B as a separate governed decision.

**Plug-only.** This clears the reachable parser finding and leaves ten open advisories. It does not restore the dependency gate and is insufficient for TICK-80 completion.

**Decision classes.** Canonical tenancy, actor and authorization, fail-closed errors, resource ownership, single-transaction write and side-effect semantics are `CONTRACT_LOCKED`. The proposed dependency set, existing Ash-native/AshPostgres boundary, RLS design, runtime-role separation and no-migration scope are project decisions. The dependency set becomes `IMPLEMENTATION_LOCKED` only after approval. Scratch resolver mechanics and local test partition names are `IMPLEMENTATION_FREE`. No new `AUTHORITY_GAP` was identified. Unexpected behavior, drift, drift-driven migrations, new advisories, or a need to bypass Ash require a stop and review before extending the work.

**Rollback.** The proposed implementation has no data migration. Before rollout, abandon a failing candidate and keep the advisory blocker visible. After rollout, prefer a forward correction. Any dependency rollback requires another explicitly accepted, audited graph that preserves all applicable patch floors and passes the required checks. Reverting to pre-SEC-04 main would reintroduce known findings. Database resets, downgrade migrations, role changes and infrastructure operations require separate authority.

## 8. Verification and acceptance

Planning evidence observed on 2026-12-03:

- Fetched main and verified the exact scope and contract artifacts. `python authority/tools/contract_manifest.py verify --root authority` and `python authority/tools/generate_canon.py verify --root authority` returned VALID. From `authority/`, `python -m pytest -q` passed **303 tests** using an isolated Python environment with the pinned validation requirements and pytest.
- `mise exec -- mix hex.audit` reproduced eleven findings on main's lock. Both revised unpinned trials returned `No retired or security advisory packages found`.
- The orchestrator inspected the hosted log for PR #66 at head `5cfbe3578dcaadfec3467ef10979c81e88639394`. Its `bootstrap` job failed on the inherited eleven-advisory `mix hex.audit`. The planning diff leaves the lock at main's baseline. [Hosted run 47062094252](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/47062094252)

### Planning merge and readiness

Apply the [SEC-03 §15 planning-artifact precedent](JIP-T0-SEC-03_v0.1.0.md#15-repository-verification-and-merge-gates). On the exact planning head, require the one-file diff, passing planning and authority checks, fresh hosted CI evidence, and independent review. If the sole CI failure is the inherited audit, record it in the PR and Plane and keep the audit and advisory reporting active. The owner's standing merge delegation requires green CI. Only the owner may explicitly authorize a one-off exception for this planning PR. JIP approval and this merge exception are separate decisions. Any additional check failure blocks the exception path.

After the planning PR merges, the control tower verifies the actual main SHA and accepted packet, applicable checks, authority and tracer freshness, and the approved Plane graph. Only after that verification may the dependency-clear implementation child move to READY. Reject merging implementation first because it would start dependency work before its governing planning artifact is verified on main.

### Implementation acceptance

1. Re-fetch main and verify authority, tracer, current Plane dependencies, accepted JIP and current upstream advisory/retirement data. Review the complete two-file diff. Confirm exact seven-package versions, no generated output drift and no unrelated checksum/lock movement. Run `git diff --check`.
2. Run `mix hex.audit` with fresh feeds and no suppressions. Run `mix ash.codegen --check`, `mix contract.authority`, both Python authority validators and the authority test suite. If UsageRules requires a generation change, record the exact output and obtain scope disposition before committing it.
3. Run `devcore-project doctor` before DB-dependent checks. From the project root, use a unique deterministic TEST partition through `devcore-project run test -- env MIX_TEST_PARTITION=<unique_partition> bash -c 'cd ticketing && mise exec -- mix test'`. Run `mix check`, `mix precommit` and `mix check.types` with the same supported TEST isolation for database-dependent operations. Run DEV-only asset acquisition and checks with the corresponding DevCore DEV command. Preserve project test guards.
4. Review focused Identity liveness negatives, Event proof order and rollback, cross-tenant read/write denial, missing-tenant denial and constrained-runtime FORCE RLS tests. Run the existing Bandit HTTP and LiveView WebSocket smoke and check mail rendering. The smoke covers HTTP and WebSocket transport only. Collect the multipart and dashboard evidence below.
5. Require a clean global audit, fresh green exact-head hosted `bootstrap` and `check_types`, and passing applicable authority workflows. Independent review covers authority, Plane readiness, exact diff/base/head, generated artifacts, CI and outstanding findings. The implementation merge also requires Master Gate verification and applicable merge authorization. The planning exception applies to PR #66 only. Verify actual merged main and its audit and checks before clearing downstream dependencies.

### Multipart and development dashboard evidence

Use a local script outside the repository and attach its commands and sanitized output to the implementation PR. This keeps the implementation diff to `ticketing/mix.exs` and `ticketing/mix.lock`.

- Exercise the candidate's multipart parser through a loopback Bandit probe with Ticketing's parser settings. Use an ordinary form with a small text field and a small synthetic file. Assert successful parsing, the exact field value and the uploaded byte count. Use an ordinary well-formed upload just over the effective parser limit to assert HTTP 413 within a fixed request timeout. Record the configured limit, fixture sizes and observed status. Confirm that a subsequent ordinary request succeeds. A local probe can observe the parsed values because Ticketing has no upload route.
- Start the candidate with existing DEV routes using DevCore DEV. Load `/dev/dashboard`, follow the normal redirect to the dashboard home if present, and verify a connected LiveView mount with the dashboard home rendered and no mount error. Record the final path and mount outcome. A 101 response on the generic LiveView socket only proves the transport handshake.

Record the candidate SHA, toolchain and exact commands alongside both results.

## 9. Proposed Plane structure and handoff

- **TICK-80.** Use the existing Planning item as the JIP parent. After independent planning review and explicit JIP approval, decompose it into exactly one atomic seven-package implementation child. Preserve the discovery history. Transfer the existing native block on TICK-71 to the child once the replacement edge is in place, and keep TICK-71 blocked while SEC-04 is open. Propose a native `TICK-72 blocked_by <SEC-04 implementation child>` for graph review. Keep the child non-READY until the §8 post-merge gate passes. Context Docs are this JIP, `ticketing/AGENTS.md`, `ticketing/docs/platform/database.md` and `ticketing/docs/platform/testing-and-quality-gates.md`.
- **TICK-71 / PR #64.** Live state is Blocked and the native TICK-80 edge is confirmed. PR #64 head `e033ed7486f42bbae494d099b3d554d98f261426` had failed bootstrap, one passed check and three unresolved threads. Its PR body records the earlier Plug-only audit failure. Keep dependency changes outside the descriptor PR. Once the security fix is verified on merged main, refresh the branch and rerun exact-head checks and independent review, including the open threads. [PR #64](https://github.com/Carpe-Diem-Media/ticketing/pull/64)
- **PR #63 and PR #65.** #63 records owner acceptance of the T0-02A spec. Its observed head `17110356aab6a6a608f92bad3aa8786baa492ee5` showed four passed checks. Those results do not re-audit today's catalog. #65 documents Plane MCP access. Its head `cb775fd90b5c518d97ac51066574e23b299352f9` showed failed bootstrap and two passed checks. The exact cause for #65 was not independently read from job logs. Neither PR should carry the patch. Refresh required checks against the verified baseline and observe each PR's existing governance gates. If #65 lands first, refresh the effective root AGENTS evidence. [PR #63](https://github.com/Carpe-Diem-Media/ticketing/pull/63), [PR #65](https://github.com/Carpe-Diem-Media/ticketing/pull/65)
- **TICK-72.** Live state is Planning, with no current native `blocked_by` relation. The proposed native blocker is the single SEC-04 implementation child, subject to graph review. Resolve the separately approved AshOban/Oban prerequisites on verified patched main and check spec freshness before READY. Do not clear its downstream TICK-73 or TICK-75 relations. [TICK-72](https://app.plane.so/symphony-development/browse/TICK-72)
- **TICK-67.** The Ecto/Phoenix.HTML maintenance is in main and the old findings did not recur. The tracker still shows Planning. Link the new security work as related after approved decomposition. Preserve TICK-67's separate scope and closeout evidence. SEC-04 does not dispose of the separate incident or PostgreSQL discovery. [TICK-67](https://app.plane.so/symphony-development/browse/TICK-67)

Documentation impact now is **CREATE** `planning/jips/JIP-T0-SEC-04_v0.1.0.md` only. After verified implementation merge, **UPDATE** `ticketing/docs/platform/runtime.md` and `ticketing/docs/platform/testing-and-quality-gates.md`, and **CREATE** `ticketing/docs/handoffs/JIP-T0-SEC-04.md` under the closeout workflow. Other implementation documentation is **UNAFFECTED** by the proposed dependency-only change.

Plane changes remain proposed while this packet is DRAFT. Use §8 for the planning exception, merged-main verification and implementation readiness. Recheck freshness before approval or dispatch if the baseline or advisory catalog changes materially.

## 10. Definition of Done

The single implementation child meets §8, passes independent exact-head review and the Master Gate, and merges under the applicable authorization. Verify the actual merged main SHA, exact package set, clean global audit and applicable CI. Record that evidence in Plane before advancing a downstream item, and verify its own dependencies and freshness.

Close the JIP only after both platform document updates and the SEC-04 handoff listed in §9 have been verified against merged main. The handoff records the exact merged SHA, dependency diff, advisory and runtime evidence, and downstream dependencies. Link the verified closeout documents and checks in TICK-80.

## 11. Owner decision record, 2026-12-03

**Decision.** The owner explicitly approved JIP-T0-SEC-04 v0.1.0 as independently reviewed at planning head `8372415abbe1241f710d61d6047036ce1ce765e6`. The exact seven-package set (ash 3.39.0 with requirement `~> 3.39`, db_connection 2.10.3, phoenix 1.8.17, phoenix_live_view 1.2.15, plug 1.20.4, idna 8.0.0 as S; swoosh 1.30.0 as C), the implementation boundary `ticketing/mix.exs` + `ticketing/mix.lock`, and the §8 acceptance are approved. Recording this changes no technical scope, version or classification.

**Planning-merge exception.** The owner separately authorized a one-off exception: PR #66 alone may merge while `bootstrap` fails solely on the inherited 11-advisory `mix hex.audit`. Any other failing, pending or skipped required check blocks it. The exception does not extend to any other PR. The implementation PR requires a clean global audit and green exact-head CI.

**Provenance.** The owner answered the orchestrator's decision request directly in the orchestration session on 2026-12-03. It is recorded at https://github.com/Carpe-Diem-Media/ticketing/pull/66#issuecomment-7372122716 and in Plane TICK-80 comment 650c8164-278e-479c-be7b-30c5e3093fa1. Independent Sol re-review at 8372415 was PASS WITH NITS.

**Standing delegation.** On 2026-12-03 the owner also granted the orchestrator (Claude Opus) standing merge and Plane authority under a mandatory merge gate. The governance amendment recording it (PR #68) is not yet merged. The implementation child's READY promotion and merge will follow the gate in effect on main at that time.

# JIP-T0-MAINT-02 v0.1.0

- Status: **APPROVED**, owner decision 2026-12-03. Implementation readiness, CI, merged-main verification and merge gates remain open; see §11.
- Date 2026-12-03
- Plane [TICK-69](https://app.plane.so/symphony-development/browse/TICK-69), Planning
- Active increment: T0 PostgreSQL security prerequisite for T0-02A outbox persistence
- Approval: Owner approved on 2026-12-03; see §11.

## 1. Objective and decision requested

Move the approved T0-00 PostgreSQL baseline and disposable CI service from 18.6 to 18.7 before outbox persistence proceeds. PostgreSQL 18.7 fixes a row-security issue relevant to the approved outbox upserts and a pre-authentication restart issue relevant to reachable 18.6 listeners. One implementation child owns the CI pin, baseline declaration and verification. Workstation and deployment operation belong to their infrastructure owners.

The owner approved the scope, chose to wait for SEC-04 before merging this planning artifact, and approved a dated workstation exception under §8; see §11. Scope approval, work item readiness and merge authorization are separate decisions.

## 2. Freshness and authority

Drafted against GitHub `main` `dedb26fa1507b7f8b53e35afcb5a08ae7ae803b6`. Refreshed on 2026-12-03 against `main` `736dae4843810c9b95b728d5d267e7a4e1e92ecb`, after the SEC-04 implementation ([PR #70](https://github.com/Carpe-Diem-Media/ticketing/pull/70)) merged and its post-merge `CI / bootstrap`, including a clean `mix hex.audit`, passed. Between those commits only the SEC-04 JIP, `ticketing/mix.exs`, `ticketing/mix.lock` and generated Ash usage-rules guidance changed; contracts, ROADMAP, tracer, governance files, CI workflow and DevCore allocation are unchanged. Main then advanced to `58bcd9846dae1aff4fb3f8544b31d817135be1aa` when governance [PR #68](https://github.com/Carpe-Diem-Media/ticketing/pull/68) merged. That PR changed only the four governance files and three repository skills and recorded the owner's standing merge delegation; it did not change contracts, ROADMAP, the tracer, the CI workflow, dependencies or DevCore allocation. The blob table below reflects `58bcd98`. The last commit affecting installed contracts is `96e7b97c33e21ec2f9e1ef2a41cb13588be2a3b5`. CANON-1 **2.0.20** selects the suite. The manifest pins the installed inventory and artifact hashes, including the versions relevant to this increment.

- TEN-1 **2.0.1**, IAM-1 **4.2.0**, IAM-2 **1.5.0**, SEC-1 **3.5.0**, ERR-1 **2.0.1** and LOCKS-1 **3.0.0** govern tenant enforcement, actors, authorization, security, errors and concurrency.
- EVT-1 **3.0.0**, EVT-2 **3.1.0**, OBQC-1 **2.2.0** and OBS-1 **2.9.1** govern the existing Event regression boundary and downstream outbox and job work.

Git blob IDs at the refreshed main `58bcd98`:

| File | Blob SHA |
| --- | --- |
| `AGENTS.md` | `5a9a8c94be48548e66761ce331ab63b204b06cc3` |
| `planning/WORKFLOW.md` | `071c00a9865c2c6fa387a40f8640cd867d7132d1` |
| `authority/AGENTS.md` | `df2a061414800e0972999f42d52ad68edf5cf93c` |
| `ticketing/AGENTS.md` | `1163e2a4c85dc598eb7ad241839aeb010ff1e0d2` |
| `authority/contracts/manifest.json` | `88acda4a454bae2efaf8c23889f414b17c10d926` |
| `authority/planning/ROADMAP.md` | `6c7d6cd09f79eb12803ac1032089cfaa304c6921` |
| `authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md` | `d018703915cff95fb4bf30b02e117b0e2ab0b9fd` |
| `planning/jips/JIP-T0-02A_v0.2.1.md` | `baabe649cf59f99d0691ece565b2b7ca216242a8` |
| `planning/specs/SPEC-T0-02A_v0.1.0.md` | `32ea4caf826510bdfdd181088329eb5454704a3f` |
| `.devcore/project.conf` | `abe1d043ffa41c19317dbd34aac8e13ed3a08726` |
| `.devcore/render-map.tsv` | `2f8be50d8f61646dc99dd346c76749efbdaf8678` |
| `.github/workflows/ci.yml` | `6a36242fa8ec63d8ca748f409e1c44581b557b76` |
| `ticketing/mix.exs` | `aa4b37f8f8b2a62183407869aa9e0e595cec62a9` |
| `ticketing/mix.lock` | `a263ca3b13d695e65b514a77ecc35d64a24ebf0c` |
| `.tool-versions` | `8dfeb9e0135ff2a2e772e572a69aa440c8316349` |

The active T0 tracer is tenant-scoped GA pending sale. Merged T0-01 Identity and organizer-to-draft Event behavior define the application regression boundary. [JIP-T0-02A v0.2.1](JIP-T0-02A_v0.2.1.md) and [SPEC-T0-02A v0.1.0](../specs/SPEC-T0-02A_v0.1.0.md) govern downstream outbox work. Recheck actual main, SEC-04's merged dependency graph and CI, PR #67, and relevant Plane dependencies before READY. Refer a material change in authority, security findings, scope or prerequisites to the control tower for freshness review.

## 3. Security applicability

PostgreSQL released 18.7 on 2026-11-12. It remains the current minor release on the supported 18.x line as of this assessment. CI pins `postgres:18.6-alpine`. The constrained workstation TEST connection independently returned PostgreSQL 18.6 and confirmed that its role lacks superuser, database creation, role creation and RLS bypass privileges. That confirms the earlier 2026-12-03 assessment on TICK-69. `devcore-project doctor` reported server version 180006 (PostgreSQL 18.6) for its authenticated workstation DEV connection on 2026-12-03; no DEV query was run. Deployed versions remain **UNKNOWN**. [Upstream release notes](https://www.postgresql.org/docs/release/18.7/) and [supported versions](https://www.postgresql.org/support/versioning/).

- **Applicable to planned outbox writes.** CVE-2026-120154 affects RLS row visibility during `INSERT ... ON CONFLICT`. The runtime grant code gives SELECT, INSERT and UPDATE on application tables (`ticketing/lib/ticketing/platform/database_privileges.ex:38–45`). The tracked application and migrations contain no explicit upsert path at this pin. The approved T0-02A design calls for Ash upserts for dedupe reservation and stream allocation in §8.2 and §8.3. That makes the fix relevant to the pending work. Application exploitability has not been established. [PostgreSQL advisory](https://www.postgresql.org/support/security/CVE-2026-120154/).
- **Applicable to reachable 18.6 listeners.** CVE-2026-116322 can restart the server before authentication. Reachability outside the intended CI and workstation boundaries remains an owner inventory question. [PostgreSQL advisory](https://www.postgresql.org/support/security/CVE-2026-116322/).
- **Inapplicable to checked-in schema definitions.** CVE-2026-116311 concerns restrictive RLS policies. The checked-in Identity and Event policies are permissive `FOR ALL` and the migrations contain no `DROP OWNED`. CVE-2026-16237 and CVE-2026-116327 concern views, which the checked-in schema does not define. The relevant extension-script, custom cast and OUT-`any` declarations are absent. The Repo's `ash-functions` entry installs generated helper functions. Its polymorphic outputs use `ANYCOMPATIBLE`. The affected GIN, GiST trigram and B-tree `bpchar` indexes are absent from the tracked application migrations, whose explicit application indexes use B-tree on UUID and text. [PostgreSQL 18.7 fixes](https://www.postgresql.org/docs/release/18.7/).
- **Unknown on persistent instances.** Live extensions, object-creation grants, listener reachability, TOAST-index history and backup modes need owner evidence. Upstream requires no dump/restore for an 18.x minor update and advises checking index repair applicability and taking a fresh full backup after updating when incremental backups are used. Clean CI databases have no historical data or backup chain to repair. [Upstream upgrade notes](https://www.postgresql.org/docs/release/18.7/#RELEASE-18-7-MIGRATION).

## 4. Proposed change and alternatives

Change the tool-owned CI service to **`postgres:18.7-alpine`** and update the active T0-00 baseline statement in root `AGENTS.md`. Keep the explicit 18.7 patch and Alpine variant in the tag, consistent with the current CI image convention. Tags can be rebuilt. Record the actual pulled digest and server version for the exact verification run, and compare the tag against the official registry again before review. A digest pin would provide byte-for-byte reproducibility but would require a separate policy decision about tracking rebuilt base images.

The Docker Hub official-image endpoint returned tag `18.7-alpine` on 2026-12-03. Its manifest-list digest was `sha256:0115267ab5a509022df9319c77be365cef335adb71556c75f60f5360ee247e71`. Its linux/amd64 image digest was `sha256:68e33adb18d9962952f00d5e3b8644305e10e375f98dd652bf6ee6a1836314ba`. [Docker Hub tag metadata](https://hub.docker.com/v2/repositories/library/postgres/tags/18.7-alpine).

Keeping 18.6 would leave the known fixes outside CI and defer the security prerequisite. PostgreSQL 19.0 is a separate major upgrade with different compatibility and operational requirements. This packet selects the supported 18.x patch for review. Scope ends at the CI image, active baseline wording, verification and the derived documentation in §10. Existing schema, Ash domains and resources, grants, transaction boundaries, dependencies, deployed configuration and DevCore allocations are outside that change.

## 5. Baseline reference inventory

Inventory from `git grep -nI -F '18.6' <sha> --`. Line numbers refer to the drafting main `dedb26f` (55 matches). The refreshed main `736dae4` has 56 matches: the only addition is `planning/jips/JIP-T0-SEC-04_v0.1.0.md:127`, a historical record to retain, and every line number below is unchanged. At `58bcd98` the count is still 56; PR #68 moved the `AGENTS.md` match from line 260 to line 262. Repeat the search on the implementation base after any further merged changes, including CI changes. Tracked `.devcore/` has zero matches.

**Must change in the baseline implementation**

- `.github/workflows/ci.yml:19` updates the image tag.
- `AGENTS.md:262` (line 260 at `dedb26f`) updates the approved T0-00 baseline and preserves DevCore lifecycle ownership.

**Derived docs to update against verified merged main**

- `ticketing/docs/platform/database.md:17,18,19` updates CI and distinguishes the approved baseline from observed workstation versions. Record the observed DEV and TEST versions separately with their evidence source (§11), or cite the approved skew record.
- `ticketing/docs/platform/testing-and-quality-gates.md:25` updates current CI mechanics. Lines `103,105,107,124,127,129,140` record historical test evidence at 18.6. Preserve the reported versions and results. Add the new exact-run evidence separately, using the final workflow if #67 lands.

**Historical records to retain**

- `planning/jips/JIP-T0-01_v0.1.1.md:84,522`
- `planning/jips/JIP-T0-01_v0.1.2.md:102,438,440,487`
- `planning/jips/JIP-T0-01_v0.1.3.md:71,227`
- `planning/jips/JIP-T0-01_v0.1.4.md:70`
- `planning/jips/JIP-T0-01_v0.1.5.md:73`
- `planning/jips/JIP-T0-01_v0.1.6.md:25`
- `planning/jips/JIP-T0-02A_v0.2.0.md:65`
- `planning/jips/JIP-T0-02A_v0.2.1.md:57`
- `planning/jips/JIP-T0-MAINT-01_v0.1.0.md:129`
- `planning/jips/JIP-T0-SEC-01_v0.1.0.md:50`
- `planning/jips/JIP-T0-SEC-03_v0.1.0.md:200`
- `planning/plans/2026-10-21-t0-01-tenant-auth-rls-event.md:9,83,94`
- `planning/plans/2026-10-23-t0-01-v0.1.3-to-tickets.md:49`
- `planning/specs/SPEC-T0-01_v0.1.0.md:444,583,659`
- `planning/specs/SPEC-T0-01_v0.1.1.md:443,582,661`
- `planning/specs/SPEC-T0-01_v0.1.2.md:21,115`
- `planning/specs/SPEC-T0-01_v0.1.3.md:24`
- `planning/specs/SPEC-T0-01_v0.1.4.md:51`
- `ticketing/docs/handoffs/JIP-T0-SEC-03.md:89,99`
- `ticketing/docs/handoffs/T0-00.md:31`
- `ticketing/docs/handoffs/T0-01.md:65,67,69,73,75`

**Unrelated literal matches to retain**

- `authority/governance/V42_A_to_Z_Locked_Setup_and_Ultimate_Goal_v1.2.md:1379` is a section number.
- `ticketing/assets/vendor/daisyui-theme.js:56`, `ticketing/assets/vendor/daisyui.js:195` and `ticketing/lib/ticketing_web/controllers/page_html/home.html.heex:98` match asset data.

## 6. Technology evaluation and decision classes

- **ADOPT PostgreSQL 18.7 on approval.** This is a supported minor release and keeps the application's declared PostgreSQL 18 minimum. Verify the same migration, transaction and runtime-role behavior on the selected image. CI rollback affects a disposable service. Persistent cluster rollout and rollback need an owner plan.
- **Retain the governed data layer.** Main at `736dae4` has Ash 3.39.0, AshPostgres 2.16.0, Ash SQL 0.8.9, AshPhoenix 2.3.26, Ecto SQL 3.14.0 and Postgrex 0.22.4. Current stable releases checked via official Hex metadata are Ash 3.39.0, AshPostgres 2.16.0, Ash SQL 0.9.0, AshPhoenix 2.3.26, Ecto SQL 3.15.0 and Postgrex 0.23.0. SEC-04 delivered its Ash update. Defer the remaining independent package upgrades (Ash SQL, Ecto SQL, Postgrex). The patch uses existing Ash actions and AshPostgres DDL with separate migration and runtime roles. Existing actor, tenant, policy, transaction, idempotency and rollback contracts remain the acceptance criteria. Compatibility of the final merged dependency set with 18.7 requires the CI run in §9. [AshPostgres package](https://hex.pm/packages/ash_postgres), [Postgrex package](https://hex.pm/packages/postgrex), [Ecto SQL package](https://hex.pm/packages/ecto_sql).
- **Defer unrelated runtime work.** The refreshed baseline has Elixir 1.20.4 / OTP 29.1.2, Phoenix 1.8.17 / LiveView 1.2.15 and Tailwind wrapper 0.5.2 / binary 4.3.5. Upstream has Elixir 1.20.5 and OTP 29.1.3. SEC-04 delivered the scoped Phoenix and LiveView fixes. TICK-72 owns AshOban/Oban adoption. This CI engine patch needs no new Ash extension, frontend capability, or commerce implementation. Store Blueprint Hardening and LiveFrames are `NOT_APPLICABLE`. [Elixir releases](https://github.com/elixir-lang/elixir/releases/tag/v1.20.5), [OTP releases](https://github.com/erlang/otp/tags), [SEC-04 implementation PR](https://github.com/Carpe-Diem-Media/ticketing/pull/70).

`CONTRACT_LOCKED` covers tenant isolation, actor and authorization checks, canonical errors, lifecycle guards, and the existing write, replay, rollback and side-effect requirements. `IMPLEMENTATION_LOCKED` covers the existing Ash/AshPostgres boundary, constrained runtime roles and workstation ownership. The 18.7 tag, scope, approved skew policy and verification sequence become locked on approval. `IMPLEMENTATION_FREE` covers disposable CI evidence collection using existing commands. No new `AUTHORITY_GAP` was identified. Stop for a scope decision if 18.7 requires changes to migrations, role grants, application semantics, dependency resolution or test expectations.

## 7. Sequencing and proposed Plane changes

SEC-04 scope is owner-approved ([PR #66](https://github.com/Carpe-Diem-Media/ticketing/pull/66)). Its implementation ([PR #70](https://github.com/Carpe-Diem-Media/ticketing/pull/70)) merged at `736dae4` and restored a clean `mix hex.audit` on `main`. This packet was refreshed against that baseline (§2) and needs fresh CI and independent review before merge. Use the verified SEC-04 merged baseline for the MAINT-02 implementation. A resolver trial or a planning PR check cannot substitute for that baseline.

**Sequencing.** No CI exception applies to this planning PR. It merges only with green exact-head CI on a base that includes the SEC-04 implementation, after fresh independent review. The implementation PR also requires green exact-head CI.

The owner's open [PR #67](https://github.com/Carpe-Diem-Media/ticketing/pull/67) edits `.github/workflows/ci.yml`. Rebase the MAINT-02 implementation onto updated main as competing changes land. SEC-04 has already merged (§2). If #67 lands first, build the implementation on its workflow. If #67 lands later, refresh the implementation branch and verify that leaner CI still supplies all §9 evidence. Any changed base or head needs fresh review and CI.

Plane currently shows TICK-69 and TICK-73 in Planning, with TICK-69 natively blocking TICK-73. After independent review and owner approval:

1. Use TICK-69 as the JIP parent and preserve its discovery evidence. Create one non-READY implementation child under it for the CI pin, active baseline and §9 verification. The child is natively `blocked_by` the SEC-04 implementation child, TICK-81, until TICK-81 reaches Done. The SEC-04 implementation merged through [PR #70](https://github.com/Carpe-Diem-Media/ticketing/pull/70) at `736dae4`. TICK-81 stays open until its closeout documentation merges. Confirm the existing items and native edges before writing changes. Keep the child non-READY until TICK-81 is Done and the applicable planning gates pass.
2. Add the MAINT-02 child's native `blocking` edge to TICK-73, read it back, and then remove the old TICK-69 to TICK-73 edge. Preserve continuous blocking while transferring it. Keep TICK-73 blocked until verified merged 18.7 CI and dependency and freshness review. The workstation skew exception applies to local evidence only.
3. Carry this acceptance item into [TICK-74](https://app.plane.so/symphony-development/browse/TICK-74) through approved refinement: on PostgreSQL 18.7, through the approved Ash interfaces and constrained runtime role under FORCE RLS, prove both dedupe and cursor upsert paths preserve same-tenant behavior and deny cross-tenant reads or mutations, including missing-tenant denial. TICK-73 proves the new resources' schema and FORCE RLS under the same 18.7 role posture. Those tests belong to T0-02A.

Child Context Docs: this JIP, `ticketing/AGENTS.md`, `ticketing/docs/platform/database.md` and `ticketing/docs/platform/testing-and-quality-gates.md`. Draft review precedes Plane decomposition and changes to dependency edges.

## 8. Workstation, deployment and rollback

The workstation owner upgrades the two separate DevCore DEV and TEST clusters. Afterward, provide timestamped, sanitized server-version evidence for each cluster, including `SELECT version()` through the constrained TEST runtime role, and verify the TEST role flags and DEV/TEST separation. The draft author ran `devcore-project doctor` and used `devcore-project run test --` for the constrained read-only TEST version and role query. The approved CI service supplies acceptance evidence while the workstation differs. Record local results with their actual version. Before accepting workstation skew, record the owner's approval in TICK-69 with the affected clusters, observed versions, and a calendar expiry. At expiry, obtain upgrade evidence or return the open risk to the owner for a new decision. The owner's approved expiry is in §11. Repeat the constrained TEST check when the owner reports completion.

Deployment/production version and exposure remain **UNKNOWN**. The deployment owner inventories versions, listener reachability, grants, extensions, index history and backup mode, then records the affected environments and upgrade or risk disposition in TICK-69 or a linked operational item. Persistent-cluster restarts, reconfiguration, backup and repair operations, including REINDEX, require separate operational scope and authorization.

If the disposable CI service regresses, stop rollout and prefer a forward correction. An authorized revert can restore the previous image pin and matching current baseline wording. CI recreates databases from scratch, so there is no CI data migration to reverse. A revert restores the known 18.6 exposure and reopens the downstream blocker. Do not apply that rollback to persistent clusters. The owner handles persistent version, data repair and backup decisions independently.

## 9. Verification and acceptance

For the exact implementation candidate on a clean CI service:

1. Confirm the image reference, resolved digest and PostgreSQL server version. Run the normal setup and TEST migrations from empty job-owned databases with the existing migration owner. Confirm the current migrations, extension helpers and grants bootstrap cleanly and the migration and resource snapshot diff is empty.
2. Confirm the distinct non-owner runtime connection has `NOSUPERUSER`, `NOCREATEDB`, `NOCREATEROLE` and `NOBYPASSRLS`. Verify migration/schema operations are denied to it. Run the existing runtime-role and grants tests, Identity RLS suite, and T0-01 Event integration and tenant continuity tests. Evidence must cover ENABLE and FORCE RLS, correct-, wrong- and missing-tenant behavior, existing rollback and transaction-local tenant cleanup, and DEV/TEST isolation.
3. Use `mix check` on the current workflow. If [PR #67](https://github.com/Carpe-Diem-Media/ticketing/pull/67) lands, collect the equivalent hosted evidence from the standalone `mix hex.audit`, `mix check.ci`, and the existing partition smoke. Retain the `mix precommit` and Dialyzer evidence. The full suite covers `mix ash.codegen --check`, `mix contract.authority` and a clean `mix hex.audit` without suppressions. Run `mix precommit` and `mix check.types`. Retain the partition smoke with `MIX_TEST_PARTITION=1` using the existing CI test selection. Confirm the partition migrates independently and the normal and partition test paths use the constrained runtime role on 18.7. Any authorized local DB verification uses the corresponding DevCore wrapper.
4. Run `git diff --check`, `python authority/tools/contract_manifest.py verify --root authority` and `python authority/tools/generate_canon.py verify --root authority`. Record the exact commands, check URLs, base and head SHA, counts and outcomes. Independent review checks the complete diff, fresh CI, unchanged authority and guarded domain behavior before merge under the merge authority in `planning/WORKFLOW.md`.

This planning draft verifies its authority and diff. CI migration, RLS, partition and application tests on 18.7 are implementation acceptance requirements. The PostgreSQL release and image evidence are separate from Hex dependency audit evidence.

## 10. Documentation impact and definition of done

- **CREATE now** `planning/jips/JIP-T0-MAINT-02_v0.1.0.md`.
- **UPDATE in implementation** `AGENTS.md` for the active PostgreSQL baseline and `.github/workflows/ci.yml` for the service tag.
- **UPDATE after verifying merged implementation main** `ticketing/docs/platform/database.md` and `ticketing/docs/platform/testing-and-quality-gates.md`. **CREATE** `ticketing/docs/handoffs/JIP-T0-MAINT-02.md` with the merged SHA, image evidence, checks, owner and expiry for any workstation skew, deployment follow-up and downstream dependency disposition. Use the governed closeout path for these derived docs.
- **UNAFFECTED** canonical contracts, historical JIPs, specs and handoffs, plus application, deployment and DevCore configuration.

This planning packet is ready for merge when its one-file diff and authority checks pass, its PR identifies the exact head, exact-head CI is green, an independent non-author reviewer records an explicit `PASS` for that head, and the merge gate in `planning/WORKFLOW.md` is satisfied. The increment requires owner approval, reviewed Plane decomposition, green implementation checks at the exact head, an explicit independent `PASS` for that head and a merge under the `planning/WORKFLOW.md` merge gate. After that merge, verify the actual merged main SHA and applicable CI, then record the sanitized workstation decision, deployment owner follow-up, derived docs and Plane evidence. The increment is complete only when that post-merge evidence and documentation are recorded. Apply the post-merge gates before advancing TICK-73. TICK-74 carries its 18.7 upsert evidence requirement into T0-02A.

## 11. Owner decision record, 2026-12-03

**Decision.** The owner explicitly approved JIP-T0-MAINT-02 v0.1.0 as independently reviewed at planning head `d496cd1f42849160acc2daed076452792420a42e` (Sol: PASS WITH NITS). The three low wording nits from that review are applied in §7, §8 and §9. They change no scope, version, classification or acceptance.

**Sequencing.** No CI exception is granted. This planning PR merges only after the SEC-04 implementation restores a clean `mix hex.audit` on `main`, with fresh independent review and green exact-head CI.

**Workstation skew exception.** Affected clusters, observed on 2026-12-03: dev-core TEST reported PostgreSQL 18.6 through a read-only `SELECT version()` via the constrained TEST role, and `devcore-project doctor` reported server version 180006 for its authenticated TEST connection. dev-core DEV reported server version 180006 through `devcore-project doctor`'s authenticated DEV connection check; no DEV query was run. They may stay on 18.6 until 14 calendar days after the CI 18.7 baseline merges. CI on 18.7 is authoritative during that window. The owner upgrades dev-core; the orchestrator then repeats the constrained TEST check. At expiry without upgrade evidence, the risk returns to the owner.

**Provenance.** The owner answered the orchestrator's decision request directly in the orchestration session on 2026-12-03. It is recorded at https://github.com/Carpe-Diem-Media/ticketing/pull/69#issuecomment-7372372363 and in Plane TICK-69 comment be9fa7b5-4800-4abe-9f53-b7fea88b6c0e.

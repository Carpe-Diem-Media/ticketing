# Runtime baseline

> Nature and status: Derived implementation documentation. This document describes merged implementation state and does not define product semantics.
>
> Last verified implementation main SHA: `1ec8499333517af01aa9d4e94e848162632a2bd6`
>
> Governing JIPs: JIP-T0-00 / Plane TICK-1, approved; JIP-T0-01 v0.1.6 / Plane TICK-25 and TICK-26 for the merged organizer-to-draft-Event path and TICK-54 for the secure Ash/AshPostgres baseline; JIP-T0-SEC-01 v0.1.0 / Plane TICK-57 as the historical Bandit security restoration; JIP-T0-SEC-03 v0.1.0 / Plane TICK-61 as the Bandit + Tidewave security baseline; JIP-T0-SEC-04 v0.1.0 / Plane TICK-80 and TICK-81 as historical dependency-security evidence; JIP-T0-SEC-05 v0.1.0 / Plane TICK-91 and TICK-92 for the earlier Ash, ash_sql and yaml_elixir update. [JIP-T0-SEC-06 v0.1.0](../../../planning/jips/JIP-T0-SEC-06_v0.1.0.md) governed the previous security baseline (TICK-102 and TICK-103). [JIP-T0-SEC-07 v0.1.0](../../../planning/jips/JIP-T0-SEC-07_v0.1.0.md) governed the preceding security baseline (TICK-117 and TICK-118). [JIP-T0-SEC-08](../../../planning/jips/JIP-T0-SEC-08_v0.1.0.md) governs the current security baseline (TICK-141, TICK-142 and TICK-144).
>
> Plane work includes TICK-2, TICK-3, TICK-4, TICK-5, TICK-9, TICK-13, TICK-25, TICK-26, TICK-53, TICK-54, TICK-56, TICK-57, TICK-60, TICK-61, TICK-62, TICK-80 and TICK-81.
>
> Relevant merged PRs include [#40 (TICK-25)](https://github.com/JCSchoeman96/ticketing/pull/40), [#42 (TICK-54)](https://github.com/JCSchoeman96/ticketing/pull/42), [#45 (TICK-26)](https://github.com/JCSchoeman96/ticketing/pull/45), [#47 (SEC-01)](https://github.com/JCSchoeman96/ticketing/pull/47), [#51 (SEC-03)](https://github.com/JCSchoeman96/ticketing/pull/51), and [#70 (SEC-04)](https://github.com/Carpe-Diem-Media/ticketing/pull/70).

## Runtime and application identity

| Component | Baseline |
| --- | --- |
| Elixir | 1.20.5 (Mix requirement `~> 1.20.5`) |
| Erlang/OTP | 29.2.1 |
| Phoenix | 1.8.19 |
| Phoenix LiveView | 1.2.18 |
| Ash | 3.43.0 |
| AshOban | 0.10.3 |
| Oban | 2.24.3 |
| Ecto | 3.15.0 |
| Ecto SQL | 3.15.0 |
| Decimal | 3.2.1 |
| HPAX | 1.1.1 |
| AshPhoenix | 2.3.27 |
| AshPostgres | 2.16.1 |
| ash_sql | 0.9.3 (transitive) |
| yaml_elixir | 2.13.1 (transitive) |
| SimpleSat | 0.1.4 |
| Postgrex | 0.23.1 |
| Plug | 1.21.0 (transitive) |
| Mint | 1.12.1 (transitive) |
| Bandit | 1.16.0 |

The root application namespace is `Ticketing`. Its OTP application identity is `:ticketing`.

[JIP-TICK-126](../../../planning/jips/JIP-TICK-126.md) and TICK-129 govern the paired toolchain update. The root `.tool-versions` pins these versions; the Dockerfile uses the matching Debian `trixie-20261218-slim` builder and runner. See the [handoff](../handoffs/JIP-TICK-126.md) for image identities, qualification evidence and rollback limits.

## Merged domain runtime

`Ticketing.Identity` is a merged Ash domain. Its current resource boundary is:

- global `Ticketing.Identity.User`;
- tenant `Ticketing.Identity.OrgMembership`;
- tenant read-only T0 `Ticketing.Identity.Session`;
- tenant `Ticketing.Identity.OrgRoleAssignment`;
- non-persistent `Ticketing.Identity.Authorization` for Event creation and admission policy authorization.

The domain exposes governed reads for User liveness, matching membership proof, Session liveness, and active role-assignment evidence. Session has no create, update, or destroy Ash action in this baseline, and its liveness read deliberately excludes the sensitive `token_hash` field. The private `authorize_event_create` action returns only boolean success for the current orchestration; it does not produce a reusable organizer persona or bearer capability.

[`Ticketing.Events`](../../lib/ticketing/events.ex) registers `Ticketing.Events.Event` and `Ticketing.Events.OccurrenceAdmissionPolicy`. The domain exposes `Ticketing.Events.set_occurrence_admission_policy/2` to set admission limits for future Occurrences in the authenticated organization.

The Event creation boundary is `Ticketing.Events.create_event/2`, which wraps the `Event.create_event` action in one `Ash.transact/3` tenant transaction. The action first consumes the persisted Identity evidence and IAM authorization, then assigns the protected tenant/Event identifiers and performs the single Event insert. There is no second `persist_draft` or equivalent Event write action.

The merged TICK-26 slice ends at creation of one tenant-owned draft Event. Occurrence creation, publication, sales, pricing, inventory, orders, payments, tickets and ledger behavior are not part of this runtime yet.

## Ash capability posture

JIP-T0-00 records `ADOPT` for Ash core, AshPhoenix, and AshPostgres. JIP-T0-SEC-04 set the Ash requirement to `~> 3.39`. SEC-06 updated Ash to 3.41.0 and both Ecto packages to 3.15.0. AshPostgres, `ash_sql` and `yaml_elixir` retained their SEC-05 versions. See the [SEC-06 handoff](../handoffs/JIP-T0-SEC-06.md) for the complete change. SEC-07 then updated Ash to 3.42.1 and AshPhoenix to 2.3.27 without adopting new framework features. The [SEC-07 handoff](../handoffs/JIP-T0-SEC-07.md) lists all six package updates. SEC-08 updated 20 packages, including Ash 3.43.0, AshPostgres 2.16.1 and Oban 2.24.3. Its [handoff](../handoffs/JIP-T0-SEC-08.md) records the combined authority and queue qualification, event correction, evidence and limits.

[The outbox](../../lib/ticketing/outbox.ex) uses AshOban to enqueue delivery jobs through Oban. The existing [worker identity checks](../../lib/ticketing/outbox/delivery_entry.ex) remain. SEC-08 qualifies the locked Oban and AshOban builds against the reviewed profile. The private `OutboxEvent.read_for_claim` is the primary read under its existing worker policy and tenant boundary.

SimpleSat 0.1.4 is a direct runtime dependency used as the approved Ash policy SAT backend. PicoSAT remains unselected. The merged dependency baseline must continue to satisfy the repository security gate; known-vulnerable Ash 3.36.1 / AshPostgres 2.15.1 are not an accepted rollback target.

The existing JIP posture still defers Ash Signals, Temporal Resources, AshStateMachine, AshAuthentication, AshPaperTrail, Ash Storage, and Ash JSON:API unless a later approved JIP adopts them. Reactor is present transitively through Ash, but Ticketing has not adopted it as an architectural capability. AshArchival remains rejected as a substitute for canonical lifecycle transitions. These decisions do not add or change product semantics.

## HTTP server security baseline

Bandit is Ticketing's production/runtime HTTP server. The direct dependency requirement is:

```elixir
{:bandit, ">= 1.15.0 and < 2.0.0-0"}
```

The current lock resolves Bandit 1.16.0. JIP-T0-SEC-01 historically moved Bandit from 1.13.1 to 1.14.0 in PR #47. A newly published advisory then made 1.14.0 invalid as the current security baseline; JIP-T0-SEC-03 moved Bandit from 1.14.0 to 1.14.1 in PR #51. A later dependency refresh (commit `2fa4a87`) moved Bandit to 1.15.0. SEC-01 and SEC-03 remain historical security evidence.

PR #51 changed only the Bandit and Tidewave declarations/resolutions. No Plug, Phoenix, LiveView, Thousand Island, WebSock, Ash, database, frontend, or product/domain dependency moved. Bandit 1.14.0 and earlier advisory-affected releases are not accepted rollback targets.

The permanent Bandit runtime smoke introduced under SEC-01 remains part of the application test suite and verifies real HTTP plus Phoenix LiveView WebSocket compatibility. SEC-03 additionally reviewed Bandit's upstream regression coverage for fragmented HTTP/2 DATA-frame bodies rather than adding an unbounded exploit harness to Ticketing.

## Development and agent tooling

Tidewave 0.9.2 is a DEV-only dependency with the direct requirement:

```elixir
{:tidewave, ">= 0.9.2 and < 1.0.0", only: :dev}
```

The development endpoint binds to `127.0.0.1` and uses `TICKETING_DEV_HTTP_PORT`, which defaults to `4200`. Tidewave is mounted at `/tidewave/mcp` on that endpoint. SEC-03 verification confirmed normal local development access still works after Tidewave's Host-validation change, a foreign Host without Origin is rejected without exposing local path/configuration metadata, and the production dependency listing excludes Tidewave.

UsageRules is available in DEV and TEST. It supplies version-matched package guidance and generates framework skills under the repository-root `.agents/skills/` directory. The repository `AGENTS.md` files remain the source of implementation governance. The Ash actions UsageRules reference was mechanically resynced for Ash 3.39.0 under the SEC-04 owner amendment.

## Frontend tooling

| Tool | Baseline |
| --- | --- |
| Phoenix LiveView | 1.2.18 |
| Phoenix HTML | 4.4.0 |
| Tailwind Elixir wrapper | 0.5.2 (requirement `~> 0.5.2`) |
| Tailwind CSS binary | 4.3.5 |
| esbuild Elixir wrapper | 0.10.1 (requirement `~> 0.10.1`) |
| esbuild binary | 0.28.2 |
| Heroicons | v2.2.0 |
| Vendored DaisyUI plugin | 5.0.35 |

`mix assets.build` builds development assets. `mix assets.deploy` minifies assets and digests the output for deployment.

## Deployment

The repository deployment [`compose.yaml`](../../../compose.yaml) defines one application service, `ticketing`. It has no database or Redis service. [`ticketing/Dockerfile`](../../Dockerfile) builds the production release image.

Redis is N/A for Ticketing. The current runtime has no Redis/Redix dependency.

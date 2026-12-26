# JIP-TICK-136-01 Stage 1a handoff

> Nature and status: Derived record of merged implementation and its CI qualification. It does not define product semantics or authorize deployment.
>
> Verified implementation main: `1f97758bf18f211117013139fe41af84601a1616`. Governing packet: [JIP-TICK-136-01](../../../planning/jips/JIP-TICK-136-01.md), approved revision 2 and CI-only amendment. Plane parent TICK-138, implementation TICK-139, documentation TICK-140. Planning [PR #113](https://github.com/Carpe-Diem-Media/ticketing/pull/113); implementation [PR #114](https://github.com/Carpe-Diem-Media/ticketing/pull/114), reviewed head `a317e9d1ce8b6b91507b7013b69afe6389e378fb`.

## Merged behavior

`Ticketing.Platform.DatabasePrivileges.apply!/1` runs through the migration owner. For each existing owned public Identity table (`identity_users`, `identity_sessions`, `identity_org_memberships`, `identity_org_role_assignments`), it grants runtime SELECT and revokes direct INSERT, UPDATE and DELETE. It preserves grants on other owned application tables and sequences, excludes `schema_migrations`, and does not change PUBLIC or inherited grants. The runtime role remains distinct from the migration owner. This infrastructure helper is not a domain persistence API.

Setup, test and migration aliases, release migration and release rollback call the shared helper. Test-only Identity owner fixtures also call it and retain owner-side seeding and revocation support. Governed Ash Identity reads and actor checks remain in place; the tenant tables retain transaction-local tenant context and RLS. User remains global. No production Identity writer was added.

## Evidence and limits

- The [legacy RED run](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52004002491/job/160790725012) observed the old direct write grants on all four tables. Plane TICK-139 comment `f3842e72-ce25-48bb-b6c6-f9f8942ed060` records the expected failures.
- [Candidate CI](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52005375254) and Plane comment `0dce1268-2074-4834-a7e3-d0d0f723aa5e` record the GREEN run. Plane comment `c7b27c84-68ea-4e3c-beb2-d3569a9dd3a9` records independent Sol and Master Gate PASS for the reviewed head.
- [Merged-main bootstrap](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52008766512/job/160805936791) passed on the stated main SHA using job-owned PostgreSQL 18.7. The separate legacy and fresh cases each passed seven tests with two ordinary tests excluded. The legacy case applied the prior helper before the revised passes; both cases checked repeated application. The tests inspect effective and assumable-role privileges and privileged paths, check TRUNCATE through the catalog, and attempt DML against valid visible rows. `mix check.ci` and `mix precommit` each passed 486 tests, and the partition run passed 26; the dependency audit passed. [Merged-main types](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/52008766512/job/160805936446) passed Dialyzer with zero errors or skips. Plane TICK-139 comment `b09a4d99-fe34-44d3-9aa8-e813bd24c683` records these results and implementation closeout.

This evidence applies to the approved isolated CI targets, not every environment. A grant pass alone cannot remove or rule out access through other grant sources, ownership, assumable roles or privileged routines. A target must be separately authorized and qualified before rollout; failure or uncertainty leaves affected entry points disabled pending reviewed repair. An older image or rollback that reapplies the broad grant pass is unsafe. Block rollback unless a compatible restrictive pass can be guaranteed.

Stage 1a does not provide separately authenticated and authorized Identity source management, a trusted production Identity writer, or full P01 qualification. Later stages and rollout remain separate work.

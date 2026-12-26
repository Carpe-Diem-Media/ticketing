# JIP-TICK-126 runtime prerequisite handoff

> Nature and status: Derived implementation and qualification record, not product authority. The documentation child and parent closeout remain subject to review and the repository workflow.
>
> Verified implementation main: `3258b17c86bb1a53cafeb7ecc32d1b6aa215a428`. Governing packet: [JIP-TICK-126](../../../planning/jips/JIP-TICK-126.md), approved revision 2. Work items: TICK-126, runtime child TICK-129 and documentation child TICK-130. CANON-1 2.0.24 and the [active T0 tracer](../../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) remain authoritative.

## Merged change

[PR #108](https://github.com/Carpe-Diem-Media/ticketing/pull/108) merged TICK-129 at the main SHA above. Its reviewed head was `5ebf05b6e420e085233acb308df6004bc44baafa`, based on `82eda75694e650730141f6cda64044a35a626160`. The head and merge commit share tree `a4727fd46d0f5af79c8bb69e4ba93558151c316b`. The exact change set was `.tool-versions`, `ticketing/mix.exs` and `ticketing/Dockerfile`: Elixir 1.20.5-otp-29, OTP 29.2.1, Mix floor `~> 1.20.5`, and the matching Debian snapshot. The lockfile did not change; its SHA-256 is `d510d4243af2234e266f159d43b7ccf7a17dc3b8d0e457a288b907fb51116000`. No domain behavior, dependencies or migrations were changed by the runtime PR.

The upgrade addresses the compiler issue in [GHSA-75q3-ppwc-2ghp](https://github.com/erlang/otp/security/advisories/GHSA-75q3-ppwc-2ghp) and the Elixir issue in [GHSA-96q6-xhwp-fc8q](https://github.com/elixir-lang/elixir/security/advisories/GHSA-96q6-xhwp-fc8q). The latter's local untrusted user and partitioned compilation conditions were not established for Ticketing. The OTP issue requires recompilation with a patched compiler; changing the VM alone is insufficient.

## Qualification evidence

The runtime author reported fresh, separate DEV and TEST build directories with the new toolchain and dependencies acquired against the unchanged lock. `mix precommit` and `mix check` each passed 486 tests; `mix check.types` passed with a fresh PLT and no errors or skips. The authority suite passed 307 tests, and manifest, CANON and strict canonical audit checks passed. The local partition smoke passed 26 tests on TEST PostgreSQL 18.6. That local result is diagnostic; CI uses PostgreSQL 18.7.

Exact-head [CI run 51912462614](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51912462614) passed bootstrap and `check_types` on the PR candidate. The setup logs selected OTP 29.2.1 and Elixir 1.20.5. The author reported clean dependency compilation and the runtime PR records the local checks. The independent Sol and Master Gate review is recorded in Plane comment `49654d41` as supplied in the execution handoff.

Merged-main [CI run 51914634622](https://github.com/Carpe-Diem-Media/ticketing/actions/runs/51914634622) attempt 1 failed one of 486 tests at `test/ticketing/outbox/sanitizing_oban_engine_test.exs:680`, with the assertion at line 725 after a connection checkout exceeded 1 ms. The partition step was skipped; Dialyzer passed. Attempt 2 reran only bootstrap on unchanged main and passed 486 tests, the 26-test partition smoke on PostgreSQL 18.7, dependency audit and authority verification. The successful Dialyzer result is retained from attempt 1. The earlier intermittent observation recorded as `85260478` and this failure remain unresolved; the retry does not establish a cause or fix.

## Release build and limits

The runtime author recorded a clean Docker `--no-cache --pull` build using these source manifest digests:

- `hexpm/elixir:1.20.5-erlang-29.2.1-debian-trixie-20261218-slim`: `sha256:c371debfc69922b7effc240b8bf86b8a012c8b8c7edc2279ab3b426f3d867d25`.
- `debian:trixie-20261218-slim`: `sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979`.

The resulting local image ID was `sha256:306b1f06105730dd3e05365a0dc5cc3500023395513c670c2daf7eff7a23a4d2`; this is an image ID, not a published registry manifest digest. The isolated release returned HTTP 200 and upgraded `/live/websocket` with 101 using a deliberately unavailable dummy database URL. This demonstrates startup and those HTTP paths only. It does not prove release database connectivity or deployment. Tags and setup actions are not immutable artifact provenance by themselves.

## Rollback and follow-up

After merge, rollback requires an owner-approved operational decision and verified artifact provenance. Returning to OTP 29.1.2 and Elixir 1.20.4 reintroduces the advisory-affected baseline and is not an accepted security restoration. Previously compiled artifacts may retain the compiler defect even on a patched VM; rebuild a remedial release with a patched compiler. This packet authorizes no database rollback or destructive operation.

The documentation PR requires independent exact-head review and the orchestrator gate. TICK-126 closeout and T0-03 readiness remain separate workflow decisions; this record does not assert either is complete.

# VS1 general admission delivery plan

Planning backlog at SEC-07 main 0df690c4e1126bc83bcedf6674b9b564348d516d. CANON-1 2.0.23 and the installed [manifest](../../authority/contracts/manifest.json) at a2dda0ec7872ba253934e7bb4a73074fe1be0fea govern. Follow the [roadmap](../../authority/planning/ROADMAP.md), [T0 tracer](../../authority/planning/tracers/T0-tenant-scoped-ga-pending-sale.md) and [workflow](../WORKFLOW.md). Only T0 has a tracer. Later entries describe proposed planning work. Each needs current authority, an approved packet and reviewed Plane decomposition before implementation.

## Current execution

[TICK-104 revision 2](../jips/JIP-T0-02A-TICK-104.md) received explicit owner approval, recorded in Plane comment 46aa0744-2787-4aa0-a358-3296e148995d. Apply the [approved revision 3 supplement](../jips/JIP-T0-02A-TICK-104-rev3.md) for the new dependency lock and bounded worker evidence reads. TICK-118 delivered the dependency fix in PR 97. TICK-117 tracks documentation and verification in PR 98. Preserve the existing TICK-70 and TICK-97 graphs. Require the merged amendment and verified main before TICK-78 readiness. Verify readiness individually.

| Plane | Requires | Evidence for completion |
|---|---|---|
| TICK-78 | TICK-77, TICK-104 and TICK-117 | Exercise the generated worker, shutdown before entry, interrupted execution, stale ownership, rollback, final-error callbacks and lost acknowledgements. Prove at most one effect and no acknowledgement on uncertainty. |
| TICK-93 | TICK-78, TICK-89 and TICK-98 | Reconcile overdue jobs under tenant isolation and prove safe contention with live workers. |
| TICK-79 | TICK-78 and TICK-93 | Qualify rollout, regression and previous-job compatibility. Complete the 02A handoff. |
| TICK-98 | TICK-76 and the approved TICK-98 order amendment | Preserve classified enqueue failures through transaction rollback. |
| TICK-100 | TICK-98, TICK-99, TICK-96 and TICK-76 | Create a same-organization root Occurrence with an explicit permitted admission window. Prove atomic enqueue, repeat semantics and rollback. |
| TICK-101 | Integrated 02B children | Verify merged code and CI, document the domain and close the increment. |

## Planning backlog

Plane TICK-105 tracks rows A through K as TICK-106 through TICK-116 respectively. The dependencies describe integrated product delivery. T0 can prove the internal path with an existing trusted session independently of A. Session issuance, public content and web interfaces require separate roadmap and tracer coverage outside the active T0 tracer. They confer no readiness. Each row identifies the proof the eventual implementation tickets must deliver.

| Ref | Depends on | Scope and acceptance |
|---|---|---|
| A | Separate IAM roadmap and tracer decision | Establish first-organizer provisioning and IAM-2 customer invite acceptance with membership and role creation. Prove repeat acceptance and revoked membership handling. Plan login, session issuance, logout, recovery and organization choice. Prove expired or revoked sessions fail, membership precedes tenant access and a role selector cannot grant permissions. IAM-1/2/3, TEN-1, SEC-1. |
| B | A, TICK-101 | Organizer dashboard for draft events, public content, dates, admission policy, preview, publish and sales windows. Reject missing policy, wrong tenant and out-of-window transitions. Use EVT-2 create_content_revision and publish_revision under separate content scope. EVT-2. |
| C | B | Configure fixed prices and tax, revisions, products and public offers. Pin active same-tenant org-location tax and half-even minor-unit rounding. Verify immutable quote inputs. PRICE-1, TAX-1, OFFER-1. |
| D | B | Set GA bucket capacity and expose authorized availability. Race the last unit, expire reservations and show zero oversell without seat IDs. SEAT-1, LOCKS-1. |
| E | A, C, D | Buyer event page, quantity, signed quote, atomic hold, countdown, checkout and same-tenant draft retrieval. Test changed-key payloads, completed replay, expired proofs and cross-tenant denial. API-0, ORD-1. T0 ends here. |
| F | E, TICK-79, T1 tracer | Obtain signing configuration and key custody approval. Qualify queue activation, approved production handler registrations and durable recovery before enabling provider traffic. Bind one provider intent to an Order. Verify raw callbacks, persist before success response and replay duplicate deliveries. Browser return cannot establish payment. PAY-1/2/3. |
| G | F | Recheck proofs at commit. Finalize allocation, Order, fee, tax and ledger records atomically. Recover interrupted finalization without duplicate postings. Test a forced ledger failure and a late capture requiring compensation without issuance. ORD-1, LED-1, TAX-1, PAY-3. |
| H | G, TICK-79 | Register the finalized-order handler and prove interrupted issuance resumes safely before accepting real payments. Issue only on verified fully paid finalized orders. Bind each admission to its occurrence and price line. Test three units, event replay, one valid credential per ticket, private retrieval and email retry without reissuance. TKT-1, NOTIF-1, COMM-1, PII-1. |
| I | H, T1 dashboard coverage | Organizer order and ticket lookup, authorized resend, customer support, payment exceptions and live sales. Separate committed indicators from settled totals. Test restricted staff and tenant isolation. BI-1, IAM-1, DATA-1. |
| J | I, T2 tracer | Refund review and processing, revocation, settlement discrepancies, retries, quarantine, recovery and operational alerts. Prove replay-safe corrections, constrained platform support access, load, migration and restore checks. REFUND-1, RECON-1, OBS-1, LED-1. |
| K | J, T3 tracer | Native online scanner, staff and device authorization, admission windows and attendance. Race two gates for one redemption, deny revoked and wrong-occurrence credentials, keep validation read-only and reconcile closure. SCAN-1, EVT-2, TKT-1. |

## Decisions to settle before the affected build

- TICK-119 blocks A pending an onboarding decision. IAM-1 grants buyer quote and checkout to the customer role. IAM-2 invites currently provision it. Resolve public onboarding before promising walk-up registration. T0 consumes an existing session.
- TICK-120 tracks payment and issuance decisions for F through H. Resolve ORD-1 AR-016 before finalization. Reconcile PAY-1 payment grace, worker authority for buyer proofs, tax evidence and event delivery timing. Keep draft apportionment fields null.
- Confirm per-unit issuance identity, refund and cancellation behavior, support permissions and reporting access. Keep platform operations separate from organizer roles.
- Recheck LiveFrames before interface work. Cover keyboard access, responsive views, loading, errors and empty states. Keep scanner admission outside browser camera workflows.

## Reuse candidates

Recheck accepted main, tests, provenance and licensing at each JIT. Adapt compatible code through governed Ash interfaces. Preserve Ticketing role checks, tenant context, replay rules and payment ownership.

- Store Blueprint Hardening 17c1ebf27c551229a8f983bec207557aaa6f1caa. Evaluate lib/store_web/auth_controller.ex and live_user_auth.ex for authenticated navigation. Adapt lib/store/payments/providers/paystack/webhook.ex verification and normalization if the provider is selected. Inspect webhook receipts and recovery workers.
- NewYou 406b26f2a0cdcaea803139fd43705e9a967304fb. Evaluate lib/new_you_web/controllers/password_session_controller.ex and its controller tests for session handling. Compare hosted_checkout.ex, hosted_dispatch.ex and verified_payment.ex in lib/new_you/commerce/ and the dispute receipt workflows for payment binding and recovery. Keep campaign-specific logic outside Ticketing.

## Integrated acceptance

An organizer publishes a GA event. A buyer purchases three admissions and retrieves three credentials after a delivery retry. Staff locate the sale and refund one eligible admission. A scanner rejects that credential and admits each remaining valid credential once under the approved entry policy. Compare inventory, attendance and financial records, then repeat the access checks from another tenant. Record exact merged revisions, test runs and unresolved exceptions before release.

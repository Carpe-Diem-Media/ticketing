# JIP-T0-02B supplemental amendment, TICK-98 before TICK-93

State: DRAFT. This text grants no approval, readiness, implementation or merge authority.
Supplements: [JIP-T0-02B v0.1.1](JIP-T0-02B_v0.1.1.md), which remains in force except for the text replaced in section 3.
Parent: TICK-97. Affected tickets: TICK-98 (02B-0) and TICK-93 (02A reconciler).
Prepared: 2026-12-24.

## 1. Decision requested

Let TICK-98 start and merge before TICK-93. Both tickets write `ticketing/lib/ticketing/outbox.ex`, so they remain strictly serialized in the new order. Nothing else in either ticket's scope, tests or gates changes.

Result of the re-Grill: the reversal is safe under the conditions in section 5. No substantive dependency of TICK-98 on TICK-93 was found.

## 2. Freshness and re-Grill evidence

### Baseline

| Item | Verified value |
| --- | --- |
| GitHub `main` | `160810121e69bf9000222aba67ef1f5e9fbedadd`, merge of PR #99 |
| Main CI | Run 51558504373, success at that SHA |
| Authority | CANON-1 2.0.23, last authority commit `a2dda0ec7872ba253934e7bb4a73074fe1be0fea`. No authority change since the 02B v0.1.1 baseline `e60374586b22ec1bae782bcb8b63ad99b748ae4e` |
| 02B v0.1.1 SHA-256 | `184e0686a09014ef824d68b3c6e60533a57cf89743ed5a446d6583c605f38391` |
| 02A v0.2.2 SHA-256 | `a5306788a47867b88ab96b5290d45edba84b9e6b4d2fa809a9678c48d1ee66b5` |
| `outbox.ex` blob | `1b32c5ac31c5886fa69988793d08ebae75fcf32f`, last changed by TICK-76 |
| `enqueue_test.exs` blob | `3e6c7c1512efefacc4d8f92cdfbcf952dbfd8adb` |
| Other writers found | None. Checked both files in every unmerged remote branch, every existing local worktree including uncommitted changes, and the file lists of open PRs #65 and #75 |

### Live Plane state

The orchestrator read this state from Plane on 2026-12-24. The planning author had no Plane access and did not check it independently.

| Ticket | State | Edges |
| --- | --- | --- |
| TICK-78 | Done | None reported |
| TICK-93 | Planning | Blocked by TICK-121 and TICK-122. Blocks TICK-98 |
| TICK-98 | Backlog | Blocked by TICK-93. Blocks TICK-100 and TICK-101 |

### Why TICK-93 was listed, and whether TICK-98 needs it

02B §2 gives one reason: TICK-93 is the known writer of `outbox.ex`. 02A §27 allows TICK-93 to change that file "for domain registration only".

| Question | Finding |
| --- | --- |
| Does TICK-98 use anything TICK-93 creates? | No. `enqueue/4` writes the dedupe key, cursor, OutboxEvent and job. It does not read or write `ReconcilerRegistration`. |
| Does the reconciler call enqueue? | No. 02A §16 stops it from inserting jobs or invoking enqueue. |
| Do the edits overlap? | No. TICK-93 adds one line to the `resources` block. TICK-98 changes error handling in the enqueue functions. |
| Is there a migration or snapshot order? | No. TICK-98 has neither. TICK-93 keeps its migration and snapshot. |
| Does the lock order change? | No. |
| Can TICK-98 be tested without TICK-93? | Yes. TICK-76's real `:deliver_event` trigger is on `main`, and the existing enqueue tests use it. |
| Do 02A or its SPEC require TICK-93 before enqueue classification? | No. That order appears only in 02B §§2 and 27 and in the VS1 plan. |
| Do TICK-121 or TICK-122 affect TICK-98? | No, on their reported scope: registry authorization with denied-read audit, and alert delivery after authorization expiry. TICK-98 changes neither. |

### Decision classification

- CONTRACT_LOCKED, unchanged: the LOCKS-1 deadlock and serialization conflict, the confirmed timeout mapping, ERR-1 redaction, and the ban on claiming a confirmed abort when the commit outcome is unknown.
- IMPLEMENTATION_LOCKED, proposed here: the ticket order and the writer freeze.
- AUTHORITY_GAP: the reversal creates none. Section 7 records an open TICK-98 readiness condition that exists in either order.

### Technology and references

| Item | Finding | Decision |
| --- | --- | --- |
| ash 3.42.1, ash_postgres 2.16.0, ash_oban 0.10.3, ecto 3.15.0, ecto_sql 3.15.0, postgrex 0.23.1 | Locked versions equal the latest stable Hex releases | Keep |
| oban 2.24.2 | 2.24.3 was released 2026-12-14. It stops staging from reviving concurrently cancelled jobs. 02A pins 2.24.2 exactly | DEFER to separate dependency work. TICK-98 does not need it |
| ash_sql 0.9.1 | 0.9.2 fixes calculation sorting and `start_of_day/2`. The locked 0.9.1 already contains the CVE-2026-128360 fix | DEFER |
| New Ash capability | Reordering needs none | Not applicable |
| Store Blueprint, `main` at `221daa06adeec714d60a2b397dd06c8c915b63f1` | By file list, changes since the VS1 plan's review cover Paystack refunds, their tests and docs, CI and config | REFERENCE_ONLY |
| LiveFrames | TICK-98 has no UI | NOT_APPLICABLE |

## 3. Exact text changes

This supplement replaces the following 02B text. The approved 02B v0.1.1 file stays byte-identical.

### 02B §2, "02B-0, enqueue error prerequisite"

Replace these sentences:

> 02B-0 starts after the real TICK-76 trigger and TICK-93's `Ticketing.Outbox` domain registration are merged and verified on `main`. TICK-93 is the known writer of `outbox.ex` in the approved [02A §27 allowances](JIP-T0-02A_v0.2.2.md#27-targeted-review-and-approval). Before setting Ready, the orchestrator must check the live allowances and sequence 02B-0 after any other in-flight TICK-76–79 change to that file. Recheck the shared file on merged `main`.

with:

> 02B-0 starts after the real TICK-76 trigger and the approved TICK-98 order amendment are merged and verified on `main`. TICK-93 remains an approved writer of `outbox.ex` for domain registration only and starts after 02B-0 is merged and verified on `main`. Before setting 02B-0 Ready, the orchestrator must check the live allowances and confirm that no other change to that file is in flight. The writer freeze in the amendment applies until 02B-0 passes post-merge verification. Recheck the shared file on merged `main`.

The sentences before this passage, and "TICK-79 closeout is a separate rollout gate.", stay unchanged.

### 02B §27, first cell of the 02B-0 row

Replace:

> Requires TICK-76 and TICK-93 merged and verified on `main`, plus any other in-flight writer of `outbox.ex` identified under §2. Blocks 02B-2.

with:

> Requires TICK-76 and the approved TICK-98 order amendment merged and verified on `main`, plus any other in-flight writer of `outbox.ex` identified under §2. TICK-93 follows this child. Blocks 02B-2 and TICK-93.

The authority, allowed-file and test cells stay unchanged.

### `planning/plans/vs1-general-admission.md`

Edit two rows in the same planning PR:

```diff
-| TICK-93 | TICK-78 and TICK-89 | Reconcile overdue jobs under tenant isolation and prove safe contention with live workers. |
+| TICK-93 | TICK-78, TICK-89 and TICK-98 | Reconcile overdue jobs under tenant isolation and prove safe contention with live workers. |
-| TICK-98 | TICK-76 and TICK-93 | Preserve classified enqueue failures through transaction rollback. |
+| TICK-98 | TICK-76 and the approved TICK-98 order amendment | Preserve classified enqueue failures through transaction rollback. |
```

### 02A v0.2.2 and SPEC-T0-02A v0.1.1

Do not edit either file. This supplement adds one prerequisite to TICK-93. It removes no 02A dependency, file limit, test or approval.

Documentation impact: CREATE this supplement and UPDATE the two VS1 rows. `ticketing/docs/` is UNAFFECTED.

## 4. Plane graph changes

Apply these only after owner approval, merge of the planning PR and verification of `main`:

1. Remove `TICK-98 blocked_by TICK-93`.
2. Add `TICK-93 blocked_by TICK-98`, with a comment that the reason is writer order in `outbox.ex`.
3. Read both tickets back and confirm there is no cycle.

Removing first avoids a temporary two-ticket cycle.

| Ticket | Blockers after the change |
| --- | --- |
| TICK-98 | TICK-76 |
| TICK-93 | TICK-78, TICK-89, TICK-121, TICK-122, TICK-98 |
| TICK-79 | TICK-78, TICK-93 |
| TICK-100 | TICK-76, TICK-96, TICK-98, TICK-99 |
| TICK-101 | TICK-98, TICK-99, TICK-100 |

The table shows the documented graph plus the TICK-121 and TICK-122 edges the orchestrator reported. TICK-78 is already Done. Preserve any other live edge. Neither path in this graph, 98 to 93 to 79 or 98 to 100 to 101, returns to TICK-98.

## 5. Writer freeze

1. Before setting TICK-98 Ready, repeat the writer check across Plane, open PRs, remote branches and worktrees. Compare both files with the blobs in section 2. A changed blob or a second writer stops readiness until the evidence is refreshed.
2. From Ready until TICK-98 passes post-merge verification, only TICK-98 may change `outbox.ex` or `enqueue_test.exs`. TICK-93 planning and work on TICK-121 and TICK-122 may continue. TICK-93 implementation may not start.
3. Before merging TICK-98, confirm that neither file changed on `main` since its base. If one did, refresh the branch, CI and independent review.
4. After the merge, verify `main` and its CI, then record the new `outbox.ex` blob on both tickets. The freeze then ends.
5. TICK-93 starts from that verified commit or a later one. Its `outbox.ex` diff may contain only the `ReconcilerRegistration` registration.
6. If TICK-98 stalls, TICK-93 waits. To put TICK-93 first again, close the TICK-98 branch without merging, record that in Plane, and obtain another reviewed and approved order change.

## 6. Test obligations

TICK-98 keeps every obligation in 02B §§7 to 9 and the 02B-0 row of §27:

- Inject `40P01` and `40001` inside the real enqueue writes, under the constrained role and with the real TICK-76 trigger. Assert the canonical conflict, rollback of all five effects and unchanged prior rows.
- Confirm that a real statement timeout returns `ERR_TIMEOUT` and rolls back all five effects. SQLSTATE `57014` alone does not prove a timeout.
- Lose the commit reply after the database commits. Observe the five effects from an independent connection. Assert no claim of success or confirmed abort, and no retry.
- Prove that raw database text does not cross the private boundary, and pass the existing enqueue tests.
- Pass `mix precommit`, `mix check`, `mix check.types` and exact-head CI on PostgreSQL 18.7.

TICK-93 keeps its full 02A test matrix. Because it now lands second, it must also rerun the complete TICK-98 `enqueue_test.exs` without editing that file.

TICK-79 keeps its full regression and rollout qualification, run on a `main` that contains both changes.

## 7. TICK-98 error classification, independent of order

### Recorded facts

- The locked AshPostgres 2.16.0 and Splode path can turn a raised `Postgrex.Error` into an unknown error that holds only formatted text. The structured SQLSTATE is then lost.
- The merged TICK-99 setter, `set_occurrence_admission_policy.ex`, extracts only the SQLSTATE from the fixed driver header. Its authority is the owner clarification in Plane TICK-97 comment `95a48cbe-1593-41f5-b386-74dd76e19397`.
- The orchestrator checked that comment. It covers the TICK-99 setter only and does not extend to `Ticketing.Outbox.enqueue/4`.
- 02B §7 still governs enqueue. It says "No message parsing" and requires a stop for a scoped prerequisite amendment if classification cannot survive within the two allowed files.

TICK-98 must not parse message text, including the driver header. The TICK-99 code is not a precedent for it.

### Open readiness condition

No one has yet shown that a structured classification path exists for enqueue. Before the orchestrator sets TICK-98 Ready, one of these must be recorded on the ticket:

- Evidence of a structured path that carries `40P01`, `40001` and confirmed timeouts through the loaded stack within the two allowed files.
- A separate amendment, independently reviewed and approved by the owner, that resolves the gap.

Until then TICK-98 stays non-Ready. Approval of this order amendment does not satisfy the condition or approve message parsing.

The TICK-98 handoff must also state the private error shape that TICK-100 will consume. The current `enqueue/4` spec returns an atom on error, while the canonical conflict has a code and a subcode.

## 8. Effects on TICK-100, TICK-101 and production

- TICK-100 no longer waits for TICK-93 through TICK-98. Its own blockers, approvals and tests remain, and it still repeats the 02B-0 error cases with the real Occurrence producer.
- TICK-101 may document and close 02B after 02B-0, 02B-1 and 02B-2 are merged and verified. If TICK-93 or TICK-79 is still open, its handoff must say that periodic recovery and rollout qualification are missing. Shared platform documents still wait for 02A closeout.
- This amendment authorizes no handler mapping, queue activation or production producer use. Delivery mapping and queue activation still require full T0-02A closeout, including TICK-93 and TICK-79. Production use also requires an authorized handler mapping.
- TICK-121 and TICK-122 continue to block TICK-93. This amendment neither resolves nor narrows them.

## 9. Non-goals and rollback

The amendment adds no file allowance, dependency, migration, public API, error code, timeout setting or SQL exception.

Before TICK-98 starts, a reviewed amendment can restore the old order. After TICK-98 merges but before TICK-93 does, reverting TICK-98 affects only its two files, and TICK-100 becomes blocked again. After TICK-93 merges, any TICK-98 revert must keep the `ReconcilerRegistration` line.

## 10. Gates still open

- [ ] The orchestrator rereads the live Plane graph and confirms the scope of TICK-121 and TICK-122 before changing any edge.
- [ ] A fresh non-author reviewer records PASS on the exact planning PR head.
- [ ] The owner explicitly approves this amendment. Standing merge authority does not cover JIP approval.
- [ ] The planning PR is merged and `main` is verified.
- [ ] The Plane edges are changed and read back.
- [ ] The section 7 condition is met by a structured path or a separate approved amendment.
- [ ] The section 5 writer check passes. Only then may the orchestrator consider TICK-98 for Ready.

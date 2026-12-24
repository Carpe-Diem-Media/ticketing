# Events domain

> Nature and status: Derived implementation documentation. This dossier describes the merged `Ticketing.Events` implementation and does not define product semantics.
>
> Last verified main SHA: `30af968ec2c379267b6fe8794fb2ebf2cb3f294c`
>
> Governing JIPs: JIP-T0-01 v0.1.6 (Plane TICK-26) for Event creation, and [JIP-T0-02B v0.1.1](../../../../planning/jips/JIP-T0-02B_v0.1.1.md) (Plane TICK-97) for the admission policy and Occurrence creation.
>
> Merged implementation PRs: [#45](https://github.com/Carpe-Diem-Media/ticketing/pull/45) and [#55](https://github.com/Carpe-Diem-Media/ticketing/pull/55) for T0-01, where #55 adds verification evidence only. [#91](https://github.com/Carpe-Diem-Media/ticketing/pull/91) and [#104](https://github.com/Carpe-Diem-Media/ticketing/pull/104) for T0-02B.

## Ownership and current boundary

`Ticketing.Events` owns three tenant-scoped PostgreSQL resources. Callers use the domain functions below. The resource actions behind the two Occurrence functions are private.

| Resource | Owns | Domain entry point | Resource actions |
| --- | --- | --- | --- |
| `Ticketing.Events.Event` | Draft Event state | `create_event/2` | `create_event`, private `read_for_occurrence_create` |
| `Ticketing.Events.OccurrenceAdmissionPolicy` | One pair of check-in limits per organization | `set_occurrence_admission_policy/2` | private `set_occurrence_admission_policy`, private `read_for_occurrence_create` |
| `Ticketing.Events.Occurrence` | Scheduled root Occurrences | `create_occurrence/2` | private `create`, private `read_for_occurrence_create` |

Identity owns the organizer proof and capabilities. `Ticketing.Outbox` owns the event, dedupe, cursor and job writes that `create_occurrence/2` requests inside its transaction.

[Occurrence admission policy and creation](occurrence-admission.md) covers the last two resources. The rest of this page describes Event creation unless it says otherwise. The [T0-02B handoff](../../handoffs/JIP-T0-02B.md) records the merged evidence.

## Event create interface

The domain exposes `Ticketing.Events.create_event/2` as the current production entry point for Event creation.

The caller supplies the Event-create attributes plus candidate `org_id` and a trusted actor through options. The domain starts one tenant-scoped `Ash.transact/3` and invokes the resource's sole create action, `create_event`, with authorization enabled.

There is no second action that writes an Event. In particular, the vulnerable candidate's private `persist_draft` action and persona-bypass policy were removed before merge. No equivalent alternate write capability exists in the merged Event resource.

## Organizer proof and authorization order

The `create_event` resource change consumes Identity through governed Ash interfaces before protected Event identifiers are assigned:

```text
OrgMembership proof
→ User liveness
→ Session liveness
→ OrgRoleAssignment liveness
→ Identity authorize_event_create
→ protected Event identifiers assigned
→ Event insert
```

The Membership probe is first. The candidate organization is therefore only a selector until matching active/non-revoked Membership evidence is loaded.

The subsequent reads require the persisted User, Session and RoleAssignment state to match the trusted actor and selected organization and role. The Identity read rejects a Session unless its expiry is strictly later than PostgreSQL UTC `clock_timestamp()` at that check.

`Ticketing.Identity.Authorization.authorize_event_create` validates the persisted evidence and current human actor for the selected organization scope and role. The current accepted organizer roles are `org_owner` and `org_admin`; platform/support or fabricated role/persona state does not satisfy the merged path.

The IAM action returns only boolean success to the current orchestration. Events does not receive a reusable organizer persona, bearer token, signed capability, or other transferable authorization object.

## Event action boundary

`Ticketing.Events.Event` defines one write action:

- `create_event` — transactional, authorized, and restricted to the approved writable draft attributes.

The private read action `read_for_occurrence_create` finds and locks the Event for an Occurrence create. It does not change the Event.

The `create_event` action accepts these caller-writable Event fields:

- `slug`;
- `visibility`;
- `default_locale`;
- `supported_locales`;
- `featured`;
- `taxonomy_refs`.

It also accepts orchestration arguments for selected scope/role plus request/trace identifiers.

Protected fields are not caller-writable through the action. The implementation forces `org_id` from the tenant transaction, generates `event_id` with `Ash.UUIDv7.generate/0`, derives `public_event_key` from that Event ID, and relies on governed defaults/database-owned values for lifecycle/version/timestamps.

The Event policy includes a preliminary trusted-session actor check. That check is not sufficient authority to insert a row: the action still performs the complete persisted Identity proof and IAM authorization sequence before the write.

## Current Event shape

The merged resource contains these persisted fields:

| Field | Current implementation posture |
| --- | --- |
| `org_id` | tenant component of composite primary key; protected/non-writable |
| `event_id` | UUIDv7 component of composite primary key; generated and protected |
| `public_event_key` | generated protected public key |
| `slug` | caller-writable; tenant-unique with `org_id` |
| `visibility` | caller-writable; one of `public`, `unlisted`, `private` |
| `status` | protected; defaults to `draft` |
| `default_locale` | caller-writable; current values `en` or `af` |
| `supported_locales` | caller-writable array |
| `featured` | caller-writable; defaults to `false` |
| `taxonomy_refs` | caller-writable array of maps; stored as JSONB; defaults to `[]` |
| `created_at_utc` | protected/generated; database-owned UTC default |
| `updated_at_utc` | protected/generated; database-owned UTC default |
| `archived_at_utc` | protected; nullable in current draft slice |
| `published_at_utc` | protected; nullable and `nil` for a newly created draft |
| `version` | protected; defaults to `1` |
| `lock_version` | protected; defaults to `1` |

The merged `create_event` slice does not expose arbitrary lifecycle/status mutation.

## Persistence and uniqueness

The `events` table uses composite physical primary key:

```text
(org_id, event_id)
```

The database also enforces tenant-scoped unique indexes for:

```text
(org_id, public_event_key)
(org_id, slug)
```

The `occurrences` table references `(org_id, event_id)` without a cascade, so PostgreSQL rejects deletion of an Event that has Occurrences.

Those uniqueness constraints are authoritative for duplicate/concurrent uniqueness races. The implementation does not treat an application-side preflight as race-proof uniqueness authority.

## Tenant isolation and RLS

`Event` uses Ash attribute multitenancy on `org_id` and persists through `Ticketing.Repo` under the existing owner/runtime split.

The `events` table has PostgreSQL `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`. Its `tenant_context_isolation` policy requires row `org_id` to equal transaction-local `app.current_org_id` for both `USING` and `WITH CHECK`. The two Occurrence tables have the same policy.

`Ticketing.Events.create_event/2` starts the tenant transaction with candidate `org_id`. The same transaction-local tenant UUID is retained through Membership proof, post-proof organizer evidence, IAM authorization and the Event insert. The merged flow does not perform a second tenant-context transition.

See [Tenancy and authorization](../../platform/tenancy-and-authorization.md) for the cross-cutting runtime-role, tenant-context and Identity authorization boundary.

## Transactions, rollback and side effects

The Event create path is wrapped by one outer `Ash.transact/3`. The persisted organizer reads, IAM authorization and Event insert therefore participate in the same governed transaction/backend path verified by TICK-26 tests.

Failure before insertion leaves no Event row. The flow does not mutate Session state as part of Event creation.

Draft Event creation emits no publication event, outbox row or job. Occurrence creation does enqueue an event in its own transaction. No generic idempotency/replay mechanism is introduced by TICK-26.

## Verification coverage

The merged TICK-26 tests cover the implemented boundary, including:

- `org_owner` and `org_admin` success;
- Membership proof before other organizer business-row reads;
- same PostgreSQL backend transaction through the Event insert;
- authoritative user/session/org/membership/role binding;
- active Session and DB-time expiry behavior;
- forged role denial;
- platform/support denial;
- invalid/mixed scope denial;
- cross-tenant information hiding;
- protected Event fields;
- initial draft values and database-owned timestamps;
- rollback with no Event and no Session mutation;
- database-enforced duplicate/concurrent uniqueness outcomes;
- regression proving the removed `persist_draft` action is unavailable;
- regression proving a fabricated human organizer map cannot directly invoke the remaining `create_event` action and insert an Event without persisted proof.

TICK-28 adds supplemental integrated direct-SQL/RLS, pool-reuse, tenant-context-cleanup, telemetry-privacy and wider failure-path evidence. It changes no Event semantics or production code. See the [T0-01 implementation handoff](../../handoffs/T0-01.md) for the exact evidence and CI runs.

## Not implemented here

The current Events domain does not yet implement:

- Event publication transitions;
- child Occurrences, or any Occurrence transition after `scheduled`;
- Event publication events, or production delivery of the stored Occurrence events;
- pricing, offers or inventory;
- checkout, orders or payments;
- ticket issuance/admission/scan behavior;
- ledger behavior;
- UI or external API boundaries for Event, policy or Occurrence creation.

Any later implementation must be documented only after it merges under its own approved governing work.

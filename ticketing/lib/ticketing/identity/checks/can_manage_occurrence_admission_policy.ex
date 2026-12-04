defmodule Ticketing.Identity.Checks.CanManageOccurrenceAdmissionPolicy do
  @moduledoc false

  use Ash.Policy.SimpleCheck

  @roles ["org_owner", "org_admin"]

  @impl true
  def describe(_opts), do: "verified organizer holds evt.occurrence.admission_policy.manage"

  @impl true
  def match?(
        %{actor_kind: "human", user_id: user_id, session_id: session_id},
        %{
          action_input: %{
            arguments: %{
              org_id: org_id,
              active_role: role,
              active_scope: "org",
              user: %{id: user_id, status: "active"},
              membership: %{
                org_membership_id: membership_id,
                org_id: org_id,
                user_id: user_id,
                status: "active",
                revoked_at_utc: nil
              },
              session: %{
                id: session_id,
                org_id: org_id,
                user_id: user_id,
                status: "active",
                revoked_at_utc: nil
              },
              role_assignment: %{
                org_id: org_id,
                user_id: user_id,
                role: role,
                status: "active",
                revoked_at: nil
              }
            }
          }
        },
        _opts
      )
      when role in @roles and is_binary(membership_id),
      do: true

  def match?(_actor, _context, _opts), do: false
end

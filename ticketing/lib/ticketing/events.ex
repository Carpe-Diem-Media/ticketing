defmodule Ticketing.Events do
  @moduledoc false

  use Ash.Domain, otp_app: :ticketing

  alias Ticketing.Events.Actions.{CreateOccurrence, SetOccurrenceAdmissionPolicy}

  resources do
    resource Ticketing.Events.Event
    resource Ticketing.Events.Occurrence
    resource Ticketing.Events.OccurrenceAdmissionPolicy
  end

  @doc "Sets the admission limits for future Occurrences in the authenticated organization."
  def set_occurrence_admission_policy(attributes, opts \\ []) do
    SetOccurrenceAdmissionPolicy.run(attributes, Keyword.get(opts, :actor))
  end

  @doc """
  Creates a scheduled root Occurrence and enqueues its created event in one transaction.

  Each call creates a new Occurrence. After `ERR_INTERNAL` the commit may have
  succeeded, so callers must not retry automatically.
  """
  def create_occurrence(attributes, opts \\ []) do
    CreateOccurrence.run(attributes, Keyword.get(opts, :actor))
  end

  def create_event(attributes, opts \\ []) do
    org_id = Map.fetch!(attributes, :org_id)
    actor = Keyword.get(opts, :actor)
    changeset_opts = [actor: actor, authorize?: true, tenant: org_id]
    create_opts = [actor: actor, authorize?: true, tenant: org_id, domain: __MODULE__]

    attributes_and_arguments = Map.drop(attributes, [:org_id])

    Ash.transact(
      Ticketing.Events.Event,
      fn ->
        changeset =
          Ash.Changeset.for_create(
            Ticketing.Events.Event,
            :create_event,
            attributes_and_arguments,
            changeset_opts
          )

        with {:ok, event} <- Ash.create(changeset, create_opts) do
          event
        end
      end,
      tenant: org_id
    )
  end
end

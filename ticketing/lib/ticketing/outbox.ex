defmodule Ticketing.Outbox do
  @moduledoc """
  Owns tenant-scoped persistence for durable outbox events, finite dedupe
  reservations, and ordering cursors.
  """

  use Ash.Domain

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid.TenantRequired
  alias Ticketing.Outbox.{OutboxDedupeKey, OutboxStreamCursor}

  resources do
    resource Ticketing.Outbox.OutboxEvent
    resource Ticketing.Outbox.OutboxDedupeKey
    resource Ticketing.Outbox.OutboxStreamCursor
  end

  @doc """
  Reserves a validated EVT-1 identity for the proposed event until its supplied deadline.

  The caller supplies the event type and digest from descriptor validation and
  the deadline for that descriptor's window. PostgreSQL determines whether an
  existing reservation has expired.
  """
  @spec reserve_dedupe(String.t(), String.t(), DateTime.t(), String.t(), keyword()) ::
          {:ok, OutboxDedupeKey.t()} | {:error, term()}
  def reserve_dedupe(event_type, digest, active_until, event_id, opts) do
    params = %{
      event_type: event_type,
      dedupe_key_sha256: digest,
      active_until_utc: active_until,
      reserved_outbox_event_id: event_id
    }

    options = Keyword.put(action_options(opts, :reserve), :return_skipped_upsert?, true)

    case Ash.create(OutboxDedupeKey, params, options) do
      {:ok, %{__metadata__: %{upsert_skipped: true}}} ->
        {:error, :EVT_IDEMPOTENCY_REPLAY}

      result ->
        result
    end
  end

  @doc "Allocates the next sequence for a validated tenant ordering digest."
  @spec allocate_sequence(String.t(), keyword()) ::
          {:ok, OutboxStreamCursor.t()} | {:error, term()}
  def allocate_sequence(digest, opts) do
    Ash.create(
      OutboxStreamCursor,
      %{ordering_key_sha256: digest},
      action_options(opts, :allocate_sequence)
    )
  end

  @doc """
  Advances the stream's delivered sequence for the next allocated event.

  The cursor identifies the stream. PostgreSQL compares the event sequence
  against the current delivered sequence, even if the supplied cursor is stale.
  """
  @spec acknowledge_delivery(OutboxStreamCursor.t(), pos_integer(), keyword()) ::
          :ok | {:error, term()}
  def acknowledge_delivery(%OutboxStreamCursor{} = cursor, sequence, opts) do
    case opts[:tenant] do
      nil ->
        {:error, Ash.Error.to_error_class(TenantRequired.exception(resource: OutboxStreamCursor))}

      tenant ->
        # AshPostgres does not open a transaction for atomic updates by default.
        # Start one so the Repo hook sets the tenant when this action runs alone.
        result =
          Ash.transact(
            OutboxStreamCursor,
            fn -> acknowledge_in_transaction(cursor, sequence, opts) end,
            tenant: tenant
          )

        case result do
          {:ok, :ok} -> :ok
          {:ok, :stale} -> {:error, :LOCKS_OPTIMISTIC_CONFLICT}
          {:error, _error} = error -> error
        end
    end
  end

  defp acknowledge_in_transaction(cursor, sequence, opts) do
    case Ash.update(cursor, %{sequence: sequence}, action_options(opts, :acknowledge_delivery)) do
      {:ok, _cursor} ->
        :ok

      {:error, %Ash.Error.Invalid{errors: [%StaleRecord{}]}} ->
        :stale

      {:error, _error} = error ->
        error
    end
  end

  @doc false
  def tenant_actor?(%{org_id: org_id}, %{subject: %{tenant: org_id}}) when is_binary(org_id),
    do: true

  def tenant_actor?(_actor, _request), do: false

  defp action_options(opts, action) do
    [
      action: action,
      actor: opts[:actor],
      tenant: opts[:tenant],
      authorize?: true,
      context: %{private: %{outbox_interaction?: true}}
    ]
  end
end

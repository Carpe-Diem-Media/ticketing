defmodule Ticketing.Outbox do
  @moduledoc """
  Owns tenant-scoped persistence for durable outbox events, finite dedupe
  reservations, and ordering cursors.
  """

  use Ash.Domain

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid.TenantRequired
  alias Ash.Error.Unknown.UnknownError
  alias AshPostgres.DataLayer.Info, as: PostgresInfo

  alias Ticketing.Outbox.{
    EventDescriptor,
    OutboxDedupeKey,
    OutboxEvent,
    OutboxStreamCursor,
    SanitizingObanEngine
  }

  # EVT-1 v3.0.0 security_posture.data_retention_days
  @retention_days 365
  @envelope_keys ~w(org_id trace_id request_id registry_version_sha source event_time_utc)

  resources do
    resource Ticketing.Outbox.OutboxEvent
    resource Ticketing.Outbox.OutboxDedupeKey
    resource Ticketing.Outbox.OutboxStreamCursor
  end

  @doc """
  Enqueues an event within the private outbox boundary.

  The producer supplies a registered descriptor, trusted envelope context and
  canonical event data. A tenant-scoped producer transaction may wrap this call.
  A failed enqueue aborts that transaction as well.
  """
  @spec enqueue(EventDescriptor.t(), map(), map(), keyword()) ::
          {:ok, OutboxEvent.t()} | {:error, atom()}
  def enqueue(descriptor, context, payload, opts) do
    case Ash.transact(
           OutboxEvent,
           fn -> enqueue_in_transaction(descriptor, context, payload, opts) end,
           tenant: transaction_tenant(opts[:tenant])
         ) do
      {:ok, {:ok, event}} -> {:ok, event}
      {:error, %UnknownError{error: {:outbox_enqueue, code}}} -> {:error, code}
      {:error, _error} -> {:error, :ERR_INTERNAL}
    end
  end

  defp transaction_tenant(tenant) do
    case Ash.Type.cast_input(:uuid_v7, tenant) do
      {:ok, ^tenant} when is_binary(tenant) -> tenant
      _invalid -> nil
    end
  end

  defp enqueue_in_transaction(descriptor, context, payload, opts) do
    with :ok <- validate_enqueue_context(context, opts),
         {:ok, digests} <- EventDescriptor.digests(descriptor, context, payload),
         params = event_params(descriptor, context, payload, digests),
         {:ok, reservation} <-
           reserve_dedupe(
             params.event_type,
             params.dedupe_key_sha256,
             params.dedupe_window_seconds,
             params.outbox_event_id,
             opts
           ),
         {:ok, cursor} <- allocate_sequence(params.ordering_key_sha256, opts),
         envelope =
           Map.merge(params, %{
             ordering_sequence: cursor.last_enqueued_sequence,
             dedupe_active_until_utc: reservation.active_until_utc
           }),
         {:ok, event} <-
           Ash.create(OutboxEvent, %{envelope: envelope}, action_options(opts, :persist_pending)),
         :ok <- insert_initial_job(event, opts[:tenant]) do
      {:ok, event}
    else
      {:error, code} when is_atom(code) ->
        {:error, UnknownError.exception(error: {:outbox_enqueue, code})}

      {:error, _error} ->
        {:error, UnknownError.exception(error: {:outbox_enqueue, :ERR_INTERNAL})}
    end
  end

  defp validate_enqueue_context(
         %{
           "org_id" => org,
           "request_id" => request_id,
           "source" => source,
           "event_time_utc" => %DateTime{utc_offset: 0, std_offset: 0}
         } = context,
         opts
       )
       when is_binary(org) and is_binary(source) and source != "" do
    with true <- Enum.sort(Keyword.keys(opts)) == [:actor, :tenant],
         true <- Enum.all?(Map.keys(context), &(&1 in @envelope_keys)),
         {:ok, _uri} <- URI.new(source),
         true <- EventDescriptor.valid_request_id?(request_id) do
      if transaction_tenant(org) == org and org == opts[:tenant] and
           match?(%{org_id: ^org}, opts[:actor]) do
        :ok
      else
        {:error, :ERR_NOT_FOUND}
      end
    else
      _invalid -> {:error, :EVT_CONTEXT_MISSING}
    end
  end

  defp validate_enqueue_context(_context, _opts), do: {:error, :EVT_CONTEXT_MISSING}

  defp event_params(descriptor, context, payload, digests) do
    event_time = context["event_time_utc"]

    Map.merge(digests, %{
      outbox_event_id: generate_event_id(),
      cloud_event_id: Ash.UUIDv7.generate(),
      specversion: "1.0",
      source: context["source"],
      event_type: descriptor.event_type,
      event_time_utc: event_time,
      datacontenttype: "application/json",
      topic: descriptor.topic,
      registry_version_sha: context["registry_version_sha"],
      trace_id: context["trace_id"],
      request_id: context["request_id"],
      data: payload,
      dedupe_window_seconds: descriptor.dedupe_window_seconds,
      retention_deadline_at_utc: DateTime.add(event_time, @retention_days, :day)
    })
  end

  if Mix.env() == :test do
    # The Basic collision fixture controls the two event IDs in its own enqueue
    # processes. Release builds always use the normal UUIDv7 generator.
    defp generate_event_id do
      Process.delete({__MODULE__, :fixture_event_id}) || Ash.UUIDv7.generate()
    end
  else
    defp generate_event_id, do: Ash.UUIDv7.generate()
  end

  defp insert_initial_job(event, tenant) do
    # The enqueue tests can inject insertion faults through the generated trigger's
    # metadata callback. Producers cannot select a trigger or pass job options.
    trigger = Application.get_env(:ticketing, :outbox_enqueue_trigger, :deliver_event)
    context = %{org_id: tenant, event_id: event.outbox_event_id, request_id: event.request_id}
    payload = %{version: 1, args: %{org_id: tenant, outbox_event_id: event.outbox_event_id}}
    repo = PostgresInfo.repo(OutboxEvent, :mutate)

    with pid when is_pid(pid) <- Oban.whereis(Oban),
         %Oban.Config{engine: SanitizingObanEngine, repo: ^repo, get_dynamic_repo: nil} <-
           Oban.config(),
         %Oban.Job{id: id, conflict?: false, meta: %{"request_binding" => _binding}}
         when is_integer(id) <-
           SanitizingObanEngine.with_insertion_context(context, fn ->
             AshOban.run_trigger(event, trigger,
               tenant: tenant,
               action_arguments: %{ticketing_payload: payload},
               unique: [period: :infinity, states: :incomplete, fields: [:args, :queue, :worker]]
             )
           end) do
      :ok
    else
      _unconfirmed -> {:error, :ERR_INTERNAL}
    end
  rescue
    # run_trigger/3 uses Oban.insert!/1. Return a safe failure to Ash.
    _error in [RuntimeError, KeyError] -> {:error, :ERR_INTERNAL}
  end

  @doc """
  Reserves a validated EVT-1 identity for the proposed event.

  The caller supplies the event type and digest from descriptor validation and
  the descriptor's window in seconds. PostgreSQL uses transaction time to
  determine whether an existing reservation has expired and to set the new deadline.
  """
  @spec reserve_dedupe(String.t(), String.t(), pos_integer(), String.t(), keyword()) ::
          {:ok, OutboxDedupeKey.t()} | {:error, term()}
  def reserve_dedupe(event_type, digest, window_seconds, event_id, opts) do
    params = %{
      event_type: event_type,
      dedupe_key_sha256: digest,
      window_seconds: window_seconds,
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

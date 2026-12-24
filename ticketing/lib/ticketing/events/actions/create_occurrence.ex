defmodule Ticketing.Events.Actions.CreateOccurrence do
  @moduledoc """
  Creates a root Occurrence and enqueues its created event in one transaction.

  The Event row lock serializes creates for one Event, so the Occurrence count is exact.
  The Occurrence insert and the outbox writes commit or roll back together.
  """

  require Ash.Tracer
  require Logger

  alias Ash.Error.Query.NotFound
  alias Ash.Error.Unknown.UnknownError

  alias Ticketing.Events.{
    Event,
    Occurrence,
    OccurrenceAdmissionPolicy,
    OccurrenceCreatedDescriptor,
    OccurrenceCreateTransaction
  }

  alias Ticketing.Identity
  alias Ticketing.Identity.Authorization
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{OutboxDedupeKey, OutboxEvent, OutboxStreamCursor}

  @operation "EVT-2.create_occurrence"
  @telemetry [:ticketing, :events, :create_occurrence]
  @max_occurrences_per_event 2_000

  @request_keys [
    :org_id,
    :active_scope,
    :active_role,
    :actor_id,
    :actor_kind,
    :request_id,
    :trace_id
  ]

  # Ash drops the typed database error, so the scope records it from Ecto's query event,
  # which runs in the calling process. The entry is `{mode, slot}`. The slot is nil,
  # `:unclassified` or the first canonical `%{code, subcode}`.
  @query_event [:ticketing, :repo, :query]
  @evidence_handler {__MODULE__, :producer_errors}
  @scope_key {__MODULE__, :producer_errors}
  @known_ids_key {__MODULE__, :known_ids}

  def run(params, actor) do
    tracer = Application.get_env(:ash, :tracer)
    correlation = Map.take(params, [:request_id, :trace_id])
    valid_correlation? = valid_correlation?(correlation)

    metadata =
      if valid_correlation?,
        do: Map.put(correlation, :operation_id, @operation),
        else: %{operation_id: @operation}

    started_at = System.monotonic_time()

    Ash.Tracer.span :action, @operation, tracer do
      {result, ids} =
        with_known_ids(fn ->
          with {:ok, actor} <- authenticated_actor(actor),
               :ok <- validate_tenant(params[:org_id]) do
            transact(params, actor, valid_correlation?)
          end
        end)

      error_code =
        case result do
          {:ok, _occurrence} -> nil
          {:error, %{code: code}} -> code
        end

      outcome = metadata |> Map.merge(ids) |> Map.put(:error_code, error_code)
      Ash.Tracer.set_metadata(tracer, :action, outcome)
      Logger.debug("Occurrence create finished", Map.to_list(outcome))

      :telemetry.execute(
        @telemetry ++ [:stop],
        %{duration: System.monotonic_time() - started_at},
        %{operation_id: @operation, error_code: error_code}
      )

      result
    end
  end

  # A rollback discards the callback's values, so the IDs this call has verified are kept
  # beside the transaction for its terminal log and span. Input alone never sets one.
  defp with_known_ids(run) do
    previous = Process.put(@known_ids_key, %{})

    try do
      result = run.()
      {result, Process.get(@known_ids_key)}
    after
      if previous,
        do: Process.put(@known_ids_key, previous),
        else: Process.delete(@known_ids_key)
    end
  end

  defp know(key, id),
    do: Process.put(@known_ids_key, Map.put(Process.get(@known_ids_key), key, id))

  defp authenticated_actor(%{user_id: user_id} = actor) do
    case Ash.Type.cast_input(:uuid_v7, user_id) do
      {:ok, ^user_id} when is_binary(user_id) -> {:ok, actor}
      _ -> failure("ERR_UNAUTHENTICATED")
    end
  end

  defp authenticated_actor(_actor), do: failure("ERR_UNAUTHENTICATED")

  defp validate_tenant(org_id) do
    case Ash.Type.cast_input(:uuid_v7, org_id) do
      {:ok, ^org_id} when is_binary(org_id) -> :ok
      _ -> failure("ERR_NOT_FOUND")
    end
  end

  # The commit may have succeeded when this returns ERR_INTERNAL, so nothing retries it.
  defp transact(%{org_id: org_id} = params, actor, valid_correlation?) do
    resources = [Occurrence, OutboxDedupeKey, OutboxStreamCursor, OutboxEvent]
    create = fn -> create_in_transaction(params, actor, valid_correlation?) end

    result =
      Outbox.with_enqueue_errors(fn ->
        with_producer_errors(fn ->
          Ash.transact(resources, create, tenant: org_id)
        end)
      end)

    case result do
      {:ok, occurrence} -> {:ok, occurrence}
      {:error, {:producer, reason}} -> {:error, reason}
      {:error, %{code: _code, subcode: _subcode} = reason} -> {:error, reason}
      {:error, reason} -> enqueue_result(reason)
    end
  end

  defp enqueue_result(:EVT_CONTEXT_MISSING), do: failure("ERR_BAD_REQUEST", "EVT_CONTEXT_MISSING")
  defp enqueue_result(:EVT_INVALID_TYPE), do: failure("ERR_VALIDATION", "EVT_INVALID_TYPE")

  defp enqueue_result(:EVT_IDEMPOTENCY_REPLAY),
    do: failure("ERR_CONFLICT", "EVT_IDEMPOTENCY_REPLAY")

  defp enqueue_result(:ERR_NOT_FOUND), do: failure("ERR_NOT_FOUND")
  defp enqueue_result(:ERR_VALIDATION), do: failure("ERR_VALIDATION")
  defp enqueue_result(_reason), do: failure("ERR_INTERNAL")

  defp create_in_transaction(%{org_id: org_id} = params, actor, valid_correlation?) do
    invocation = make_ref()
    previous = Process.put(__MODULE__, {invocation, actor, org_id})

    opts = [
      actor: actor,
      tenant: org_id,
      authorize?: true,
      context: %{private: %{producer_invocation: invocation}}
    ]

    try do
      with :ok <- authorize(params, actor, org_id),
           {:ok, changeset} <- validate_input(params, actor, valid_correlation?, opts),
           event_query = event_query(changeset, opts),
           :ok <- require_event(event_query),
           :ok <- check_policy(changeset, opts),
           {:ok, descriptor} <- register_descriptor(),
           {:ok, deadline} <- arm(),
           :ok <- within(deadline),
           :ok <- event_query |> Ash.Query.lock(:for_update) |> require_event(),
           :ok <- within(deadline),
           :ok <- check_count(changeset, opts),
           :ok <- within(deadline),
           {:ok, occurrence} <- insert(changeset, params, descriptor, deadline),
           :ok <- within(deadline) do
        occurrence
      else
        {:error, %{code: code, subcode: subcode}} -> reject(code, subcode)
        {:error, error} -> {:error, error}
      end
    after
      if previous, do: Process.put(__MODULE__, previous), else: Process.delete(__MODULE__)
    end
  end

  defp authorize(params, actor, org_id) do
    tenant_opts = [actor: actor, tenant: org_id, authorize?: true]
    active_role = params[:active_role]

    result =
      with {:ok, membership} <-
             proof(Identity.probe_org_membership(actor.user_id, tenant_opts), "ERR_NOT_FOUND"),
           {:ok, user} <-
             session_proof(
               Identity.read_user_for_liveness(actor.user_id, actor: actor, authorize?: true)
             ),
           {:ok, session} <- read_session(actor, tenant_opts),
           {:ok, role_assignment} <- read_role(actor, active_role, tenant_opts),
           {:ok, true} <-
             authorize_capability(actor, %{
               org_id: org_id,
               active_role: active_role,
               active_scope: params[:active_scope],
               user: user,
               membership: membership,
               session: session,
               role_assignment: role_assignment
             }) do
        :ok
      end

    verdict = if result == :ok, do: :allow, else: :deny

    :telemetry.execute(@telemetry ++ [:authorization], %{count: 1}, %{
      operation_id: @operation,
      verdict: verdict
    })

    result
  end

  defp read_session(%{session_id: id, actor_kind: "human"}, opts) when is_binary(id) do
    case Ash.Type.cast_input(:uuid_v7, id) do
      {:ok, ^id} -> session_proof(Identity.read_session_for_liveness(id, opts))
      _ -> session_failure()
    end
  end

  defp read_session(_actor, _opts), do: session_failure()

  defp read_role(actor, role, opts) when is_binary(role) and role != "" do
    if String.valid?(role) and String.trim(role) != "" do
      proof(Identity.read_active_role_assignment(actor.user_id, role, opts), "ERR_FORBIDDEN")
    else
      failure("ERR_FORBIDDEN")
    end
  end

  defp read_role(_actor, _role, _opts), do: failure("ERR_FORBIDDEN")

  defp session_proof(result), do: proof(result, "ERR_UNAUTHENTICATED", "IAM_SESSION_EXPIRED")
  defp session_failure, do: failure("ERR_UNAUTHENTICATED", "IAM_SESSION_EXPIRED")

  defp proof(result, code, subcode \\ nil) do
    case result do
      {:ok, nil} -> failure(code, subcode)
      {:error, %Ash.Error.Invalid{errors: [%NotFound{}]}} -> failure(code, subcode)
      {:error, %Ash.Error.Forbidden{}} -> failure(code, subcode)
      other -> other
    end
  end

  defp authorize_capability(actor, arguments) do
    Authorization
    |> Ash.ActionInput.for_action(:authorize_occurrence_create, arguments,
      actor: actor,
      authorize?: true,
      domain: Identity
    )
    |> Ash.run_action()
    |> proof("ERR_FORBIDDEN")
  end

  # The nullable sales instants must still be supplied, and the caller's actor claim must
  # match the proven actor.
  defp validate_input(params, actor, valid_correlation?, opts) do
    supplied? =
      Map.has_key?(params, :sales_open_at_utc) and is_map_key(params, :sales_close_at_utc)

    actor? = params[:actor_id] == actor.user_id and params[:actor_kind] == actor.actor_kind

    changeset =
      Ash.Changeset.for_create(Occurrence, :create, occurrence_input(params), opts)

    if valid_correlation? and supplied? and actor? and changeset.valid?,
      do: {:ok, changeset},
      else: failure("ERR_VALIDATION")
  end

  defp occurrence_input(params) do
    input = Map.drop(params, @request_keys)

    if input[:reentry_policy] == "scan_out_required",
      do: input,
      else: Map.drop(input, [:check_out_open_at_utc, :check_out_close_at_utc])
  end

  defp event_query(changeset, opts) do
    event_id = Ash.Changeset.get_attribute(changeset, :event_id)
    Ash.Query.for_read(Event, :read_for_occurrence_create, %{event_id: event_id}, opts)
  end

  defp require_event(query) do
    case Ash.read_one(query) do
      {:ok, nil} ->
        failure("ERR_NOT_FOUND")

      {:ok, event} ->
        know(:event_id, event.event_id)
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  defp check_policy(changeset, opts) do
    query = Ash.Query.for_read(OccurrenceAdmissionPolicy, :read_for_occurrence_create, %{}, opts)

    case Ash.read_one(query) do
      {:ok, nil} -> failure("ERR_PRECONDITION", "EVT_ADMISSION_POLICY_MISSING")
      {:ok, policy} -> check_window(changeset.attributes, policy)
      {:error, error} -> {:error, error}
    end
  end

  # Integer microseconds keep the comparison exact for limits of any size.
  defp check_window(occurrence, policy) do
    [starts, ends, open, close] =
      Enum.map(
        [:starts_at_utc, :ends_at_utc, :check_in_open_at_utc, :check_in_close_at_utc],
        &DateTime.to_unix(Map.fetch!(occurrence, &1), :microsecond)
      )

    if open <= close and
         starts - open <= policy.max_check_in_early_seconds * 1_000_000 and
         close - ends <= policy.max_check_in_late_seconds * 1_000_000,
       do: :ok,
       else: failure("ERR_VALIDATION", "EVT_CHECK_IN_WINDOW_OUT_OF_POLICY")
  end

  defp register_descriptor do
    with {:error, code} <- OccurrenceCreatedDescriptor.register(), do: enqueue_result(code)
  end

  defp arm do
    case OccurrenceCreateTransaction.arm() do
      {:ok, deadline} ->
        set_mode(:armed)
        {:ok, deadline}

      :error ->
        failure("ERR_INTERNAL")
    end
  end

  defp within(deadline) do
    if OccurrenceCreateTransaction.expired?(deadline), do: failure("ERR_TIMEOUT"), else: :ok
  end

  defp check_count(changeset, opts) do
    event_id = Ash.Changeset.get_attribute(changeset, :event_id)

    Occurrence
    |> Ash.Query.for_read(:read_for_occurrence_create, %{event_id: event_id}, opts)
    |> Ash.count()
    |> case do
      {:ok, count} when count < @max_occurrences_per_event -> :ok
      {:ok, _full} -> failure("ERR_PRECONDITION")
      {:error, error} -> {:error, error}
    end
  end

  defp insert(changeset, params, descriptor, deadline) do
    changeset
    |> Ash.Changeset.after_action(fn _changeset, occurrence ->
      know(:occurrence_id, occurrence.occurrence_id)

      case within(deadline) do
        :ok -> enqueue(occurrence, params, descriptor)
        {:error, %{code: code, subcode: subcode}} -> reject(code, subcode)
      end
    end)
    |> Ash.create()
  end

  defp enqueue(occurrence, %{request_id: request_id, trace_id: trace_id}, descriptor) do
    set_mode(:enqueue)

    result =
      Outbox.enqueue(
        descriptor,
        OccurrenceCreatedDescriptor.context(occurrence, request_id, trace_id),
        OccurrenceCreatedDescriptor.data(occurrence),
        tenant: occurrence.org_id,
        actor: %{org_id: occurrence.org_id}
      )

    with {:ok, _event} <- result do
      set_mode(:armed)
      {:ok, occurrence}
    end
  end

  @doc false
  # A direct Ash call can supply context, so authorization requires the matching
  # invocation reference held by this process while its create runs.
  def authorized?(actor, %{subject: %{tenant: tenant, context: context}}) do
    case context[:private][:producer_invocation] do
      ref when is_reference(ref) -> Process.get(__MODULE__) == {ref, actor, tenant}
      _ -> false
    end
  end

  def authorized?(_actor, _request), do: false

  @doc false
  # Runs the complete outer transaction, commit included, and returns each failure outside
  # enqueue as the tag that `Outbox.with_enqueue_errors/1` accepts from a producer.
  def with_producer_errors(run) when is_function(run, 0) do
    if Process.get(@scope_key) || not attach_evidence() do
      tag("ERR_INTERNAL")
    else
      Process.put(@scope_key, {:open, nil})

      try do
        conclude(run.())
      rescue
        error ->
          if database_error?(error) or Ash.Error.ash_error?(error),
            do: conclude({:error, error}),
            else: reraise(error, __STACKTRACE__)
      after
        Process.delete(@scope_key)
      end
    end
  end

  defp database_error?(%module{}), do: module in [Postgrex.Error, DBConnection.ConnectionError]

  defp conclude(result) do
    case {Process.get(@scope_key), result} do
      {{_mode, nil}, {:ok, _value}} ->
        result

      # A confirmed commit contradicts the recorded failure, so neither is claimed.
      {_scope, {:ok, _value}} ->
        tag("ERR_INTERNAL")

      {{_mode, %{code: code, subcode: subcode}}, _failed} ->
        tag(code, subcode)

      # The enqueue wrapper classifies its own failure.
      {{:enqueue, _slot}, _failed} ->
        {:error, UnknownError.exception(error: :unclassified)}

      {_scope, {:error, error}} ->
        {code, subcode} = translate(error)
        tag(code, subcode)
    end
  end

  # ERR-1 mappings.ash_3. A container's class can hide a more specific nested error.
  defp translate(error) do
    errors = error |> Ash.Error.to_error_class() |> nested_errors()
    leaf? = fn module -> Enum.any?(errors, &is_struct(&1, module)) end
    class? = fn class -> Enum.any?(errors, &(Map.get(&1, :class) == class)) end

    cond do
      leaf?.(NotFound) -> {"ERR_NOT_FOUND", nil}
      leaf?.(Ash.Error.Invalid.Timeout) -> {"ERR_TIMEOUT", nil}
      leaf?.(Ash.Error.Invalid.TenantRequired) -> {"ERR_FORBIDDEN", "TEN_TENANT_CONTEXT_MISSING"}
      class?.(:forbidden) -> {"ERR_FORBIDDEN", nil}
      class?.(:invalid) -> {"ERR_VALIDATION", nil}
      true -> {"ERR_INTERNAL", nil}
    end
  end

  defp nested_errors(%{errors: errors} = error) when is_list(errors),
    do: [error | Enum.flat_map(errors, &nested_errors/1)]

  defp nested_errors(error) when is_map(error), do: [error]
  defp nested_errors(_error), do: []

  # Every failure this action decides passes through here before the rollback.
  defp reject(code, subcode) do
    record(%{code: code, subcode: subcode})
    tag(code, subcode)
  end

  defp tag(code, subcode \\ nil) do
    reason = %{code: code, subcode: subcode}
    {:error, UnknownError.exception(error: {:outbox_producer, reason})}
  end

  defp set_mode(mode) do
    {_previous, slot} = Process.get(@scope_key)
    Process.put(@scope_key, {mode, slot})
  end

  # The first canonical result stays. It may replace `:unclassified`, never the reverse.
  defp record(evidence) do
    case Process.get(@scope_key) do
      {mode, slot} when mode != :enqueue and slot in [nil, :unclassified] ->
        Process.put(@scope_key, {mode, evidence})

      _closed ->
        :ok
    end

    :ok
  end

  @doc false
  # Telemetry detaches a handler that raises, so every event shape must return. A failing
  # rollback follows the real failure and is not evidence.
  def record_query_error(_event, _measurements, metadata, _config) do
    case metadata do
      %{query: "rollback"} ->
        :ok

      %{repo: Ticketing.Repo, result: {:error, error}} ->
        with {mode, _slot} <- Process.get(@scope_key), do: record(error_result(error, mode))
        :ok

      _event ->
        :ok
    end
  end

  defp error_result(%Postgrex.Error{postgres: %{code: code}}, mode) do
    case code do
      code when code in [:deadlock_detected, :serialization_failure] ->
        %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}

      :unique_violation ->
        %{code: "ERR_CONFLICT", subcode: "LOCKS_UNIQUE_VIOLATION"}

      # Before the timer is armed, another setting could have caused this timeout.
      :transaction_timeout when mode == :armed ->
        %{code: "ERR_TIMEOUT", subcode: nil}

      # The create requests no NOWAIT lock, so only a lock timeout raises this.
      :lock_not_available ->
        %{code: "ERR_TIMEOUT", subcode: nil}

      # An RLS denial must look like a missing Event.
      :insufficient_privilege ->
        %{code: "ERR_NOT_FOUND", subcode: nil}

      _other ->
        :unclassified
    end
  end

  defp error_result(_error, _mode), do: :unclassified

  defp attach_evidence do
    unless evidence_attached?() do
      # A concurrent create may attach the same handler first.
      :telemetry.attach(@evidence_handler, @query_event, &__MODULE__.record_query_error/4, nil)
    end

    evidence_attached?()
  end

  defp evidence_attached? do
    handler = &__MODULE__.record_query_error/4

    Enum.any?(
      :telemetry.list_handlers(@query_event),
      &match?(%{id: @evidence_handler, event_name: @query_event, function: ^handler}, &1)
    )
  end

  defp valid_correlation?(%{request_id: request_id, trace_id: trace_id}) do
    correlation_id?(request_id) and correlation_id?(trace_id)
  end

  defp valid_correlation?(_correlation), do: false

  defp correlation_id?(id) do
    is_binary(id) and byte_size(id) in 1..128 and Regex.match?(~r/\A[a-zA-Z0-9._-]+\z/, id)
  end

  defp failure(code, subcode \\ nil), do: {:error, %{code: code, subcode: subcode}}
end

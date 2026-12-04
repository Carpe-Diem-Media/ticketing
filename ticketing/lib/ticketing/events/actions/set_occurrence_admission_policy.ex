defmodule Ticketing.Events.Actions.SetOccurrenceAdmissionPolicy do
  @moduledoc false

  require Ash.Tracer
  require Logger

  alias Ash.Error.Query.NotFound
  alias Ash.Error.Unknown.UnknownError
  alias Ticketing.Events.OccurrenceAdmissionPolicy
  alias Ticketing.Identity
  alias Ticketing.Identity.Authorization

  @operation "EVT-2.set_occurrence_admission_policy"
  @telemetry [:ticketing, :events, :set_occurrence_admission_policy]
  @fields [:max_check_in_early_seconds, :max_check_in_late_seconds]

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
      result =
        with {:ok, actor} <- authenticated_actor(actor),
             :ok <- validate_tenant(params[:org_id]) do
          transact(params, actor, valid_correlation?)
        end

      error_code =
        case result do
          {:ok, _policy} -> nil
          {:error, %{code: code}} -> code
        end

      Ash.Tracer.set_metadata(tracer, :action, Map.put(metadata, :error_code, error_code))

      Logger.debug(
        "Occurrence admission policy set finished",
        Map.to_list(Map.put(metadata, :error_code, error_code))
      )

      :telemetry.execute(
        @telemetry ++ [:stop],
        %{duration: System.monotonic_time() - started_at},
        %{operation_id: @operation, error_code: error_code}
      )

      result
    end
  end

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

  defp transact(%{org_id: org_id} = params, actor, valid_correlation?) do
    case Ash.transact(
           OccurrenceAdmissionPolicy,
           fn -> set_in_transaction(params, actor, org_id, valid_correlation?) end,
           tenant: org_id
         ) do
      {:ok, policy} -> {:ok, policy}
      {:error, error} -> canonical_error(error)
    end
  rescue
    error in [Postgrex.Error, DBConnection.ConnectionError] ->
      canonical_error(error)
  end

  defp set_in_transaction(params, actor, org_id, valid_correlation?) do
    with :ok <- authorize(params, actor, org_id),
         :ok <- validate_input(params, valid_correlation?),
         {:ok, policy} <- upsert(params, actor, org_id) do
      policy
    else
      {:error, %{code: code, subcode: subcode}} ->
        {:error, UnknownError.exception(error: {__MODULE__, code, subcode})}

      {:error, error} ->
        {:error, error}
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
    proof(Identity.read_active_role_assignment(actor.user_id, role, opts), "ERR_FORBIDDEN")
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
    |> Ash.ActionInput.for_action(:authorize_occurrence_admission_policy_manage, arguments,
      actor: actor,
      authorize?: true,
      domain: Identity
    )
    |> Ash.run_action()
  end

  defp validate_input(params, valid_correlation?) do
    cond do
      not Enum.all?(@fields, fn field ->
        value = params[field]
        is_integer(value) and value >= 0
      end) ->
        failure("ERR_VALIDATION", "EVT_ADMISSION_POLICY_INVALID")

      not valid_correlation? ->
        failure("ERR_VALIDATION")

      true ->
        :ok
    end
  end

  defp valid_correlation?(%{request_id: request_id, trace_id: trace_id}) do
    correlation_id?(request_id) and correlation_id?(trace_id)
  end

  defp valid_correlation?(_correlation), do: false

  defp correlation_id?(id) do
    is_binary(id) and byte_size(id) in 1..128 and Regex.match?(~r/\A[a-zA-Z0-9._-]+\z/, id)
  end

  defp upsert(params, actor, org_id) do
    values = Map.take(params, @fields)
    invocation = make_ref()
    previous = Process.put(__MODULE__, {invocation, actor, org_id})

    try do
      Ash.create(OccurrenceAdmissionPolicy, values,
        action: :set_occurrence_admission_policy,
        actor: actor,
        tenant: org_id,
        authorize?: true,
        context: %{private: %{policy_invocation: invocation}}
      )
    after
      if previous, do: Process.put(__MODULE__, previous), else: Process.delete(__MODULE__)
    end
  end

  # A direct Ash call can supply context, so authorization requires the matching
  # invocation reference held by this process after completing Identity proof.
  def authorized_write?(actor, %{changeset: changeset}) do
    case changeset.context[:private][:policy_invocation] do
      ref when is_reference(ref) -> Process.get(__MODULE__) == {ref, actor, changeset.tenant}
      _ -> false
    end
  end

  defp canonical_error(error) do
    case classify(error) do
      {code, subcode} -> failure(code, subcode)
      nil -> failure("ERR_INTERNAL")
    end
  end

  defp classify(%UnknownError{error: {__MODULE__, code, subcode}}), do: {code, subcode}

  # AshPostgres normalizes Postgrex exceptions through Splode, which keeps the
  # driver header but discards the original exception. Never return its text.
  defp classify(%UnknownError{error: message}) when is_binary(message) do
    driver_header = ~r/\A\*\* \(Postgrex\.Error\) \S+ ([0-9A-Z]{5}) \([a-z_]+\) ([^\n]*)/

    case Regex.run(driver_header, message, capture: :all_but_first) do
      [code, reason] -> classify_sqlstate(code, reason)
      nil -> nil
    end
  end

  defp classify(%Postgrex.Error{postgres: %{pg_code: code, message: reason}}) do
    classify_sqlstate(code, reason)
  end

  defp classify(%Ash.Error.Invalid.Unavailable{reason: "canceling statement due to lock timeout"}) do
    {"ERR_TIMEOUT", nil}
  end

  defp classify(%Ash.Error.Forbidden{}), do: {"ERR_FORBIDDEN", nil}
  defp classify(%{errors: errors}) when is_list(errors), do: Enum.find_value(errors, &classify/1)
  defp classify(_error), do: nil

  defp classify_sqlstate(code, _reason) when code in ["40P01", "40001"] do
    {"ERR_CONFLICT", "LOCKS_DEADLOCK_OR_SERIALIZATION"}
  end

  defp classify_sqlstate("25P04", _reason), do: {"ERR_TIMEOUT", nil}

  defp classify_sqlstate("57014", "canceling statement due to statement timeout") do
    {"ERR_TIMEOUT", nil}
  end

  defp classify_sqlstate("55P03", "canceling statement due to lock timeout") do
    {"ERR_TIMEOUT", nil}
  end

  defp classify_sqlstate(_code, _reason), do: nil

  defp failure(code, subcode \\ nil), do: {:error, %{code: code, subcode: subcode}}
end

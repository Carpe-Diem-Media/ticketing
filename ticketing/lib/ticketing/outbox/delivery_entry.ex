defmodule Ticketing.Outbox.DeliveryEntry do
  @moduledoc false

  require Ash.Query

  alias Ash.Error.Unknown
  alias Ash.Error.Unknown.UnknownError
  alias AshOban.Errors.{CancelJob, TriggerNoLongerApplies}
  alias Ticketing.Outbox.{OutboxEvent, SanitizingObanEngine}

  def run(input, %{actor: nil, tenant: tenant}) do
    case identity(input.context, tenant) do
      {:ok, refs} -> lookup(refs, input.context)
      :error -> {:error, CancelJob.exception(reason: :invalid_delivery_identity)}
    end
  end

  def run(_input, _context), do: {:error, CancelJob.exception(reason: :invalid_delivery_identity)}

  def prepare(query, _context) do
    case identity(query.context, query.tenant) do
      {:ok, %{org_id: org, event_id: event}} ->
        query
        |> Ash.Query.filter(org_id == ^org and outbox_event_id == ^event)
        |> Ash.Query.select([:request_id])
        |> Ash.Query.around_transaction(&sanitize_read/2)

      :error ->
        Ash.Query.add_error(query, failure())
    end
  end

  # TICK-78 owns the fenced recovery write. This action has no write path.
  def reject_recovery(changeset, _context) do
    case identity(changeset.context, changeset.tenant) do
      {:ok, %{request_id: request_id}} when request_id == changeset.data.request_id ->
        Ash.Changeset.add_error(changeset, TriggerNoLongerApplies.exception([]))

      _invalid ->
        # The update policy denies this action. Ash attaches the denied changeset
        # before calling this hook. Replace that error before AshOban receives it.
        Ash.Changeset.after_transaction(changeset, fn _changeset, {:error, _denial} ->
          {:error, failure()}
        end)
    end
  end

  defp sanitize_read(query, read) do
    case read.(query) do
      {:error, _error} -> {:error, failure()}
      result -> result
    end
  rescue
    _error -> {:error, failure()}
  end

  defp lookup(refs, context) do
    result =
      OutboxEvent
      |> Ash.Query.set_context(context)
      |> Ash.Query.for_read(:read_for_delivery_recovery, %{},
        actor: nil,
        tenant: refs.org_id,
        authorize?: true
      )
      |> Ash.read_one()

    case result do
      {:ok, %OutboxEvent{request_id: request_id}} when request_id == refs.request_id ->
        # A read alone cannot acknowledge delivery. Claim and dispatcher are added by TICK-77.
        {:error, failure("ERR_UNAVAILABLE")}

      _failure ->
        {:error, failure()}
    end
  rescue
    _error -> {:error, failure()}
  end

  defp identity(%{private: %{ash_oban?: true}, ash_oban: %{job: job}}, tenant) do
    case SanitizingObanEngine.delivery_identity(job) do
      {:ok, %{org_id: ^tenant} = refs} -> {:ok, refs}
      _invalid -> :error
    end
  rescue
    _error -> :error
  end

  defp identity(_context, _tenant), do: :error

  # AshOban formats failures before the Oban engine sees them. The explicit empty
  # trace lets Ash.run_action!/2 re-raise the bounded error without exporting frames.
  defp failure(code \\ "ERR_INTERNAL") do
    trace = %Splode.Stacktrace{stacktrace: []}
    error = UnknownError.exception(error: code, stacktrace: trace)
    Unknown.exception(errors: [error], stacktrace: trace)
  end
end

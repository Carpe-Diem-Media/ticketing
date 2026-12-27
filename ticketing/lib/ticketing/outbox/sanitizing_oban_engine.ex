defmodule Ticketing.Outbox.SanitizingObanEngine do
  @moduledoc """
  The Ticketing queue engine wrapping the qualified Oban Basic build.

  Only the engine mutates queue execution metadata. Fetch writes the execution token
  in the claim update. All worker acknowledgements fence on that token. Upgrading
  Oban requires re-qualifying the fetch query and the acknowledgement callbacks.

  Instance capabilities are supplied by trusted configuration. The signer is used
  only in the fresh insertion callback. The verifier and evidence reader are used at
  acknowledgement, including from the detached producer task. The reader receives
  validated tenant, event, execution token and request IDs, the acknowledgement
  `branch` and the execution `phase`, plus the remaining time in milliseconds. It
  must finish its authorized primary read before returning
  `{:ok, :ordinary, classification}`, `{:ok, :committed_recovery, classification}` or
  `:unknown`. Ordinary evidence requires verified transaction end or non-entry and
  the absence of a matching committed non-retryable recovery. Classification
  contains the ERR-1 `code` and `retryable` fields.

  Each fetch carries one in-memory reference bound to its execution token. The first
  governed worker entry and the first acknowledgement compete for it, so an
  acknowledgement that wins proves no governed work from that fetch can start. An
  `:entered` phase proves nothing about the transaction outcome.
  """

  @behaviour Oban.Engine

  import Ecto.Query

  alias Ecto.Changeset
  alias Oban.Engines.Basic
  alias Oban.Job
  alias Oban.Repo
  alias Ticketing.Outbox.{DeliveryBackoff, EventDescriptor, JobKeyring}
  alias Ticketing.Outbox.Jobs.DeliverEventWorker

  # Oban.Worker.from_string/1 accepts the alias with or without its Elixir prefix.
  @delivery_workers [inspect(DeliverEventWorker), Atom.to_string(DeliverEventWorker)]
  @claim_fields List.delete(Job.__schema__(:fields), :args)
  @ack_budget 30_000

  # Slots of the per-fetch reference. The admission slot holds zero while open, the
  # admitted worker as a positive integer or the closing process as a negative one.
  @deadline_slot 1
  @admission_slot 2
  @binding_slot 3
  @evidence_key {__MODULE__, :evidence}

  @err_categories %{
    "ERR_VALIDATION" => {"validation", false},
    "ERR_BAD_REQUEST" => {"validation", false},
    "ERR_UNAUTHENTICATED" => {"authn", false},
    "ERR_FORBIDDEN" => {"authz", false},
    "ERR_NOT_FOUND" => {"not_found", false},
    "ERR_CONFLICT" => {"conflict", true},
    "ERR_PRECONDITION" => {"conflict", false},
    "ERR_RATE_LIMITED" => {"rate_limited", true},
    "ERR_TIMEOUT" => {"timeout", true},
    "ERR_UNAVAILABLE" => {"unavailable", true},
    "ERR_THIRD_PARTY" => {"third_party", true},
    "ERR_INTERNAL" => {"internal", true}
  }

  @doc false
  def with_insertion_context(context, run) when is_function(run, 0) do
    key = {__MODULE__, :insert_context}
    previous = Process.put(key, context)

    try do
      run.()
    after
      if is_nil(previous), do: Process.delete(key), else: Process.put(key, previous)
    end
  end

  @impl true
  defdelegate init(conf, opts), to: Basic
  @impl true
  defdelegate put_meta(conf, meta, key, value), to: Basic
  @impl true
  defdelegate check_meta(conf, meta, running), to: Basic
  @impl true
  defdelegate refresh(conf, meta), to: Basic
  @impl true
  defdelegate shutdown(conf, meta), to: Basic
  @impl true
  defdelegate stage_jobs(conf, queryable, opts), to: Basic
  @impl true
  defdelegate check_available(conf), to: Basic

  @impl true
  def fetch_jobs(_conf, %{paused: true} = meta, _running), do: {:ok, {meta, []}}

  def fetch_jobs(_conf, %{limit: limit} = meta, running) when map_size(running) >= limit,
    do: {:ok, {meta, []}}

  def fetch_jobs(conf, meta, running) do
    demand = meta.limit - map_size(running)
    queue = meta.queue
    by = [meta.node, meta.uuid]
    now = DateTime.utc_now()

    ready =
      from job in Job,
        where: job.queue == ^queue and job.state == "available",
        order_by: [job.priority, job.scheduled_at, job.id],
        limit: ^demand,
        lock: "FOR UPDATE SKIP LOCKED",
        select: %{id: job.id}

    # Materialization preserves demand even if the planner reorders the UPDATE.
    claimed =
      Job
      |> with_cte("ready_jobs", as: ^ready, materialized: true)
      |> join(:inner, [job], ready in fragment(~s("ready_jobs")), on: ready.id == job.id)
      |> where([job], job.attempt < job.max_attempts)
      |> select([job], struct(job, ^@claim_fields))
      |> select_merge([job], %{
        args:
          fragment(
            "CASE WHEN ? AND jsonb_typeof(?) IS DISTINCT FROM 'object' THEN NULL ELSE ? END",
            job.worker in ^@delivery_workers,
            job.args,
            job.args
          )
      })
      |> update([job],
        set: [
          state: "executing",
          attempted_at: ^now,
          attempted_by: ^by,
          meta: fragment("jsonb_set(?, '{execution_token}', to_jsonb(uuidv7()::text))", job.meta)
        ],
        inc: [attempt: 1]
      )

    Repo.transaction(conf, fn ->
      # RETURNING contains the stored arguments. Dispatch telemetry receives only
      # the validated jobs below, and this query cannot export the untrusted rows.
      {_count, jobs} = Repo.update_all(conf, claimed, [], log: false, telemetry_event: nil)
      {dispatchable, rejected} = Enum.split_with(jobs, &dispatchable?/1)
      Enum.each(rejected, &report_rejected_dispatch(conf, &1))

      # The executor and producer share the acknowledgement deadline and admission.
      jobs =
        Enum.map(dispatchable, fn job ->
          %{job | meta: Map.put(job.meta, :ack_deadline, new_execution_reference(job))}
        end)

      {meta, jobs}
    end)
  end

  defp dispatchable?(%Job{worker: worker, args: args})
       when worker in @delivery_workers,
       do: match?({:ok, _refs}, delivery_references(args))

  defp dispatchable?(_job), do: true

  defp report_rejected_dispatch(conf, job) do
    # The fetched execution stays unconfirmed. Verify its stored request
    # binding without using the malformed refs or opening a governed lookup.
    metadata = %{outcome: :invalid_delivery_args}

    :telemetry.execute(
      [:ticketing, :outbox, :queue_dispatch],
      %{count: 1},
      Map.merge(metadata, verified_rejection_correlation(conf, job))
    )
  end

  defp verified_rejection_correlation(conf, job) do
    case verify_binding(conf, job, job.meta) do
      {:ok, request_id} -> %{request_id: request_id}
      :error -> %{}
    end
  rescue
    _unavailable_verifier -> %{}
  end

  @impl true
  def complete_job(conf, job), do: acknowledge(conf, job, :complete, nil)

  @impl true
  def snooze_job(conf, job, seconds) when seconds in 0..30,
    do: acknowledge(conf, job, :snooze, seconds)

  def snooze_job(_conf, _job, _seconds), do: emit(:snooze, :unconfirmed)

  @impl true
  def error_job(conf, job, seconds), do: acknowledge(conf, job, :retry, seconds)

  @impl true
  def discard_job(conf, job), do: acknowledge(conf, job, :discard, nil)

  @impl true
  def cancel_job(conf, %Job{unsaved_error: error} = job) when is_map(error),
    do: acknowledge(conf, job, :cancel, nil)

  def cancel_job(_conf, _job), do: emit(:cancel, :stale)

  @impl true
  def insert_job(conf, changeset, opts) do
    context = Process.delete({__MODULE__, :insert_context})

    with nil <- Changeset.get_change(changeset, :replace),
         nil <- Changeset.get_field(changeset, :id),
         0 <- Changeset.get_field(changeset, :attempt),
         true <- Changeset.get_field(changeset, :state) in ["available", "scheduled"],
         false <- Keyword.has_key?(opts, :on_conflict),
         "integrations" <- Changeset.get_field(changeset, :queue),
         true <- protected_uniqueness?(Changeset.get_change(changeset, :unique)),
         {:ok, encoded_args} <- Jason.encode(Changeset.get_field(changeset, :args)),
         true <- byte_size(encoded_args) < 8_192,
         args = Jason.decode!(encoded_args),
         {:ok, %{org_id: org_id, event_id: event_id}} <- references(args),
         %{org_id: ^org_id, event_id: ^event_id, request_id: request_id} <- context,
         true <- EventDescriptor.valid_request_id?(request_id) do
      cleaned =
        changeset
        |> Changeset.put_change(:attempted_by, nil)
        |> Changeset.put_change(:meta, %{})
        |> Changeset.put_change(:tags, [])
        |> Changeset.put_change(:errors, [])

      bind_insert_transaction(conf, cleaned, opts, args, request_id)
    else
      _invalid -> {:error, :unbound_job}
    end
  end

  defp bind_insert_transaction(conf, changeset, opts, args, request_id) do
    insert = fn -> insert_bound(conf, changeset, opts, args, request_id) end

    case Repo.transaction(conf, insert, retry: 0) do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert_bound(conf, changeset, opts, args, request_id) do
    case Basic.insert_job(conf, changeset, Keyword.put(opts, :retry, false)) do
      {:ok, %Job{id: id, conflict?: false} = job} when is_integer(id) ->
        sign_bound_job(conf, job, args, request_id)

      _unconfirmed ->
        {:error, :new_row_unconfirmed}
    end
  end

  defp protected_uniqueness?(%{fields: fields, keys: [], period: :infinity, states: states}) do
    Enum.sort(fields) == [:args, :queue, :worker] and
      Enum.sort(states) == Enum.sort(Job.unique_states(:incomplete))
  end

  defp protected_uniqueness?(_unique), do: false

  defp sign_bound_job(conf, job, args, request_id) do
    query =
      from(row in Job,
        where:
          row.id == ^job.id and row.args == ^args and row.queue == ^job.queue and
            row.worker == ^job.worker and row.state == ^job.state and row.meta == ^%{},
        select: row
      )

    with %Job{} <- Repo.one(conf, query),
         {:ok, key_id, signature} when is_binary(key_id) and is_binary(signature) <-
           sign(signing_material(conf), binding_input(conf, job, request_id)),
         binding = %{
           "request_id" => request_id,
           "key_id" => key_id,
           "signature" => Base.url_encode64(signature, padding: false)
         },
         meta = %{"request_binding" => binding},
         {1, [%Job{args: ^args, meta: ^meta} = bound]} <-
           Repo.update_all(conf, query, set: [meta: meta]),
         true <- bound.worker == job.worker and bound.state == job.state,
         {:ok, ^request_id} <- verify_binding(conf, bound, bound.meta) do
      {:ok, bound}
    else
      _unknown -> Repo.rollback(conf, :signing_failed)
    end
  end

  defp signing_material(conf),
    do: Application.get_env(:ticketing, :outbox_job_signing, %{})[conf.name]

  defp sign(signer, input) when is_function(signer, 1), do: signer.(input)
  defp sign(material, input), do: JobKeyring.sign(material, input)

  @impl true
  def insert_all_jobs(_conf, _changesets, _opts), do: []

  @impl true
  def cancel_all_jobs(_conf, _queryable), do: {:ok, []}
  @impl true
  def delete_job(_conf, _job), do: :ok
  @impl true
  def delete_all_jobs(_conf, _queryable), do: {:ok, []}
  @impl true
  def retry_job(_conf, _job), do: :ok
  @impl true
  def retry_all_jobs(_conf, _queryable), do: {:ok, []}
  @impl true
  def update_job(_conf, _job, _changes), do: {:error, :protected_job}
  @impl true
  def prune_jobs(_conf, _queryable, _opts), do: {:ok, []}
  @impl true
  def rescue_jobs(_conf, _queryable, _opts), do: {:ok, []}

  defp acknowledge(conf, job, action, seconds) do
    with token when is_binary(token) <- execution_token(job),
         {:ok, reference} <- execution_reference(job) do
      deadline = acknowledgement_deadline(reference)
      # Close admission in the acknowledging process, not in the bounded task.
      phase = close_admission(reference, process_id(self()))

      result =
        bounded(deadline, fn ->
          acknowledge_current(conf, job, token, {action, phase}, seconds, deadline)
        end)

      emit(action, result)
    else
      nil -> emit(action, :stale)
      # Without its own reference the execution has no budget and no phase. Reject it
      # before any query, and leave the clock of a copied reference untouched.
      :error -> emit(action, :unconfirmed)
    end
  end

  defp acknowledge_current(conf, job, token, {action, phase}, seconds, deadline) do
    case read_execution(conf, job, token, deadline) do
      {:ok, _stored} when phase == :ambiguous ->
        :unconfirmed

      {:ok, stored} when action in [:complete, :snooze] ->
        persist(conf, job, stored, token, action, change(action, seconds, nil), nil, deadline)

      {:ok, stored} ->
        apply_error_ack(conf, job, stored, token, {action, phase}, seconds, deadline)

      outcome ->
        outcome
    end
  end

  defp execution_token(%Job{meta: %{"execution_token" => token}}) when is_binary(token), do: token
  defp execution_token(_job), do: nil

  defp acknowledgement_deadline(clock) do
    deadline = System.monotonic_time(:millisecond) + @ack_budget

    case :atomics.compare_exchange(clock, @deadline_slot, 0, deadline) do
      :ok -> deadline
      existing -> existing
    end
  end

  defp new_execution_reference(job) do
    reference = :atomics.new(3, signed: true)
    :atomics.put(reference, @binding_slot, execution_binding(job))
    reference
  end

  # A copied or mismatched reference must not certify another execution.
  defp execution_binding(%Job{id: id, meta: %{"execution_token" => token}}) do
    <<binding::62, _rest::bitstring>> =
      :crypto.hash(:sha256, :erlang.term_to_binary({id, token}))

    binding
  end

  defp execution_reference(%Job{meta: %{"execution_token" => _, ack_deadline: reference}} = job) do
    if :atomics.info(reference).size == 3 and
         :atomics.get(reference, @binding_slot) == execution_binding(job),
       do: {:ok, reference},
       else: :error
  rescue
    # The value is not an atomics array.
    ArgumentError -> :error
  end

  defp execution_reference(_job), do: :error

  @doc false
  # The first call wins admission for the calling process. Later calls succeed only
  # for that process, so nested reads and the final update continue one execution.
  def admit_delivery(job) do
    with {:ok, reference} <- execution_reference(job) do
      worker = process_id(self())

      case :atomics.compare_exchange(reference, @admission_slot, 0, worker) do
        :ok -> :ok
        ^worker -> :ok
        _closed_or_other_worker -> :error
      end
    end
  end

  # An entered execution can be acknowledged by its own worker or once that worker is
  # dead. Closure belongs to its first closer until that process dies.
  defp close_admission(reference, caller) do
    case :atomics.compare_exchange(reference, @admission_slot, 0, -caller) do
      :ok -> :closed
      owner when abs(owner) == caller -> phase(owner)
      owner -> if process_alive?(abs(owner)), do: :ambiguous, else: phase(owner)
    end
  end

  defp phase(owner) when owner < 0, do: :closed
  defp phase(owner) when owner > 0, do: :entered

  # Oban executes and acknowledges on the fetching node. Pack its local PID as one
  # nonzero integer so admission and its owner change in a single exchange.
  defp process_id(pid) do
    ["0", id, serial] =
      pid |> :erlang.pid_to_list() |> to_string() |> String.trim("<") |> split_pid()

    String.to_integer(serial) * 0x1_0000_0000 + String.to_integer(id)
  end

  defp split_pid(text), do: text |> String.trim(">") |> String.split(".")

  defp process_alive?(id),
    do: 0 |> :c.pid(rem(id, 0x1_0000_0000), div(id, 0x1_0000_0000)) |> Process.alive?()

  defp remaining(deadline), do: max(0, deadline - System.monotonic_time(:millisecond))

  defp bounded(deadline, operation) do
    if remaining(deadline) > 0 do
      task = Task.async(fn -> attempt(operation) end)

      case Task.yield(task, remaining(deadline)) || Task.shutdown(task, :brutal_kill) do
        {:ok, :retry} ->
          Process.sleep(min(100, remaining(deadline)))
          bounded(deadline, operation)

        {:ok, outcome} ->
          outcome

        _uncertain ->
          :unconfirmed
      end
    else
      :unconfirmed
    end
  end

  defp attempt(operation) do
    operation.()
  rescue
    _error -> :retry
  catch
    :exit, _reason -> :retry
  end

  defp read_execution(conf, job, token, deadline) do
    query =
      from current in Job,
        where: current.id == ^job.id,
        select: %{
          state: current.state,
          meta: current.meta,
          errors: current.errors,
          args: current.args,
          queue: current.queue
        }

    case Repo.one(conf, query, timeout: max(1, remaining(deadline))) do
      %{meta: %{"execution_token" => ^token}} = stored -> {:ok, stored}
      nil -> :unconfirmed
      _different_execution -> :stale
    end
  end

  defp apply_error_ack(conf, job, stored, token, {action, phase}, seconds, deadline) do
    with true <- stored.queue == job.queue and stored.args == job.args,
         {:ok, request_id} <- verify_binding(conf, job, stored.meta),
         {:ok, refs} <- references(stored.args),
         read when is_function(read, 2) <- capability(conf, :read_evidence),
         identity =
           Map.merge(refs, %{
             execution_token: token,
             request_id: request_id,
             branch: branch(action, job.unsaved_error),
             phase: phase
           }),
         evidence = with_evidence(identity, fn -> read.(identity, remaining(deadline)) end),
         {:ok, action, record} <- classify(evidence, action, request_id),
         {:ok, seconds} <- backoff(action, job.attempt, seconds) do
      changes = change(action, seconds, record)
      persist(conf, job, stored, token, action, changes, record, deadline)
    else
      :unknown -> :retry
      _invalid -> :unconfirmed
    end
  end

  # Only Oban's structured reason identifies a producer shutdown.
  defp branch(:cancel, %{reason: %Oban.PerformError{reason: {:cancel, :shutdown}}}),
    do: :shutdown

  defp branch(action, _error), do: action

  # The verified identity authorizes the evidence reads for this one callback.
  defp with_evidence(identity, read) do
    Process.put(@evidence_key, identity)
    read.()
  after
    Process.delete(@evidence_key)
  end

  @doc false
  # Returns the identity this engine verified for the running evidence callback.
  def evidence_identity, do: Process.get(@evidence_key)

  @doc false
  # The policy check for evidence reads. The caller supplies no identity.
  def verified_evidence?(_actor, %{subject: %{tenant: tenant}}),
    do: match?(%{org_id: ^tenant}, evidence_identity())

  def verified_evidence?(_actor, _request), do: false

  @doc false
  def error_category(code) do
    with {:ok, {category, _retryable}} <- Map.fetch(@err_categories, code), do: {:ok, category}
  end

  @doc false
  def delivery_identity(%Job{args: args, conf: %Oban.Config{engine: __MODULE__} = conf} = job) do
    with {:ok, refs} <- delivery_references(args),
         {:ok, request_id} <- verify_binding(conf, job, job.meta) do
      {:ok, Map.put(refs, :request_id, request_id)}
    else
      _invalid -> :error
    end
  end

  def delivery_identity(_job), do: :error

  defp delivery_references(%{"primary_key" => %{"org_id" => _, "outbox_event_id" => _}} = args) do
    with {:ok, %{org_id: org, event_id: event} = refs} <- references(args),
         {:ok, ^org} <- Ash.Type.cast_input(:uuid_v7, org),
         {:ok, ^event} <- Ash.Type.cast_input(:uuid_v7, event) do
      {:ok, refs}
    else
      _invalid -> :error
    end
  end

  defp delivery_references(_args), do: :error

  defp verify_binding(conf, job, %{
         "request_binding" => %{
           "request_id" => request_id,
           "key_id" => key_id,
           "signature" => encoded
         }
       })
       when is_binary(key_id) and is_binary(encoded) do
    with true <- EventDescriptor.valid_request_id?(request_id),
         {:ok, signature} <- Base.url_decode64(encoded, padding: false),
         true <-
           verify(
             capability(conf, :verify),
             binding_input(conf, job, request_id),
             key_id,
             signature
           ) do
      {:ok, request_id}
    else
      _unverified -> :error
    end
  end

  defp verify_binding(_conf, _job, _meta), do: :error

  defp verify(verifier, input, key_id, signature) when is_function(verifier, 3),
    do: verifier.(input, key_id, signature)

  defp verify(keyset, input, key_id, signature),
    do: JobKeyring.verify(keyset, input, key_id, signature)

  defp binding_input(conf, job, request_id) do
    :erlang.term_to_binary(
      {:ticketing_outbox_request_v1, conf.prefix, job.queue, job.id, request_id}
    )
  end

  defp capability(conf, key),
    do: get_in(Application.get_env(:ticketing, __MODULE__, %{}), [conf.name, key])

  defp references(
         %{
           "tenant" => org_id,
           "primary_key" => primary_key,
           "metadata" => metadata,
           "action_arguments" =>
             %{
               "ticketing_payload" =>
                 %{
                   "version" => 1,
                   "args" => %{"org_id" => org_id, "outbox_event_id" => event_id} = args
                 } = payload
             } = arguments
         } = outer
       )
       when map_size(outer) == 4 and map_size(metadata) == 0 and map_size(arguments) == 1 and
              map_size(payload) == 2 and map_size(args) == 2 do
    with true <- matching_primary_key?(primary_key, org_id, event_id),
         {:ok, ^org_id} <- Ecto.UUID.cast(org_id),
         {:ok, ^event_id} <- Ecto.UUID.cast(event_id) do
      {:ok, %{org_id: org_id, event_id: event_id}}
    end
  end

  defp references(_args), do: :invalid

  defp matching_primary_key?(
         %{"org_id" => org_id, "outbox_event_id" => event_id} = key,
         org_id,
         event_id
       ),
       do: map_size(key) == 2

  # The already-qualified isolated engine fixture declares a single ID.
  defp matching_primary_key?(%{"id" => event_id} = key, _org_id, event_id),
    do: map_size(key) == 1

  defp matching_primary_key?(_key, _org_id, _event_id), do: false

  defp classify({:ok, :committed_recovery, %{retryable: false} = error}, _action, request_id),
    do: error_record(error, :discard, request_id)

  defp classify({:ok, :ordinary, %{retryable: true} = error}, action, request_id),
    do: error_record(error, action, request_id)

  defp classify({:ok, :ordinary, %{retryable: false} = error}, action, request_id)
       when action in [:discard, :cancel],
       do: error_record(error, action, request_id)

  defp classify(:unknown, _action, _request_id), do: :unknown
  defp classify(_invalid, _action, _request_id), do: :invalid

  defp error_record(%{code: code, retryable: retryable}, action, request_id)
       when is_boolean(retryable) do
    case Map.fetch(@err_categories, code) do
      {:ok, {category, default_retryable}} when default_retryable or not retryable ->
        now = DateTime.utc_now()

        error = %{
          "code" => code,
          "category" => category,
          "retryable" => retryable,
          "request_id" => request_id,
          "occurred_at" =>
            DateTime.to_iso8601(%{now | microsecond: {elem(now.microsecond, 0), 6}})
        }

        {:ok, action, error}

      _invalid ->
        :invalid
    end
  end

  defp backoff(:retry, attempt, seconds) when attempt in 1..6 do
    base = DeliveryBackoff.base(attempt)

    if is_integer(seconds) and seconds in base..(base + div(base, 10)),
      do: {:ok, seconds},
      else: {:ok, DeliveryBackoff.delay(attempt)}
  end

  defp backoff(:retry, _attempt, _seconds), do: :invalid
  defp backoff(_action, _attempt, seconds), do: {:ok, seconds}

  defp change(:complete, _, _), do: [state: "completed", completed_at: DateTime.utc_now()]
  defp change(:discard, _, _), do: [state: "discarded", discarded_at: DateTime.utc_now()]
  defp change(:cancel, _, _), do: [state: "cancelled", cancelled_at: DateTime.utc_now()]

  defp change(:retry, seconds, _),
    do: [state: "retryable", scheduled_at: DateTime.add(DateTime.utc_now(), seconds)]

  defp change(:snooze, seconds, _),
    do: [state: "scheduled", scheduled_at: DateTime.add(DateTime.utc_now(), seconds)]

  defp persist(conf, job, %{state: "executing"}, token, action, changes, error, deadline) do
    query =
      from current in Job,
        where:
          current.id == ^job.id and current.state == "executing" and
            fragment("?->>'execution_token' = ?", current.meta, ^token)

    case remaining(deadline) do
      0 ->
        :unconfirmed

      timeout ->
        case Repo.update_all(conf, ack_update(query, changes, action, error), [],
               timeout: timeout
             ) do
          {1, _} -> :applied
          {0, _} -> :retry
        end
    end
  end

  defp persist(_conf, job, stored, _token, action, changes, error, _deadline) do
    matches_state =
      stored.state == changes[:state] or
        (stored.state == "available" and action in [:retry, :snooze])

    if matches_state and matches_record?(stored.errors, job.errors, error),
      do: :applied,
      else: :unconfirmed
  end

  defp matches_record?(_stored, _prior, nil), do: true

  defp matches_record?(stored, prior, expected) do
    case Enum.split(stored, length(prior)) do
      {^prior, [last]} ->
        Map.drop(last, ["occurred_at"]) == Map.drop(expected, ["occurred_at"]) and
          Regex.match?(~r/\.\d{6}Z$/, last["occurred_at"] || "")

      _uncertain ->
        false
    end
  end

  defp ack_update(query, changes, :snooze, _error) do
    update(query, [job],
      set: ^changes,
      set: [
        meta:
          fragment(
            "jsonb_set(?, '{snoozed}', to_jsonb(coalesce((?->>'snoozed')::int, 0) + 1))",
            job.meta,
            job.meta
          )
      ],
      inc: [attempt: -1]
    )
  end

  defp ack_update(query, changes, _action, nil), do: update(query, set: ^changes)

  defp ack_update(query, changes, _action, error) do
    update(query, [job],
      set: ^changes,
      set: [errors: fragment("? || ?", job.errors, ^[error])]
    )
  end

  defp emit(action, outcome) do
    :telemetry.execute(
      [:ticketing, :outbox, :queue_acknowledgement],
      %{count: 1},
      %{action: action, outcome: outcome}
    )

    :ok
  end
end

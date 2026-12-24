defmodule Ticketing.Outbox.GeneratedDeliveryWorkerTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Engine, Job}
  alias Oban.Queues.Executor
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{DeliveryBackoff, EnqueueFixture, OutboxEvent, SanitizingObanEngine}
  alias Ticketing.Outbox.Jobs.{DeliverEventScheduler, DeliverEventWorker}
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @moduletag capture_log: true

  defmodule FaultTracer do
    @behaviour Ash.Tracer

    def start_span(_, _), do: :ok
    def stop_span, do: :ok
    def get_span_context, do: nil
    def set_span_context(_), do: :ok
    def set_error(_), do: :ok

    def set_metadata([:authorization, :authorize_related], %{action: :read_for_delivery_recovery}) do
      fault = Process.get({__MODULE__, :fault}) || Application.get_env(:ticketing, __MODULE__)
      if fault, do: fault.()
      :ok
    end

    def set_metadata(_, _), do: :ok
  end

  test "B1 requires an explicit scheduler name even with scheduling disabled" do
    assert %AshOban.Trigger{} = trigger = AshOban.Info.oban_trigger(OutboxEvent, :deliver_event)

    assert trigger.scheduler_module_name == DeliverEventScheduler,
           "scheduler_module_name must be explicit even when scheduler_cron is false"

    assert trigger.worker_module_name == DeliverEventWorker
    assert trigger.worker == DeliverEventWorker
    assert trigger.scheduler_cron == false
    assert trigger.log_errors?
    assert trigger.log_final_error?
    refute Code.ensure_loaded?(DeliverEventScheduler)
    assert trigger.on_error_fails_job?
    refute trigger.trigger_once?
    assert trigger.actor_persister == :none
    assert trigger.shared_context == [:job]
    assert trigger.queue == :integrations
    assert trigger.max_attempts == 7
  end

  test "the generated timer and retry schedule use the approved bounds" do
    assert DeliverEventWorker.timeout(%Job{}) == 49_000
    :rand.seed(:exsss, {76, 50, 60})

    for {base, attempt} <- Enum.with_index([15, 30, 60, 300, 900, 3600], 1) do
      assert DeliveryBackoff.base(attempt) == base
      samples = for _ <- 1..50, do: DeliverEventWorker.backoff(%Job{attempt: attempt})
      assert Enum.all?(samples, &(&1 in base..(base + div(base, 10))))
      assert Enum.any?(samples, &(&1 > base))
    end
  end

  describe "generated worker on the primary" do
    setup do
      config = Application.fetch_env!(:ticketing, Oban)
      start_supervised!({Oban, Keyword.merge(config, peer: false, stager: false)})

      input = EnqueueFixture.input()
      on_exit(fn -> cleanup(input.org) end)
      %{input: input}
    end

    test "rejects malformed references and unverified binding before any tenant transaction", %{
      input: input
    } do
      unboxed(fn ->
        {_, job} = enqueue_and_fetch(input)
        args = job.args
        other_org = Ash.UUIDv7.generate()

        bad_args = [
          Map.delete(args, "tenant"),
          %{args | "tenant" => "invalid"},
          %{args | "tenant" => other_org},
          Map.delete(args, "action_arguments"),
          put_in(args, ["action_arguments", "ticketing_payload", "version"], 2),
          put_in(
            args,
            ["action_arguments", "ticketing_payload", "args", "outbox_event_id"],
            other_org
          ),
          put_in(args, ["primary_key", "outbox_event_id"], other_org),
          Map.put(args, "actor", %{"permissions" => ["fixture"]}),
          %{args | "metadata" => %{"unexpected" => "fixture"}}
        ]

        observe_queries()

        candidates =
          Enum.map(bad_args, &%{job | args: &1}) ++
            [%{job | meta: %{}}, %{job | id: job.id + 1}]

        for candidate <- candidates, attempt <- [1, 7] do
          assert %{state: :cancelled, result: {:cancel, :invalid_delivery_identity}} =
                   execute(%{candidate | attempt: attempt})
        end

        refute_received {:delivery_query, _, _}
        assert_cleared_context()
      end)
    end

    test "reads only the same tenant on primary and refuses to acknowledge unresolved delivery",
         %{
           input: input
         } do
      other = EnqueueFixture.input()
      on_exit(fn -> cleanup(other.org) end)

      unboxed(fn ->
        {event, job} = enqueue_and_fetch(input)
        # The same event ID can exist in two tenants. Only one matches the signed request.
        in_org(other.org, fn ->
          copy_event(event, other)
        end)

        assert %{rows: [[true, false, false, true]]} =
                 Repo.query!("""
                 SELECT relforcerowsecurity, rolbypassrls, rolsuper, NOT pg_is_in_recovery()
                 FROM pg_class CROSS JOIN pg_roles
                 WHERE pg_class.oid = 'public.outbox_events'::regclass AND rolname = current_user
                 """)

        observe_queries()
        {%{state: :failure, stacktrace: []}, log} = with_log(fn -> execute(job) end)
        assert log =~ "ERR_UNAVAILABLE"
        assert_received {:delivery_query, :tenant, [org]}
        assert org == input.org
        assert_received {:delivery_query, :event, params}

        assert MapSet.new(params, &Ecto.UUID.load!/1) ==
                 MapSet.new([input.org, event.outbox_event_id])

        queries = drain_delivery_queries()
        assert Keyword.has_key?(queries, :cursor)

        for {kind, params} <- queries do
          case kind do
            :tenant ->
              assert params == [input.org]

            :cursor ->
              assert Ecto.UUID.dump!(input.org) in params
              assert event.ordering_key_sha256 in params
              refute Ecto.UUID.dump!(other.org) in params

            :event ->
              assert Ecto.UUID.dump!(input.org) in params
              assert Ecto.UUID.dump!(event.outbox_event_id) in params
              refute Ecto.UUID.dump!(other.org) in params
          end
        end

        assert_cleared_context()
      end)
    end

    for final_read <- [:missing, :stale] do
      test "a #{final_read} final-error read or update persists generated cancellation", %{
        input: input
      } do
        assert_generated_cancellation(input, unquote(final_read))
      end
    end

    test "dispatch keeps malformed outer values out of logs and telemetry", %{input: input} do
      unboxed(fn ->
        {_event, first} = enqueue_job(input)

        malformed = [
          %{first.args | "action_arguments" => "synthetic-sensitive-action-arguments"},
          %{first.args | "tenant" => %{"value" => "synthetic-sensitive-tenant"}},
          %{first.args | "primary_key" => "synthetic-sensitive-key"},
          %{"action_arguments" => "synthetic-sensitive-missing-key"}
        ]

        jobs =
          for worker <- [first.worker, "Elixir." <> first.worker], args <- malformed do
            insert_job_fixture(first, worker, args, %{})
          end

        for scalar <- Enum.take_every(Enum.drop(jobs, 3), 4) do
          Repo.query!(
            "UPDATE oban_jobs SET args = to_jsonb($1::text) WHERE id = $2",
            ["synthetic-sensitive-outer-scalar", scalar.id]
          )
        end

        track_malformed_dispatch(jobs)
        assert [%Job{id: valid_id}] = capture_dispatch()
        assert valid_id == first.id

        for _ <- jobs do
          assert_receive {:rejected_dispatch, 1, metadata}
          assert metadata == %{outcome: :invalid_delivery_args}
        end
      end)
    end

    test "malformed dispatch uses only a verified request binding", %{input: input} do
      other = EnqueueFixture.input()
      on_exit(fn -> cleanup(other.org) end)

      unboxed(fn ->
        {event, signed} = enqueue_job(input)
        {_other_event, forged} = enqueue_job(other)
        args = %{signed.args | "action_arguments" => ["synthetic-sensitive-signed-input"]}

        forged_meta =
          put_in(forged.meta, ["request_binding", "request_id"], Ash.UUIDv7.generate())

        unsigned = insert_job_fixture(signed, signed.worker, args, %{})
        copied = insert_job_fixture(signed, signed.worker, args, signed.meta)

        Repo.update_all(from(job in Job, where: job.id == ^signed.id), set: [args: args])

        Repo.update_all(from(job in Job, where: job.id == ^forged.id),
          set: [
            args: %{forged.args | "action_arguments" => args["action_arguments"]},
            meta: forged_meta
          ]
        )

        unbound = [unsigned, forged, copied]
        jobs = [signed | unbound]
        track_malformed_dispatch(jobs)
        observe_queries()
        assert capture_dispatch() == []
        refute_received {:delivery_query, _, _}

        request_id = event.request_id

        assert_received {:rejected_dispatch, 1, %{request_id: ^request_id} = verified}
        assert verified == %{outcome: :invalid_delivery_args, request_id: request_id}

        for _ <- unbound do
          assert_receive {:rejected_dispatch, 1, metadata}
          assert metadata == %{outcome: :invalid_delivery_args}
        end

        refute_received {:rejected_dispatch, _, _}
        ids = Enum.map(jobs, & &1.id)

        assert Repo.all(
                 from job in Job,
                   where: job.id in ^ids,
                   select: {job.state, job.attempt, job.errors}
               ) == List.duplicate({"executing", 1, []}, 4)
      end)
    end

    test "the generated final lookup applies the same identity check before reading", %{
      input: input
    } do
      unboxed(fn ->
        {_event, job} = enqueue_and_fetch(input)
        observe_queries()
        args = put_in(job.args, ["action_arguments", "ticketing_payload", "version"], 99)

        assert {:error, error} =
                 DeliverEventWorker.handle_error(
                   %{job | args: args, attempt: 7, conf: Oban.config()},
                   %RuntimeError{message: "synthetic prior error"},
                   args["primary_key"],
                   []
                 )

        assert Exception.message(error) =~ "ERR_INTERNAL"
        refute_received {:delivery_query, _, _}
        assert_cleared_context()
      end)
    end

    for history <- [:never_claimed, :released_to_pending] do
      test "an injected completion preserves #{history} delivery evidence", %{input: input} do
        unboxed(fn ->
          {event, job} = enqueue_and_fetch(input)
          seed_history(event, job, unquote(history))
          before = event_state(event)

          assert Repo.get!(Job, job.id).state == "executing"

          # Fault injection at the real Oban acknowledgement boundary, before perform.
          executor = Oban.config() |> Executor.new(job, ack: true)
          assert %Executor{} = Executor.ack_event(%{executor | state: :success})
          assert Repo.get!(Job, job.id).state == "completed"
          assert event_state(event) == before
        end)
      end
    end

    for history <- [:live_lease, :expired_lease] do
      test "an injected completion preserves #{history} delivery evidence", %{input: input} do
        unboxed(fn ->
          {event, job} = enqueue_and_fetch(input)
          seed_history(event, job, unquote(history))
          before = {event_state(event), delivery_cursor_state(event)}

          assert_preclaim_snooze(job)
          assert {event_state(event), delivery_cursor_state(event)} == before

          {1, _} =
            Repo.update_all(from(row in Job, where: row.id == ^job.id),
              set: [state: "available", scheduled_at: DateTime.utc_now()]
            )

          refetched = fetch_job(input.org)
          assert refetched.id == job.id
          assert refetched.attempt == job.attempt
          assert Repo.get!(Job, job.id).state == "executing"

          {snoozed, _log} = with_log(fn -> execute(refetched) end)
          assert %{state: :snoozed, result: {:snooze, seconds}} = snoozed
          assert seconds in 1..30

          # Fault injection at the real Oban acknowledgement boundary.
          assert %Executor{} = Executor.ack_event(%{snoozed | ack: true, state: :success})
          assert Repo.get!(Job, job.id).state == "completed"
          assert {event_state(event), delivery_cursor_state(event)} == before
        end)
      end
    end

    test "the later execution cannot change the earlier execution's live lease", %{input: input} do
      unboxed(fn ->
        {event, job} = enqueue_and_fetch(input)
        seed_history(event, job, :live_lease)
        before = {event_state(event), delivery_cursor_state(event)}

        # Stage the last attempt of the same job without altering the governed lease.
        {1, _} =
          Repo.update_all(from(row in Job, where: row.id == ^job.id),
            set: [attempt: 6, state: "available"]
          )

        later = fetch_job(input.org)
        assert later.id == job.id
        assert later.attempt == 7
        assert later.meta["execution_token"] != job.meta["execution_token"]

        assert_preclaim_snooze(later)
        assert {event_state(event), delivery_cursor_state(event)} == before
      end)
    end

    test "the loaded engine caps pre-claim snooze at 30 seconds", %{input: input} do
      unboxed(fn ->
        {event, job} = enqueue_and_fetch(input)
        before = event_state(event)
        conf = Oban.config()

        assert :ok = Engine.snooze_job(conf, job, 31)
        assert %Job{state: "executing", attempt: 1} = Repo.get!(Job, job.id)
        assert :ok = Engine.snooze_job(conf, job, 30)
        assert %Job{state: "scheduled", attempt: 0} = Repo.get!(Job, job.id)
        assert event_state(event) == before
      end)
    end

    for worker_case <- [:generated, :missing_worker] do
      test "the producer meets the whole-worker phase budget for #{worker_case}", %{input: input} do
        assert_worker_phases(input, unquote(worker_case))
      end
    end

    @tag timeout: 65_000
    test "the generated timer aborts an in-flight tenant transaction", %{input: input} do
      # The timeout disconnects the worker checkout. Use independently checked out
      # connections to observe the committed fetch and the rolled-back test write.
      Sandbox.mode(Repo, :auto)
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)

      {event, job} = enqueue_job(input)
      owner = self()
      enable_fault_tracer()

      Application.put_env(:ticketing, FaultTracer, fn ->
        assert Repo.in_transaction?()
        Repo.query!("UPDATE outbox_events SET last_error_code = 'fixture-uncommitted'")
        send(owner, {:in_transaction, self()})
        receive do: (:finish_read -> :ok)
      end)

      on_exit(fn -> Application.delete_env(:ticketing, FaultTracer) end)

      report_ordinary_evidence(fn ->
        in_org(event.org_id, fn ->
          assert %{rows: [[nil]]} =
                   Repo.query!("SELECT last_error_code FROM outbox_events FOR UPDATE", [],
                     timeout: 2_000
                   )
        end)
      end)

      session = watch_worker_phases(job.id)
      timer_server = watch_timeout_signal(session)
      :ok = stop_supervised(Oban)

      try do
        config = Application.fetch_env!(:ticketing, Oban)
        start_supervised!({Oban, Keyword.merge(config, queues: [integrations: 1])})

        assert_receive {:fetch_commit, fetched}, 3_000
        assert_receive {:job_start, pid}, 3_000
        assert_receive {:in_transaction, ^pid}, 3_000

        assert_receive {:trace_ts, ^pid, :return_from, {Executor, :start_timeout, 1},
                        %{timer: timer}, timer_set},
                       3_000

        assert timer

        assert_receive {:trace_ts, ^timer_server, :call,
                        {:timer, :handle_call,
                         [
                           {:apply_once,
                            {requested_at, interval,
                             {:erlang, :exit, [^pid, %Oban.TimeoutError{} = timeout_error]}}},
                           _from,
                           _table
                         ]}, _handled_at},
                       3_000

        assert_receive {:trace_ts, ^timer_server, :call,
                        {:erlang, :start_timer,
                         [
                           deadline,
                           ^timer_server,
                           {:apply_once, {:erlang, :exit, [^pid, ^timeout_error]}},
                           [abs: true]
                         ]}, installed_at},
                       3_000

        assert_receive {:trace_ts, ^timer_server, :call, {:erlang, :exit, [^pid, ^timeout_error]},
                        signal_at},
                       52_000

        assert_receive {:trace_ts, ^pid, :exit, ^timeout_error, stopped}, 5_000
        assert_receive {:ack_entry, ack}, 5_000

        # OTP sets the deadline from the request timestamp. Time spent waiting
        # for the timer server counts toward the interval before installation.
        assert interval == 49_000
        assert deadline - requested_at == interval
        assert System.convert_time_unit(signal_at, :native, :millisecond) >= deadline
        assert fetched <= installed_at and installed_at <= timer_set
        assert installed_at - fetched <= System.convert_time_unit(5, :second, :native)
        assert signal_at - installed_at <= System.convert_time_unit(50, :second, :native)
        assert timer_set <= signal_at and signal_at <= stopped and stopped <= ack
        assert ack - signal_at <= System.convert_time_unit(5, :second, :native)
        assert ack - fetched <= System.convert_time_unit(60, :second, :native)
        assert_receive {:job_finished, :failure}, 3_000
        assert %Job{state: "retryable"} = Repo.get!(Job, job.id)
        assert event_state(event)["last_error_code"] == nil
        assert_cleared_context()
      after
        :trace.session_destroy(session)
        :ok = stop_supervised(Oban)
        Sandbox.mode(Repo, :manual)
      end
    end

    for fault <- [:returned, :raised, :final_error] do
      @tag :delivery_diagnostics
      test "accepted #{fault} failures export only bounded diagnostics", %{input: input} do
        unboxed(fn -> assert_delivery_diagnostics(input, unquote(fault)) end)
      end
    end
  end

  defp assert_delivery_diagnostics(input, fault) do
    sensitive = %{
      secret: "fixture-secret-outbox-delivery",
      pii: "outbox-fixture-private@example.invalid",
      event_body: "fixture-event-body-outbox-delivery",
      business_record: "fixture-business-record-outbox-delivery",
      permissions: "fixture-permission-snapshot-outbox-delivery",
      raw_stack: "fixture_raw_delivery_fault.ex"
    }

    body = sensitive |> Map.drop([:raw_stack]) |> Map.values() |> Enum.join(" ")
    payload = Map.new(input.payload, fn {key, _} -> {key, body} end)
    actor = %{org_id: input.org, permission_snapshot: sensitive.permissions}
    {handler, events} = attach_delivery_diagnostics()
    previous_level = Logger.level()

    try do
      :ok = Logger.configure(level: :info)

      {{event, inserted, job, result}, log} =
        with_log([level: :info], fn ->
          {event, inserted} = enqueue_job(%{input | payload: payload}, actor)
          configure_diagnostic_fault(fault, input.org, inserted.id, sensitive)
          job = fetch_job(input.org)
          {event, inserted, job, execute_diagnostic_job(job)}
        end)

      diagnostics = receive_delivery_diagnostics()
      assert_safe_outputs(log, [{:stored_job, inserted} | diagnostics], sensitive)
      assert Enum.all?(events, fn event -> Enum.any?(diagnostics, &(elem(&1, 0) == event)) end)
      assert log =~ "job:start"
      assert log =~ "job:exception"
      assert_safe_delivery_failure(fault, result, job, log, diagnostics)
      assert event.data == payload
      state = event_state(event)

      if fault == :returned do
        # JIP §15: the unregistered handler commits recovery in this execution.
        assert state["state"] == "recovery_required"
        assert state["attempt_count"] == 1
        assert state["claim_generation"] == 1
      else
        assert state["state"] == "pending"
      end

      assert_cleared_context()
    after
      :ok = Logger.configure(level: previous_level)
      :telemetry.detach(handler)
      Oban.Telemetry.detach_default_logger(oban_name: Oban)
    end
  end

  defp configure_diagnostic_fault(:returned, _org, _job_id, _sensitive), do: :ok

  defp configure_diagnostic_fault(:raised, _org, _job_id, sensitive) do
    enable_fault_tracer()

    Process.put({FaultTracer, :fault}, fn ->
      send(self(), :raised_delivery_fixture)
      message = Enum.join(Map.values(sensitive), " ")
      stack = [{FaultTracer, :fixture, 0, [file: ~c"fixture_raw_delivery_fault.ex", line: 1]}]
      reraise RuntimeError.exception(message), stack
    end)
  end

  defp configure_diagnostic_fault(:final_error, org, job_id, _sensitive) do
    in_org(org, fn ->
      # A different valid request ID reaches the non-stale final-error update.
      Repo.query!("UPDATE outbox_events SET request_id = $1", [Ash.UUIDv7.generate()])
    end)

    Repo.update_all(from(row in Job, where: row.id == ^job_id), set: [attempt: 6])
  end

  defp execute_diagnostic_job(job) do
    Process.put({__MODULE__, :diagnose_delivery}, true)

    try do
      execute(job)
    after
      Process.delete({__MODULE__, :diagnose_delivery})
    end
  end

  defp attach_delivery_diagnostics do
    handler = {__MODULE__, make_ref()}

    events = [
      [:ticketing, :repo, :query],
      [:oban, :engine, :insert_job, :start],
      [:oban, :engine, :insert_job, :stop],
      [:oban, :engine, :fetch_jobs, :start],
      [:oban, :engine, :fetch_jobs, :stop],
      [:oban, :job, :start],
      [:oban, :job, :exception]
    ]

    :ok =
      :telemetry.attach_many(handler, events, &__MODULE__.observe_delivery_diagnostic/4, self())

    :ok =
      Oban.Telemetry.attach_default_logger(
        oban_name: Oban,
        events: [:job],
        level: :info,
        encode: false
      )

    {handler, events}
  end

  def observe_delivery_diagnostic([:ticketing, :repo, :query] = event, _, metadata, owner)
      when owner == self() do
    # Observe framework inserts and every delivery query. Producer fixture writes
    # are outside the trigger diagnostics and include the event body by design.
    if metadata.options[:oban_conf] || Process.get({__MODULE__, :diagnose_delivery}) do
      send(owner, {:delivery_diagnostic, event, metadata})
    end
  end

  def observe_delivery_diagnostic(event, _, metadata, owner) when owner == self(),
    do: send(owner, {:delivery_diagnostic, event, metadata})

  def observe_delivery_diagnostic(_, _, _, _), do: :ok

  defp receive_delivery_diagnostics do
    receive do
      {:delivery_diagnostic, event, metadata} ->
        [{event, metadata} | receive_delivery_diagnostics()]
    after
      0 -> []
    end
  end

  defp assert_safe_outputs(log, diagnostics, sensitive) do
    {key_id, seed} = Application.fetch_env!(:ticketing, :outbox_job_signing)[Oban]
    public_key = Application.fetch_env!(:ticketing, SanitizingObanEngine)[Oban].verify[key_id]

    protected =
      Map.to_list(sensitive) ++
        Enum.map(key_encodings(seed), &{:signing_key, &1}) ++
        Enum.map(key_encodings(public_key), &{:verification_key, &1})

    outputs = [
      {:log, log}
      | Enum.map(diagnostics, fn {event, meta} -> {event, :erlang.term_to_binary(meta)} end)
    ]

    leaks =
      for {channel, output} <- outputs,
          {label, secret} <- protected,
          String.contains?(output, secret),
          uniq: true,
          do: {channel, label}

    assert leaks == []
  end

  defp key_encodings(key) do
    [
      key,
      inspect(key),
      Base.encode64(key),
      Base.url_encode64(key, padding: false),
      Base.encode16(key, case: :lower),
      Base.encode16(key, case: :upper)
    ]
  end

  defp assert_safe_delivery_failure(fault, result, job, log, diagnostics) do
    code = if fault == :returned, do: "ERR_UNAVAILABLE", else: "ERR_INTERNAL"
    state = if fault == :final_error, do: :exhausted, else: :failure
    published_state = if fault == :final_error, do: :discard, else: :failure

    assert log =~ code
    if fault == :raised, do: assert_received(:raised_delivery_fixture)
    if fault == :final_error, do: assert(log =~ "Error handler failed")
    assert %{state: ^state, stacktrace: []} = result

    assert [{_, metadata}] = Enum.filter(diagnostics, &match?({[:oban, :job, :exception], _}, &1))
    assert metadata.state == published_state
    assert metadata.stacktrace == []
    assert is_nil(metadata.result)
    assert metadata.job.args == job.args
    assert metadata.reason == metadata.error

    assert %Ash.Error.Unknown{
             changeset: nil,
             query: nil,
             action_input: nil,
             stacktrace: %Splode.Stacktrace{stacktrace: []},
             errors: [
               %Ash.Error.Unknown.UnknownError{
                 error: ^code,
                 value: nil,
                 stacktrace: %Splode.Stacktrace{stacktrace: []}
               }
             ]
           } = metadata.error
  end

  defp assert_generated_cancellation(input, final_read) do
    unboxed(fn ->
      {event, inserted} = enqueue_job(input)
      report_ordinary_evidence()

      prepare_final_lookup(input.org, final_read)
      before = event_state(event)
      {1, _} = Repo.update_all(from(row in Job, where: row.id == ^inserted.id), set: [attempt: 6])
      job = fetch_job(input.org)
      assert job.attempt == 7

      {finished, _log} =
        with_log(fn -> Oban.config() |> Executor.new(job) |> Executor.call() end)

      assert finished.result == {:cancel, :trigger_no_longer_applies}
      assert %Job{state: "cancelled", errors: [stored]} = Repo.get!(Job, job.id)
      assert stored["request_id"] == event.request_id
      assert event_state(event) == before
      assert_cleared_context()
    end)
  end

  defp prepare_final_lookup(org, :missing),
    do: in_org(org, fn -> Repo.query!("DELETE FROM outbox_events") end)

  defp prepare_final_lookup(_org, :stale) do
    enable_fault_tracer()

    Process.put({FaultTracer, :fault}, fn ->
      Process.delete({FaultTracer, :fault})
      raise "one-shot pre-claim fault"
    end)
  end

  defp assert_worker_phases(input, worker_case) do
    unboxed(fn ->
      Sandbox.mode(Repo, {:shared, self()})
      {_event, job} = enqueue_job(input)
      report_ordinary_evidence()

      if worker_case == :missing_worker do
        Repo.update_all(from(row in Job, where: row.id == ^job.id),
          set: [worker: "Ticketing.Outbox.Jobs.MissingWorker"]
        )
      end

      session = watch_worker_phases(job.id)
      :ok = stop_supervised(Oban)

      try do
        config = Application.fetch_env!(:ticketing, Oban)
        start_supervised!({Oban, Keyword.merge(config, queues: [integrations: 1])})
        assert_receive {:fetch_commit, fetched}, 3_000
        assert_receive {:job_start, pid}, 3_000

        assert_receive {:trace_ts, ^pid, :return_from, {Executor, :start_timeout, 1}, timeout,
                        timer_set},
                       3_000

        assert_receive {:trace_ts, ^pid, :return_from, {Executor, :cancel_timeout, 1}, finished,
                        timer_cancelled},
                       3_000

        assert_receive {:ack_entry, ack}, 3_000
        assert elapsed_ms(fetched, ack) in 0..60_000
        assert finished.state == :failure

        case worker_case do
          :generated ->
            assert timeout.timer != nil
            assert elapsed_ms(fetched, timer_set) in 0..5_000
            assert elapsed_ms(timer_set, timer_cancelled) in 0..50_000
            assert elapsed_ms(timer_cancelled, ack) in 0..5_000

          :missing_worker ->
            assert timeout.timer == nil
        end

        assert_receive {:job_finished, :failure}, 3_000
        assert %Job{state: "retryable"} = Repo.get!(Job, job.id)
      after
        :trace.session_destroy(session)
        :ok = stop_supervised(Oban)
        Sandbox.mode(Repo, :manual)
      end
    end)
  end

  defp report_ordinary_evidence(check \\ fn -> :ok end) do
    original = Application.fetch_env!(:ticketing, SanitizingObanEngine)

    Application.put_env(
      :ticketing,
      SanitizingObanEngine,
      put_in(original, [Oban, :read_evidence], fn _, _ ->
        check.()
        {:ok, :ordinary, %{code: "ERR_UNAVAILABLE", retryable: true}}
      end)
    )

    on_exit(fn -> Application.put_env(:ticketing, SanitizingObanEngine, original) end)
  end

  defp watch_timeout_signal(session) do
    assert :ok = :timer.start()
    server = Process.whereis(:timer_server)
    assert is_pid(server)

    # Trace the request, installed deadline and exit signal on the timer server.
    request_match = [{[{:apply_once, {:_, :_, {:erlang, :exit, [:_, :_]}}}, :_, :_], [], []}]
    schedule_match = [{[:_, :_, {:apply_once, {:erlang, :exit, [:_, :_]}}, [abs: true]], [], []}]
    assert :trace.function(session, {:timer, :handle_call, 3}, request_match, []) == 1
    assert :trace.function(session, {:erlang, :start_timer, 4}, schedule_match, []) == 1
    assert :trace.function(session, {:erlang, :exit, 2}, true, []) == 1
    assert :trace.process(session, server, true, [:call, :monotonic_timestamp]) == 1
    server
  end

  defp watch_worker_phases(job_id) do
    session = :trace.session_create(:outbox_delivery_phases, self(), [])
    match = [{:_, [], [{:return_trace}]}]
    :trace.function(session, {Executor, :start_timeout, 1}, match, [:local])
    :trace.function(session, {Executor, :cancel_timeout, 1}, match, [:local])

    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:oban, :engine, :fetch_jobs, :stop],
          [:oban, :job, :start],
          [:oban, :engine, :error_job, :start],
          [:oban, :job, :exception]
        ],
        &__MODULE__.observe_phase/4,
        {self(), job_id, session}
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    session
  end

  def observe_phase(
        [:oban, :engine, :fetch_jobs, :stop],
        %{monotonic_time: at},
        %{jobs: jobs},
        {owner, job_id, _}
      ) do
    if Enum.any?(jobs, &(&1.id == job_id)), do: send(owner, {:fetch_commit, at})
  end

  def observe_phase([:oban, :job, :start], _, %{id: job_id}, {owner, job_id, session}) do
    :trace.process(session, self(), true, [:call, :procs, :monotonic_timestamp])
    send(owner, {:job_start, self()})
  end

  def observe_phase(
        [:oban, :engine, :error_job, :start],
        %{monotonic_time: at},
        %{job: %{id: job_id}},
        {owner, job_id, _}
      ),
      do: send(owner, {:ack_entry, at})

  def observe_phase(
        [:oban, :job, :exception],
        _,
        %{id: job_id, state: state},
        {owner, job_id, _}
      ),
      do: send(owner, {:job_finished, state})

  def observe_phase(_, _, _, _), do: :ok

  defp elapsed_ms(first, last), do: System.convert_time_unit(last - first, :native, :millisecond)

  defp enable_fault_tracer do
    original = Application.get_env(:ash, :tracer)
    Application.put_env(:ash, :tracer, FaultTracer)

    on_exit(fn ->
      if original,
        do: Application.put_env(:ash, :tracer, original),
        else: Application.delete_env(:ash, :tracer)
    end)
  end

  defp enqueue_and_fetch(input) do
    {event, _job} = enqueue_job(input)
    {event, fetch_job(input.org)}
  end

  defp enqueue_job(input), do: enqueue_job(input, %{org_id: input.org})

  defp enqueue_job(input, actor) do
    assert {:ok, event} =
             Outbox.enqueue(input.descriptor, input.context, input.payload,
               tenant: input.org,
               actor: actor
             )

    assert %Job{} =
             job =
             Repo.one(
               from row in Job,
                 where: fragment("?->>'tenant' = ?", row.args, ^event.org_id)
             )

    {event, job}
  end

  defp fetch_job(org) do
    conf = Oban.config()
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 10)
    assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
    assert %Job{} = job = Enum.find(jobs, &(&1.args["tenant"] == org))
    job
  end

  defp seed_history(_event, _job, :never_claimed), do: :ok

  defp seed_history(event, _job, :released_to_pending) do
    in_org(event.org_id, fn ->
      Repo.query!("""
      UPDATE outbox_events
      SET claim_generation = 1, attempt_count = 1,
          retry_released_at_utc = now(), retry_not_before_utc = now() + interval '15 seconds'
      """)
    end)
  end

  defp seed_history(event, job, history) do
    lease_delta = if history == :live_lease, do: 120, else: -1

    in_org(event.org_id, fn ->
      Repo.query!(
        """
        UPDATE outbox_events
        SET state = 'claimed', claim_generation = 1, attempt_count = 1,
            claim_job_id = $1, claim_job_attempt = $2, claim_job_attempted_at_utc = $3,
            claim_execution_token = $4, claimed_at_utc = now() - interval '10 seconds',
            lease_expires_at_utc = now() + $5 * interval '1 second'
        """,
        [
          job.id,
          job.attempt,
          DateTime.to_naive(job.attempted_at),
          Ecto.UUID.dump!(job.meta["execution_token"]),
          lease_delta
        ]
      )
    end)
  end

  defp execute(job), do: Oban.config() |> Executor.new(job, ack: false) |> Executor.call()

  defp copy_event(event, other) do
    envelope = Map.put(Map.from_struct(event), :request_id, other.context["request_id"])

    assert {:ok, _} =
             Ash.create(OutboxEvent, %{envelope: envelope},
               action: :persist_pending,
               actor: %{org_id: other.org},
               tenant: other.org,
               authorize?: true,
               context: %{private: %{outbox_interaction?: true}}
             )
  end

  defp assert_preclaim_snooze(job) do
    {result, _log} = with_log(fn -> execute(job) end)
    assert %{state: :snoozed, result: {:snooze, seconds}} = result
    assert seconds in 1..30
    assert %Executor{} = Executor.ack_event(%{result | ack: true})
    assert %Job{state: "scheduled", attempt: attempt} = Repo.get!(Job, job.id)
    assert attempt == job.attempt - 1
  end

  defp delivery_cursor_state(event) do
    in_org(event.org_id, fn ->
      Repo.query!("SELECT to_jsonb(outbox_stream_cursors) FROM outbox_stream_cursors").rows
    end)
  end

  defp event_state(event) do
    in_org(event.org_id, fn ->
      case Repo.query!("SELECT to_jsonb(outbox_events) FROM outbox_events").rows do
        [[row]] -> row
        [] -> nil
      end
    end)
  end

  defp assert_cleared_context do
    assert %{rows: [[nil, 0]]} =
             Repo.query!("""
             SELECT NULLIF(current_setting('app.current_org_id', true), ''),
                    (SELECT count(*) FROM outbox_events)
             """)
  end

  defp observe_queries do
    attach([:ticketing, :repo, :query], &__MODULE__.observe_query/4)
  end

  defp drain_delivery_queries do
    receive do
      {:delivery_query, kind, params} -> [{kind, params} | drain_delivery_queries()]
    after
      0 -> []
    end
  end

  defp insert_job_fixture(template, worker, args, meta) do
    Repo.insert!(%Job{queue: template.queue, worker: worker, args: args, meta: meta})
  end

  defp track_malformed_dispatch(jobs) do
    ids = Enum.map(jobs, & &1.id)
    on_exit(fn -> remove_fixture_jobs(ids) end)
    observe_malformed_dispatch(ids)
  end

  defp capture_dispatch do
    {fetched, logs} =
      with_log(fn ->
        conf = Oban.config()
        assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 10)
        assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})

        for job <- jobs do
          conf |> Executor.new(job, ack: false) |> Executor.call()
        end

        jobs
      end)

    refute logs =~ "synthetic-sensitive-"
    refute_received {:unsafe_dispatch, _event}
    fetched
  end

  defp remove_fixture_jobs(ids) do
    unboxed(fn -> Repo.delete_all(from job in Job, where: job.id in ^ids) end)
  end

  defp observe_malformed_dispatch(ids) do
    id = {__MODULE__, make_ref()}

    events = [
      [:ticketing, :repo, :query],
      [:oban, :engine, :fetch_jobs, :stop],
      [:oban, :job, :start],
      [:oban, :job, :stop],
      [:oban, :job, :exception],
      [:ticketing, :outbox, :queue_dispatch]
    ]

    :ok = :telemetry.attach_many(id, events, &__MODULE__.observe_dispatch/4, {self(), ids})
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_dispatch(
        [:ticketing, :outbox, :queue_dispatch],
        %{count: count},
        %{outcome: :invalid_delivery_args} = metadata,
        {owner, _ids}
      )
      when owner == self(),
      do: send(owner, {:rejected_dispatch, count, metadata})

  def observe_dispatch(event, _, metadata, {owner, ids}) when owner == self() do
    encoded = :erlang.term_to_binary(metadata)

    if metadata[:id] in ids or String.contains?(encoded, "synthetic-sensitive-") do
      send(owner, {:unsafe_dispatch, event})
    end
  end

  def observe_dispatch(_, _, _, _), do: :ok

  defp attach(event, handler) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, event, handler, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_query(_, _, %{query: query, params: params}, owner) when owner == self() do
    cond do
      String.contains?(query, "set_config('app.current_org_id'") ->
        send(owner, {:delivery_query, :tenant, params})

      String.contains?(query, ~s("outbox_stream_cursors")) ->
        send(owner, {:delivery_query, :cursor, params})

      String.contains?(query, ~s("outbox_events")) ->
        send(owner, {:delivery_query, :event, params})

      true ->
        :ok
    end
  end

  def observe_query(_, _, _, _), do: :ok

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp in_org(org, fun) do
    assert {:ok, result} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(org)
               fun.()
             end)

    result
  end

  defp cleanup(org) do
    unboxed(fn ->
      in_org(org, fn ->
        Repo.delete_all(from job in Job, where: fragment("?->>'tenant' = ?", job.args, ^org))
        Repo.query!("DELETE FROM outbox_events")
        Repo.query!("DELETE FROM outbox_dedupe_keys")
        Repo.query!("DELETE FROM outbox_stream_cursors")
      end)
    end)
  end
end

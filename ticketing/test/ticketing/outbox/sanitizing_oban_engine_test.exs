defmodule Ticketing.Outbox.SanitizingObanEngineTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Config, Engine, Job}
  alias Oban.Engines.Basic
  alias Ticketing.Outbox.{EngineEvidenceFixture, SanitizingObanEngine}
  alias Ticketing.Outbox.EngineEvidenceFixture.Worker
  alias Ticketing.Repo

  @unique [period: :infinity, states: :incomplete, fields: [:args, :queue, :worker]]

  setup context do
    committed = context[:sustained_discard] == true and System.get_env("GITHUB_ACTIONS") == "true"

    if committed do
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)
      Sandbox.mode(Repo, :auto)
    else
      :ok = Sandbox.checkout(Repo)
    end

    conf = Config.new(Application.fetch_env!(:ticketing, Oban))
    %{conf: conf, committed: committed}
  end

  test "the configured wrapper fences stale acknowledgements after an equal-timestamp refetch" do
    EngineEvidenceFixture.repeat_fetch_timestamp()

    conf = Config.new(Keyword.put(Application.fetch_env!(:ticketing, Oban), :prefix, "pg_temp"))
    assert conf.engine == SanitizingObanEngine
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 1)

    # Seed a caller-controlled token to verify that fetch replaces it before the job is returned.
    Repo.insert!(
      %Job{
        queue: "integrations",
        worker: "FixtureWorker",
        args: %{},
        meta: %{"execution_token" => Ecto.UUID.generate()}
      },
      prefix: "pg_temp"
    )

    assert {:ok, {_, [original]}} = Engine.fetch_jobs(conf, meta, %{})
    assert :ok = Engine.snooze_job(conf, original, 0)
    assert {:ok, [_]} = Engine.stage_jobs(conf, Job, limit: 1)
    assert {:ok, {_, [refetched]}} = Engine.fetch_jobs(conf, meta, %{})

    assert original.id == refetched.id
    assert original.attempt == refetched.attempt
    assert original.attempted_at == refetched.attempted_at
    assert original.attempted_by == refetched.attempted_by
    assert {:ok, _} = Ecto.UUID.cast(original.meta["execution_token"])
    assert {:ok, _} = Ecto.UUID.cast(refetched.meta["execution_token"])
    assert String.at(original.meta["execution_token"], 14) == "7"
    assert String.at(refetched.meta["execution_token"], 14) == "7"
    refute original.meta["execution_token"] == refetched.meta["execution_token"]

    assert :ok = Engine.complete_job(conf, original)
    assert :ok = Engine.snooze_job(conf, original, 0)
    assert :ok = Engine.error_job(conf, original, 15)
    assert :ok = Engine.discard_job(conf, original)
    stale_error = %{original | unsaved_error: %{kind: :error, reason: :fixture, stacktrace: []}}
    assert :ok = Engine.cancel_job(conf, stale_error)
    assert :ok = Engine.complete_job(conf, %{refetched | meta: %{}})

    assert %{refetched | meta: Map.delete(refetched.meta, :ack_deadline)} ==
             Repo.get!(Job, refetched.id, prefix: "pg_temp")

    assert :ok = Engine.complete_job(conf, refetched)
    assert %{state: "completed"} = Repo.get!(Job, refetched.id, prefix: "pg_temp")
  end

  test "binds fresh insertion, sanitizes stored failure, and confirms a repeated acknowledgement",
       %{
         conf: conf
       } do
    {signer, verifier} = EngineEvidenceFixture.signing_material()
    owner = self()

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn refs, remaining ->
        send(owner, {:evidence, refs, remaining})
        {:ok, :ordinary, %{code: "ERR_TIMEOUT", category: "timeout", retryable: true}}
      end
    })

    refs = EngineEvidenceFixture.refs()
    args = EngineEvidenceFixture.args(refs)

    changeset =
      Job.new(args,
        queue: :integrations,
        worker: "FixtureWorker",
        unique: @unique,
        attempted_by: ["synthetic-attempt-owner"],
        tags: ["private-fixture-data"],
        meta: %{"fixture_secret" => "synthetic-secret", "execution_token" => "forged"}
      )

    assert {:error, _} = Engine.insert_job(conf, changeset, [])

    assert {:ok, inserted} =
             SanitizingObanEngine.with_insertion_context(refs, fn ->
               Engine.insert_job(conf, changeset, [])
             end)

    stored = Repo.get!(Job, inserted.id)
    assert stored.args == args
    assert stored.attempted_by == nil
    assert stored.tags == []
    assert %{"request_binding" => %{"request_id" => request_id}} = stored.meta
    assert request_id == refs.request_id
    assert Map.keys(stored.meta) == ["request_binding"]

    # The acknowledgement paths can resolve and use the verifier without the signer.
    capabilities = Application.fetch_env!(:ticketing, SanitizingObanEngine)

    Application.put_env(
      :ticketing,
      SanitizingObanEngine,
      Map.update!(capabilities, conf.name, &Map.delete(&1, :sign))
    )

    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 1)
    assert {:ok, {_, [execution]}} = Engine.fetch_jobs(conf, meta, %{})
    assert :ok = Engine.error_job(conf, execution, 15)
    assert_receive {:evidence, %{execution_token: token}, remaining}
    assert token == execution.meta["execution_token"]
    assert remaining in 1..30_000

    assert %{state: "retryable", errors: [error]} = persisted = Repo.get!(Job, execution.id)

    assert %{
             "code" => "ERR_TIMEOUT",
             "category" => "timeout",
             "retryable" => true,
             "request_id" => ^request_id,
             "occurred_at" => occurred_at
           } = error

    assert map_size(error) == 5
    assert occurred_at =~ ~r/\.\d{6}Z$/

    assert :ok = Task.async(fn -> Engine.error_job(conf, execution, 15) end) |> Task.await()
    assert persisted == Repo.get!(Job, execution.id)
  end

  test "a conflict never rebinds an older row or suppresses a second tenant", %{conf: conf} do
    {signer, verifier} = EngineEvidenceFixture.signing_material()
    install_callbacks(conf, %{sign: signer, verify: verifier})

    refs = EngineEvidenceFixture.refs()
    assert {:ok, first} = insert_refs(conf, refs)
    duplicate = %{refs | request_id: Ecto.UUID.generate()}
    assert {:error, :new_row_unconfirmed} = insert_refs(conf, duplicate)

    other = %{refs | org_id: Ecto.UUID.generate(), request_id: Ecto.UUID.generate()}
    assert {:ok, second} = insert_refs(conf, other)
    refute first.id == second.id
    assert Repo.get!(Job, first.id).meta == first.meta
    assert Repo.get!(Job, second.id).meta == second.meta

    assert %{rows: [[nil]]} =
             Repo.query!("SELECT nullif(current_setting('app.current_org_id', true), '')")

    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 2)
    assert {:ok, {_, claims}} = Engine.fetch_jobs(conf, meta, %{})
    assert Enum.sort(Enum.map(claims, & &1.id)) == Enum.sort([first.id, second.id])
  end

  test "a real held uniqueness lock reports no insert and grants no signing authority", %{
    conf: conf
  } do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()

    sign = fn input ->
      send(owner, :sign_called)
      signer.(input)
    end

    install_callbacks(conf, %{sign: sign, verify: verifier})
    refs = EngineEvidenceFixture.refs()

    changeset =
      Job.new(EngineEvidenceFixture.args(refs),
        queue: :integrations,
        worker: Worker,
        unique: @unique
      )

    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ticketing, :repo, :query], &__MODULE__.observe_lock/4, owner)
    on_exit(fn -> :telemetry.detach(id) end)

    probe =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo)
        result = Basic.insert_job(conf, changeset, [])
        :ok = Sandbox.checkin(Repo)
        result
      end)

    assert {:ok, %Job{id: probe_id}} = Task.await(probe)
    assert_receive {:lock_key, lock_key}
    assert Repo.get(Job, probe_id) == nil

    holder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo)
        %{rows: [[true]]} = Repo.query!("SELECT pg_try_advisory_xact_lock($1)", [lock_key])
        send(owner, :lock_held)
        receive do: (:release -> :ok)
      end)

    assert_receive :lock_held, 1_000

    try do
      assert {:error, :new_row_unconfirmed} = insert_refs(conf, refs)
      refute_receive :sign_called, 20
      assert Repo.get_by(Job, args: EngineEvidenceFixture.args(refs)) == nil
    after
      send(holder.pid, :release)
      Task.await(holder)
    end
  end

  test "rejects missing, forged and copied bindings before evidence lookup", %{conf: conf} do
    {signer, verifier} = EngineEvidenceFixture.signing_material()
    owner = self()

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn refs, _ -> send(owner, {:unexpected_lookup, refs}) end
    })

    assert {:ok, bound} = insert_bound(conf)
    binding = bound.meta["request_binding"]
    copied = Repo.insert!(%Job{queue: "integrations", worker: "FixtureWorker", args: bound.args})
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 2)
    assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
    execution = Enum.find(jobs, &(&1.id == copied.id))

    for bad_binding <- [nil, %{binding | "signature" => "Zm9yZ2Vk"}, binding] do
      stored = Repo.get!(Job, execution.id)
      updated_meta = Map.put(stored.meta, "request_binding", bad_binding)
      Repo.update!(Ecto.Changeset.change(stored, meta: updated_meta))

      assert :ok = Engine.discard_job(conf, execution)
      assert %{state: "executing", errors: []} = Repo.get!(Job, execution.id)
      refute_receive {:unexpected_lookup, _}, 10
    end
  end

  test "an invalid or copied execution reference reaches no query, reader or write", %{conf: conf} do
    [job, donor] = fetch_bound_pair(conf)
    donor_reference = donor.meta.ack_deadline
    observe_queries()

    invalid = [
      Map.delete(job.meta, :ack_deadline),
      %{job.meta | ack_deadline: :not_a_reference},
      %{job.meta | ack_deadline: make_ref()},
      %{job.meta | ack_deadline: :atomics.new(1, [])},
      %{job.meta | ack_deadline: :atomics.new(3, [])},
      %{job.meta | ack_deadline: donor_reference},
      %{job.meta | "execution_token" => donor.meta["execution_token"]}
    ]

    for meta <- invalid, bad = failed(%{job | meta: meta}) do
      assert SanitizingObanEngine.admit_delivery(bad) == :error

      for acknowledge <- [
            &Engine.complete_job/2,
            &Engine.discard_job/2,
            &Engine.cancel_job/2,
            &Engine.error_job(&1, &2, 15),
            &Engine.snooze_job(&1, &2, 1)
          ] do
        assert :ok = acknowledge.(conf, bad)
        assert_received {:ack, :unconfirmed}
      end
    end

    refute_received :query
    refute_received {:read, _}

    # The donor keeps an unstarted deadline and open admission.
    assert for(slot <- 1..2, do: :atomics.get(donor_reference, slot)) == [0, 0]
    assert %{state: "executing", errors: []} = Repo.get!(Job, job.id)
    assert %{state: "executing", errors: []} = Repo.get!(Job, donor.id)
    flush_queries()

    assert :ok = Engine.discard_job(conf, failed(job))
    assert_received :query
    assert_received {:read, %{phase: :closed, branch: :discard}}
    assert_received {:ack, :applied}
  end

  test "a spent acknowledgement budget reaches no query, reader or write", %{conf: conf} do
    [job, _other] = fetch_bound_pair(conf)
    :ok = :atomics.put(job.meta.ack_deadline, 1, System.monotonic_time(:millisecond))
    observe_queries()
    assert :ok = Engine.discard_job(conf, failed(job))
    assert :ok = Engine.complete_job(conf, job)
    assert_received {:ack, :unconfirmed}
    assert_received {:ack, :unconfirmed}
    refute_received :query
    refute_received {:read, _}
    assert %{state: "executing", errors: []} = Repo.get!(Job, job.id)
  end

  test "admission and closure have exactly one winner and closure is permanent", %{conf: conf} do
    [job, _other] = fetch_bound_pair(conf)
    parent = self()

    for _round <- 1..200 do
      raced = fresh_reference(job)

      contenders =
        for _contender <- 1..4 do
          spawn_link(fn ->
            receive do: (:go -> :ok)
            send(parent, {:admission, self(), SanitizingObanEngine.admit_delivery(raced)})
            receive do: (:stop -> :ok)
          end)
        end

      Enum.each(contenders, &send(&1, :go))
      results = for pid <- contenders, do: receive(do: ({:admission, ^pid, result} -> result))
      assert Enum.sort(results) == [:error, :error, :error, :ok]
      Enum.each(contenders, &send(&1, :stop))
    end

    # The first acknowledgement closes admission for every later worker and itself.
    for _repeat <- 1..2 do
      assert :ok = Engine.cancel_job(conf, failed(job))
      assert_received {:read, %{phase: :closed, branch: :cancel}}
      assert_received {:ack, :applied}
      assert SanitizingObanEngine.admit_delivery(job) == :error
      assert Task.await(Task.async(fn -> SanitizingObanEngine.admit_delivery(job) end)) == :error
    end

    assert %{state: "cancelled", errors: [_error]} = Repo.get!(Job, job.id)
  end

  test "a racing acknowledgement reports closure only when no worker was admitted", %{conf: conf} do
    [job, _other] = fetch_bound_pair(conf)
    parent = self()

    outcomes =
      for _round <- 1..40 do
        raced = fresh_reference(job)

        worker =
          spawn_link(fn ->
            receive do: (:go -> :ok)
            send(parent, {:admission, SanitizingObanEngine.admit_delivery(raced)})
            receive do: (:stop -> :ok)
          end)

        send(worker, :go)
        assert :ok = Engine.discard_job(conf, failed(raced))
        assert_receive {:admission, admission}
        assert_received {:ack, acknowledged}
        read = receive(do: ({:read, %{phase: phase}} -> phase), after: (0 -> nil))
        send(worker, :stop)

        Repo.update!(
          Ecto.Changeset.change(Repo.get!(Job, job.id), state: "executing", errors: [])
        )

        # A live admitted worker blocks the acknowledgement. A closed fetch admits none.
        assert {admission, acknowledged, read} in [
                 {:ok, :unconfirmed, nil},
                 {:error, :applied, :closed}
               ]

        admission
      end

    assert length(outcomes) == 40
  end

  test "only the admitted worker continues, and its death leaves an entered phase", %{conf: conf} do
    [job, _other] = fetch_bound_pair(conf)
    parent = self()

    worker =
      spawn(fn ->
        first = SanitizingObanEngine.admit_delivery(job)
        send(parent, {:admission, first, SanitizingObanEngine.admit_delivery(job)})
        receive do: (:stop -> :ok)
      end)

    assert_receive {:admission, :ok, :ok}
    assert SanitizingObanEngine.admit_delivery(job) == :error
    assert :ok = Engine.discard_job(conf, failed(job))
    assert_received {:ack, :unconfirmed}
    refute_received {:read, _}

    monitor = Process.monitor(worker)
    send(worker, :stop)
    assert_receive {:DOWN, ^monitor, _, _, _}
    assert :ok = Engine.discard_job(conf, failed(job))
    assert_received {:read, %{phase: :entered}}
    assert_received {:ack, :applied}
  end

  test "the evidence identity separates a producer shutdown from other cancellations", %{
    conf: conf
  } do
    [job, _other] = fetch_bound_pair(conf)
    shutdown = Oban.PerformError.exception({job.worker, {:cancel, :shutdown}})
    requested = Oban.PerformError.exception({job.worker, {:cancel, :requested}})

    for {reason, branch} <- [{shutdown, :shutdown}, {requested, :cancel}, {:shutdown, :cancel}] do
      Engine.cancel_job(conf, failed(job, reason))
      assert_received {:read, %{branch: ^branch}}
    end
  end

  test "a lost executor reply re-enters through the producer under the same deadline", %{
    conf: conf
  } do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn refs, remaining ->
        send(owner, {:read, refs, remaining})
        {:ok, :committed_recovery, %{code: "ERR_VALIDATION", retryable: false}}
      end
    })

    install_worker(fn job ->
      send(owner, {:performing, self(), job})
      {:error, "synthetic-private-error"}
    end)

    first_ack = :atomics.new(1, [])

    attach_ack(fn outcome ->
      send(owner, {:ack, self(), outcome})

      if :atomics.compare_exchange(first_ack, 1, 0, 1) == :ok do
        receive do: (:continue -> :ok)
      end
    end)

    start_queue()
    assert {:ok, inserted} = insert_bound(conf)
    assert_receive {:performing, worker, execution}, 2_000
    assert_receive {:read, %{execution_token: token}, first_remaining}, 2_000
    assert_receive {:ack, ^worker, :applied}, 2_000
    deadline = :atomics.get(execution.meta.ack_deadline, 1)
    assert %{state: "discarded", errors: [error]} = discarded = Repo.get!(Job, inserted.id)
    assert error["code"] == "ERR_VALIDATION"
    refute inspect(error) =~ "synthetic-private-error"

    Process.sleep(30)
    Process.exit(worker, :kill)
    assert_receive {:read, %{execution_token: ^token}, detached_remaining}, 2_000
    assert_receive {:ack, detached, :applied}, 2_000
    refute detached == worker
    assert detached_remaining < first_remaining
    assert :atomics.get(execution.meta.ack_deadline, 1) == deadline
    assert discarded == Repo.get!(Job, inserted.id)
    refute_receive {:performing, _, _}, 50
    :ok = stop_supervised(conf.name)
  end

  test "producer shutdown with verified ordinary evidence writes exactly one cancellation", %{
    conf: conf
  } do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn _, _ -> {:ok, :ordinary, %{code: "ERR_UNAVAILABLE", retryable: true}} end
    })

    install_worker(fn job ->
      send(owner, {:performing, self(), job})
      receive do: (:finish -> :ok)
    end)

    attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
    start_queue()
    assert {:ok, inserted} = insert_bound(conf, max_attempts: 1)
    assert_receive {:performing, worker, execution}, 2_000

    Process.exit(worker, :shutdown)
    assert_receive {:ack, detached, :applied}, 2_000
    refute detached == worker
    assert %{state: "cancelled", errors: [error]} = cancelled = Repo.get!(Job, inserted.id)
    assert error["code"] == "ERR_UNAVAILABLE"

    error_job = %{execution | unsaved_error: %{kind: :error, reason: :shutdown, stacktrace: []}}
    assert :ok = Engine.cancel_job(conf, error_job)
    assert cancelled == Repo.get!(Job, inserted.id)
    :ok = stop_supervised(conf.name)
  end

  for max_attempts <- [1, 7] do
    test "producer shutdown before perform cancels when the attempt limit is #{max_attempts}", %{
      conf: conf
    } do
      owner = self()
      {signer, verifier} = EngineEvidenceFixture.signing_material()

      install_callbacks(conf, %{
        sign: signer,
        verify: verifier,
        read_evidence: fn refs, _ ->
          send(owner, {:pre_action_identity, refs})
          {:ok, :ordinary, %{code: "ERR_UNAVAILABLE", retryable: true}}
        end
      })

      perform = fn _ -> send(owner, :unexpected_perform) end

      timeout = fn job ->
        send(owner, {:before_perform, self(), job})
        receive do: (:finish_timeout_setup -> :infinity)
      end

      install_worker(perform, timeout)
      attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
      start_queue()
      assert {:ok, inserted} = insert_bound(conf, max_attempts: unquote(max_attempts))
      assert_receive {:before_perform, worker, execution}, 2_000

      Process.exit(worker, :shutdown)

      assert_receive {:pre_action_identity, %{execution_token: token, request_id: request_id}},
                     2_000

      assert token == execution.meta["execution_token"]
      assert_receive {:ack, detached, :applied}, 2_000
      refute detached == worker
      refute_receive :unexpected_perform, 50

      assert %{state: "cancelled", errors: [%{"request_id" => ^request_id}]} =
               Repo.get!(Job, inserted.id)

      :ok = stop_supervised(conf.name)
    end
  end

  @tag timeout: 40_000
  test "indeterminate evidence exhausts one shared budget across executor and producer", %{
    conf: conf
  } do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()
    observed = :atomics.new(1, [])

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn _, _ ->
        if :atomics.compare_exchange(observed, 1, 0, 1) == :ok do
          # Stop after the executor's evidence lookup releases its checkout.
          # Killing it mid-query can race Sandbox checkout cleanup.
          send(owner, {:reading, System.monotonic_time(:millisecond)})
          receive do: (:finish_evidence -> :ok)
        end

        :unknown
      end
    })

    install_worker(fn job ->
      send(owner, {:performing, self(), job})
      {:error, :unknown}
    end)

    attach_ack(fn outcome ->
      send(owner, {:ack, self(), outcome, System.monotonic_time(:millisecond)})
    end)

    start_queue()
    assert {:ok, inserted} = insert_bound(conf)
    assert_receive {:performing, worker, execution}, 2_000
    assert_receive {:reading, reading_at}, 2_000
    deadline = :atomics.get(execution.meta.ack_deadline, 1)
    assert (deadline - reading_at) in 29_000..30_000

    Process.exit(worker, :kill)
    assert_receive {:ack, detached, :unconfirmed, acknowledged_at}, 31_500
    refute detached == worker
    assert abs(acknowledged_at - deadline) < 1_000
    assert %{state: "executing", errors: [], attempt: 1} = Repo.get!(Job, inserted.id)
    refute_receive {:performing, _, _}, 50
    :ok = stop_supervised(conf.name)
  end

  test "public administrative operations cannot change an executing wrapper job", %{conf: conf} do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()
    install_callbacks(conf, %{sign: signer, verify: verifier})

    install_worker(fn job ->
      send(owner, {:performing, self(), job})
      receive do: (:finish -> :ok)
    end)

    attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
    start_queue()
    assert {:ok, inserted} = insert_bound(conf)
    assert_receive {:performing, worker, _execution}, 2_000
    before = Repo.get!(Job, inserted.id)

    assert :ok = Oban.cancel_job(conf.name, inserted.id)
    assert {:ok, 0} = Oban.cancel_all_jobs(conf.name, Job)
    assert :ok = Oban.delete_job(conf.name, inserted.id)
    assert {:ok, 0} = Oban.delete_all_jobs(conf.name, Job)
    assert :ok = Oban.retry_job(conf.name, inserted.id)
    assert {:ok, 0} = Oban.retry_all_jobs(conf.name, Job)
    assert {:error, :protected_job} = Oban.update_job(conf.name, inserted.id, %{meta: %{}})
    assert before == Repo.get!(Job, inserted.id)
    assert Process.alive?(worker)
    assert {:error, :unbound_job} = insert_bound(conf, replace: [:args, :meta])

    send(worker, :finish)
    assert_receive {:ack, ^worker, :applied}, 2_000
    assert %{state: "completed"} = Repo.get!(Job, inserted.id)
    :ok = stop_supervised(conf.name)
  end

  for {route, timeout, executor_ack?} <- [
        {:executor, :infinity, true},
        {:producer_timeout, 100, false}
      ] do
    test "#{route} retries a pre-commit persistence fault with one stored discard", %{conf: conf} do
      route = unquote(route)
      conf = %{conf | prefix: "pg_temp"}
      EngineEvidenceFixture.repeat_fetch_timestamp()
      EngineEvidenceFixture.fail_first_discard()
      {signer, verifier} = EngineEvidenceFixture.signing_material()
      owner = self()

      install_callbacks(conf, %{
        sign: signer,
        verify: verifier,
        read_evidence: fn _, _ ->
          send(owner, :evidence_checked)
          {:ok, :committed_recovery, %{code: "ERR_VALIDATION", retryable: false}}
        end
      })

      perform = fn job ->
        send(owner, {:performing, self(), job})
        fixture_result(route)
      end

      install_worker(perform, unquote(timeout))
      attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
      start_queue(prefix: "pg_temp")
      assert {:ok, inserted} = insert_bound(conf)
      assert_receive {:performing, worker, _}, 2_000
      assert_receive :evidence_checked, 2_000
      assert_receive :evidence_checked, 2_000
      assert_receive {:ack, acknowledger, :applied}, 2_000
      assert worker == acknowledger == unquote(executor_ack?)

      assert %{state: "discarded", errors: [%{"code" => "ERR_VALIDATION"}]} =
               Repo.get!(Job, inserted.id, prefix: "pg_temp")

      assert %{rows: [[2]]} =
               Repo.query!("SELECT last_value FROM pg_temp.tick72_discard_attempts")

      refute_receive {:performing, _, _}, 50
      :ok = stop_supervised(conf.name)
    end

    @tag timeout: 40_000, sustained_discard: true
    test "#{route} leaves a sustained discard write failure unconfirmed at the deadline", %{
      conf: conf,
      committed: committed
    } do
      route = unquote(route)
      refs = EngineEvidenceFixture.refs()

      {conf, sequence} =
        if committed do
          {conf, EngineEvidenceFixture.committed_discard_fault(refs)}
        else
          EngineEvidenceFixture.repeat_fetch_timestamp()
          EngineEvidenceFixture.fail_discard(:sustained)
          {%{conf | prefix: "pg_temp"}, "pg_temp.tick72_discard_attempts"}
        end

      {signer, verifier} = EngineEvidenceFixture.signing_material()
      owner = self()
      first_read = :atomics.new(1, [])

      install_callbacks(conf, %{
        sign: signer,
        verify: verifier,
        read_evidence: fn _, remaining ->
          if :atomics.compare_exchange(first_read, 1, 0, 1) == :ok do
            send(owner, {:first_evidence, remaining})
          end

          {:ok, :committed_recovery, %{code: "ERR_VALIDATION", retryable: false}}
        end
      })

      install_worker(
        fn job ->
          send(owner, {:performing, self(), job})
          fixture_result(route)
        end,
        unquote(timeout)
      )

      attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)

      if committed do
        EngineEvidenceFixture.ensure_idle_queue!()
        start_oban([])
      else
        start_queue(prefix: "pg_temp")
      end

      assert {:ok, inserted} = insert_refs(conf, refs)
      assert_receive {:performing, worker, execution}, 2_000
      assert execution.id == inserted.id
      assert execution.args == EngineEvidenceFixture.args(refs)
      assert execution.meta["request_binding"]["request_id"] == refs.request_id
      assert_receive {:first_evidence, remaining}, 2_000
      assert remaining in 29_000..30_000
      deadline = :atomics.get(execution.meta.ack_deadline, 1)

      assert_receive {:ack, acknowledger, :unconfirmed}, 31_500
      assert worker == acknowledger == unquote(executor_ack?)
      assert abs(System.monotonic_time(:millisecond) - deadline) < 1_000

      # The trigger increments only after validating the structured, ID-bound candidate.
      assert %{rows: [[attempts]]} =
               Repo.query!("SELECT last_value FROM #{sequence}")

      assert attempts > 1

      assert %{state: "executing", attempt: 1, errors: [], discarded_at: nil} =
               Repo.get!(Job, inserted.id, prefix: conf.prefix)

      refute_receive {:performing, _, _}, 50
      refute_receive {:ack, _, _}, 50
      :ok = stop_supervised(conf.name)
    end
  end

  for source <- [:missing_worker, :timeout_setup], limit <- [1, 7] do
    @tag capture_log: true
    test "#{source} stores an ID-bound ERR-1 record before perform with attempt limit #{limit}",
         %{
           conf: conf
         } do
      limit = unquote(limit)
      owner = self()
      {signer, verifier} = EngineEvidenceFixture.signing_material()

      install_callbacks(conf, %{
        sign: signer,
        verify: verifier,
        read_evidence: fn identity, remaining ->
          send(owner, {:pre_action_read, identity, remaining})
          {:ok, :ordinary, %{code: "ERR_INTERNAL", retryable: true}}
        end
      })

      worker = pre_action_worker(unquote(source), owner)
      attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
      refs = EngineEvidenceFixture.refs()
      assert {:ok, inserted} = insert_refs(conf, refs, worker: worker, max_attempts: limit)
      start_queue()
      assert_receive {:pre_action_read, identity, remaining}, 2_000
      assert remaining in 1..30_000
      assert identity.request_id == refs.request_id
      assert identity.event_id == refs.event_id
      assert identity.org_id == refs.org_id
      assert_receive {:ack, _, :applied}, 2_000
      assert %{attempt: 1, errors: [error]} = job = Repo.get!(Job, inserted.id)
      assert job.meta["execution_token"] == identity.execution_token
      refute_receive :unexpected_perform, 50
      assert_pre_action_record(job, error, limit, refs.request_id)
      :ok = stop_supervised(conf.name)
    end
  end

  for binding_case <- [:valid, :missing, :forged, :copied] do
    @tag capture_log: true
    test "malformed args with a #{binding_case} binding never reach governed lookup", %{
      conf: conf
    } do
      owner = self()
      {signer, verifier} = EngineEvidenceFixture.signing_material()

      install_callbacks(conf, %{
        sign: signer,
        verify: fn input, key_id, signature ->
          verified = verifier.(input, key_id, signature)
          send(owner, {:binding_verified, verified})
          verified
        end,
        read_evidence: fn _, _ -> send(owner, :unexpected_governed_read) end
      })

      worker = pre_action_worker(:timeout_setup, owner)
      attach_ack(fn outcome -> send(owner, {:ack, self(), outcome}) end)
      assert {:ok, inserted} = insert_bound(conf, worker: worker, max_attempts: 1)
      assert_receive {:binding_verified, true}
      original = Repo.get!(Job, inserted.id)
      meta = corrupt_binding(original.meta, unquote(binding_case), conf)
      malformed = Map.delete(original.args, "tenant")
      Repo.update!(Ecto.Changeset.change(original, %{args: malformed, meta: meta}))

      start_queue()
      assert_receive {:ack, _, :unconfirmed}, 2_000
      assert_binding_check(unquote(binding_case))
      refute_receive :unexpected_governed_read, 50
      refute_receive :unexpected_perform, 50
      assert %{state: "executing", attempt: 1, errors: []} = Repo.get!(Job, inserted.id)
      :ok = stop_supervised(conf.name)
    end
  end

  defp fetch_bound_pair(conf) do
    owner = self()
    {signer, verifier} = EngineEvidenceFixture.signing_material()

    install_callbacks(conf, %{
      sign: signer,
      verify: verifier,
      read_evidence: fn identity, _remaining ->
        send(owner, {:read, identity})
        {:ok, :ordinary, %{code: "ERR_UNAVAILABLE", retryable: true}}
      end
    })

    attach_ack(&send(owner, {:ack, &1}))
    ids = for _job <- 1..2, {:ok, job} = insert_bound(conf), do: job.id
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 2)
    assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
    for id <- ids, do: Enum.find(jobs, &(&1.id == id))
  end

  defp failed(job, reason \\ :fixture),
    do: %{job | unsaved_error: %{kind: :error, reason: reason, stacktrace: []}}

  # Copies only the binding of the fetched execution into an unused reference.
  defp fresh_reference(job) do
    reference = :atomics.new(3, signed: true)
    :atomics.put(reference, 3, :atomics.get(job.meta.ack_deadline, 3))
    put_in(job.meta.ack_deadline, reference)
  end

  defp observe_queries do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ticketing, :repo, :query], &__MODULE__.observe_query/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_query(_event, _measurements, _metadata, owner), do: send(owner, :query)

  defp flush_queries, do: receive(do: (:query -> flush_queries()), after: (0 -> :ok))

  defp pre_action_worker(:missing_worker, _owner), do: "Ticketing.Outbox.MissingFixtureWorker"

  defp pre_action_worker(:timeout_setup, owner) do
    install_worker(fn _job -> send(owner, :unexpected_perform) end, fn _job ->
      raise "synthetic timeout setup failure"
    end)

    Worker
  end

  defp assert_pre_action_record(job, error, limit, request_id) do
    assert job.state == if(limit == 1, do: "discarded", else: "retryable")

    {occurred_at, record} = Map.pop!(error, "occurred_at")

    assert record == %{
             "code" => "ERR_INTERNAL",
             "category" => "internal",
             "retryable" => true,
             "request_id" => request_id
           }

    assert occurred_at =~ ~r/\.\d{6}Z$/
  end

  defp corrupt_binding(meta, :valid, _conf), do: meta
  defp corrupt_binding(meta, :missing, _conf), do: Map.delete(meta, "request_binding")

  defp corrupt_binding(meta, :forged, _conf),
    do: put_in(meta, ["request_binding", "signature"], "Zm9yZ2Vk")

  defp corrupt_binding(meta, :copied, conf) do
    assert {:ok, donor} = insert_bound(conf, schedule_in: 600)
    Map.put(meta, "request_binding", donor.meta["request_binding"])
  end

  defp assert_binding_check(:missing), do: refute_receive({:binding_verified, _}, 20)
  defp assert_binding_check(:valid), do: assert_receive({:binding_verified, true})
  defp assert_binding_check(_invalid), do: assert_receive({:binding_verified, false})

  defp fixture_result(:executor), do: {:error, :fixture}
  defp fixture_result(:producer_timeout), do: receive(do: (:finish -> :ok))

  defp insert_bound(conf, opts \\ []) do
    refs = EngineEvidenceFixture.refs()
    insert_refs(conf, refs, opts)
  end

  defp insert_refs(conf, refs, opts \\ []) do
    opts = Keyword.merge([queue: :integrations, worker: Worker, unique: @unique], opts)
    changeset = Job.new(EngineEvidenceFixture.args(refs), opts)

    SanitizingObanEngine.with_insertion_context(refs, fn ->
      if Oban.whereis(conf.name) do
        Oban.insert(conf.name, changeset)
      else
        Engine.insert_job(conf, changeset, [])
      end
    end)
  end

  defp start_queue(opts \\ []) do
    Sandbox.mode(Repo, {:shared, self()})
    start_oban(opts)
  end

  defp start_oban(opts) do
    opts = Keyword.put(opts, :queues, integrations: 5)
    config = Keyword.merge(Application.fetch_env!(:ticketing, Oban), opts)
    start_supervised!({Oban, config})
  end

  defp attach_ack(notify) do
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        [:ticketing, :outbox, :queue_acknowledgement],
        &__MODULE__.observe_ack/4,
        notify
      )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_ack(_event, _measurements, %{outcome: outcome}, notify), do: notify.(outcome)

  def observe_lock(
        _event,
        _measurements,
        %{query: "SELECT pg_try_advisory_xact_lock($1)", params: [key]},
        owner
      ),
      do: send(owner, {:lock_key, key})

  def observe_lock(_event, _measurements, _metadata, _owner), do: :ok

  defp install_worker(perform, timeout \\ :infinity) do
    Application.put_env(:ticketing, Worker, %{perform: perform, timeout: timeout})
    on_exit(fn -> Application.delete_env(:ticketing, Worker) end)
  end

  defp install_callbacks(conf, options) do
    previous = Application.get_env(:ticketing, SanitizingObanEngine)
    previous_signing = Application.fetch_env!(:ticketing, :outbox_job_signing)
    {signer, options} = Map.pop(options, :sign)
    Application.put_env(:ticketing, :outbox_job_signing, %{conf.name => signer})
    Application.put_env(:ticketing, SanitizingObanEngine, %{conf.name => options})

    on_exit(fn ->
      Application.put_env(:ticketing, :outbox_job_signing, previous_signing)

      if previous do
        Application.put_env(:ticketing, SanitizingObanEngine, previous)
      else
        Application.delete_env(:ticketing, SanitizingObanEngine)
      end
    end)
  end
end

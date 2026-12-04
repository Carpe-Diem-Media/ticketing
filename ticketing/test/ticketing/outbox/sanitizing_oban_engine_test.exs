defmodule Ticketing.Outbox.SanitizingObanEngineTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Config, Engine, Job}
  alias Ticketing.Outbox.{EngineEvidenceFixture, SanitizingObanEngine}
  alias Ticketing.Outbox.EngineEvidenceFixture.Worker
  alias Ticketing.Repo

  @unique [period: :infinity, states: :incomplete, fields: [:args, :queue, :worker]]

  setup do
    :ok = Sandbox.checkout(Repo)
    conf = Config.new(Application.fetch_env!(:ticketing, Oban))
    %{conf: conf}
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
    assert stored.tags == []
    assert %{"request_binding" => %{"request_id" => request_id}} = stored.meta
    assert request_id == refs.request_id
    assert Map.keys(stored.meta) == ["request_binding"]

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
  end

  defp insert_bound(conf, opts \\ []) do
    refs = EngineEvidenceFixture.refs()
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

  defp start_queue do
    Sandbox.mode(Repo, {:shared, self()})
    config = Keyword.put(Application.fetch_env!(:ticketing, Oban), :queues, integrations: 5)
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

  defp install_worker(perform) do
    Application.put_env(:ticketing, Worker, %{perform: perform, timeout: :infinity})
    on_exit(fn -> Application.delete_env(:ticketing, Worker) end)
  end

  defp install_callbacks(conf, options) do
    previous = Application.get_env(:ticketing, SanitizingObanEngine)
    Application.put_env(:ticketing, SanitizingObanEngine, %{conf.name => options})

    on_exit(fn ->
      if previous do
        Application.put_env(:ticketing, SanitizingObanEngine, previous)
      else
        Application.delete_env(:ticketing, SanitizingObanEngine)
      end
    end)
  end
end

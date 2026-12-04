defmodule Ticketing.Outbox.ObanTopologyTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Job, Registry}
  alias Ticketing.Outbox.EngineEvidenceFixture.Worker
  alias Ticketing.Repo

  setup do
    :ok = Sandbox.checkout(Repo)
    Sandbox.mode(Repo, {:shared, self()})
    %{config: Application.fetch_env!(:ticketing, Oban)}
  end

  test "the configured topology preserves aged jobs while a leader with the stock services changes them",
       %{config: config} do
    aged_time = DateTime.add(DateTime.utc_now(), -120)
    aged_job = %Job{queue: "aged", worker: to_string(Worker), args: %{}, scheduled_at: aged_time}
    rescued = Repo.insert!(%{aged_job | state: "executing", attempt: 1, attempted_at: aged_time})
    pruned = Repo.insert!(%{aged_job | state: "completed", attempt: 1, completed_at: aged_time})

    watch_plugin_ticks()
    start_supervised!({Oban, config})
    conf = Oban.config()
    assert conf.prefix == "public"
    assert Oban.Peer.leader?(conf)
    assert conf.plugins == []
    assert Registry.lookup(Oban, {:plugin, Oban.Lifeline}) == nil
    assert Registry.lookup(Oban, {:plugin, Oban.Pruner}) == nil
    assert_receive {:plugin_tick, %{plugin: Oban.Stager}}, 2_000
    assert Repo.get!(Job, rescued.id).state == "executing"
    assert Repo.get!(Job, pruned.id).state == "completed"
    :ok = stop_supervised(Oban)

    control =
      Keyword.merge(config,
        name: __MODULE__.BasicControl,
        engine: Oban.Engines.Basic,
        queues: false,
        stager: false,
        lifeline: [interval: 25, rescue_after: {1, :second}],
        pruner: [interval: 25, max_age: {1, :second}, limit: 10]
      )

    start_supervised!({Oban, control})
    assert Oban.Peer.leader?(Oban.config(__MODULE__.BasicControl))
    assert_receive {:plugin_tick, %{plugin: Oban.Lifeline, rescued_jobs: [_]}}, 2_000
    assert_receive {:plugin_tick, %{plugin: Oban.Pruner, pruned_count: 1}}, 2_000
    assert Repo.get!(Job, rescued.id).state == "available"
    assert Repo.get(Job, pruned.id) == nil
  end

  for {status, mode} <- [clustered: :global, isolated: :local] do
    test "the loaded stager progresses snooze with #{mode} notification", %{config: config} do
      owner = self()

      perform = fn job ->
        send(owner, {:called, job})

        if job.meta["snoozed"] == 1, do: :ok, else: {:snooze, 0}
      end

      Application.put_env(:ticketing, Worker, %{timeout: :infinity, perform: perform})
      on_exit(fn -> Application.delete_env(:ticketing, Worker) end)
      watch_plugin_ticks()
      watch_predicate_clocks()
      start_supervised!({Oban, Keyword.put(config, :queues, integrations: 5)})

      sonar = Registry.whereis(Oban, Oban.Sonar)
      # Let Sonar process its initial self-notification before forcing the test status.
      assert_receive {:plugin_tick, %{plugin: Oban.Stager}}, 2_000
      :sys.replace_state(sonar, &%{&1 | status: unquote(status)})
      stager = Registry.whereis(Oban, Oban.Stager)
      send(stager, :stage)
      assert %{mode: unquote(mode)} = :sys.get_state(stager)
      assert %{limit: 5} = Oban.check_queue(queue: :integrations)

      # A fixture job has no governed lookup and exercises only snooze and completion.
      now = db_utc()

      inserted =
        Repo.insert!(%Job{
          queue: "integrations",
          worker: to_string(Worker),
          args: %{},
          state: "scheduled",
          scheduled_at: now
        })

      id = inserted.id
      ack = watch_completion()
      assert_receive {:called, %Job{id: ^id} = first}, 2_000
      assert_receive {:plugin_tick, %{plugin: Oban.Stager, staged_jobs: [%{id: ^id}]}}, 2_000
      assert_receive {:called, %Job{id: ^id} = second}, 2_000
      assert second.meta["snoozed"] == 1
      assert first.attempt == second.attempt
      refute first.meta["execution_token"] == second.meta["execution_token"]
      assert_receive {:writer_bracket, ^id, writer_before, writer_after}, 2_000
      assert_receive {:stager_bracket, ^id, "scheduled", _, _, _}, 2_000

      assert_receive {:stager_bracket, ^id, "scheduled", stage_before, eligibility, stage_after},
                     2_000

      assert_receive {:staging_visible, ^id, _}, 2_000
      assert_receive {:staging_visible, ^id, stage_visible}, 2_000
      assert_receive {:fetch_visible, ^id, _, _}, 2_000
      token = second.meta["execution_token"]
      assert_receive {:fetch_visible, ^id, ^token, fetch_visible}, 2_000

      # Use the full DB sampling interval in the worst direction for each predicate.
      assert DateTime.compare(writer_before, writer_after) in [:lt, :eq]
      assert DateTime.compare(stage_before, stage_after) in [:lt, :eq]
      writer_ahead = max(0, DateTime.diff(second.scheduled_at, writer_before, :microsecond))
      stager_behind = max(0, DateTime.diff(stage_after, eligibility, :microsecond))
      assert writer_ahead + stager_behind <= 30_000_000
      assert DateTime.compare(second.scheduled_at, eligibility) in [:lt, :eq]
      assert DateTime.compare(stage_after, stage_visible) in [:lt, :eq]
      # The notification and visibility observation can race the fetch. Either
      # observation gives an upper bound through the transition, including launch.
      progressed = later(stage_visible, fetch_visible)
      assert DateTime.diff(progressed, writer_before, :microsecond) in 0..30_000_000
      assert_receive {^ack, :applied}, 2_000
      assert %{state: "completed"} = Repo.get!(Job, id)
      :ok = stop_supervised(Oban)
    end
  end

  defp watch_plugin_ticks do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:oban, :plugin, :stop], &__MODULE__.observe_plugin/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_plugin(_event, _measurements, metadata, owner) do
    send(owner, {:plugin_tick, metadata})

    for %{id: id} <- Map.get(metadata, :staged_jobs, []) do
      send(owner, {:staging_visible, id, db_utc()})
    end
  end

  defp watch_predicate_clocks do
    id = {__MODULE__, make_ref()}

    events = [
      [:oban, :engine, :snooze_job, :start],
      [:oban, :engine, :snooze_job, :stop],
      [:oban, :engine, :stage_jobs, :start],
      [:oban, :engine, :stage_jobs, :stop],
      [:oban, :engine, :fetch_jobs, :stop],
      [:ticketing, :repo, :query]
    ]

    :ok = :telemetry.attach_many(id, events, &__MODULE__.observe_clock/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def observe_clock([:oban, :engine, :snooze_job, :start], _, _, _) do
    Process.put({__MODULE__, :writer_before}, db_utc())
  end

  def observe_clock([:oban, :engine, :snooze_job, :stop], _, %{job: job}, owner) do
    before = Process.delete({__MODULE__, :writer_before})
    send(owner, {:writer_bracket, job.id, before, db_utc()})
  end

  def observe_clock([:oban, :engine, :stage_jobs, :start], _, _, _) do
    Process.put({__MODULE__, :stage_before}, db_utc())
  end

  def observe_clock([:ticketing, :repo, :query], _, %{cast_params: params, query: sql}, _)
      when is_list(params) do
    if Process.get({__MODULE__, :stage_before}) && String.starts_with?(sql, "UPDATE") do
      cutoff = Enum.find(params, &match?(%DateTime{}, &1))
      Process.put({__MODULE__, :eligibility}, cutoff)
    end
  end

  def observe_clock([:oban, :engine, :stage_jobs, :stop], _, %{jobs: jobs}, owner) do
    before = Process.delete({__MODULE__, :stage_before})
    eligibility = Process.delete({__MODULE__, :eligibility})

    for %{id: id, state: state} <- jobs do
      send(owner, {:stager_bracket, id, state, before, eligibility, db_utc()})
    end
  end

  def observe_clock([:oban, :engine, :fetch_jobs, :stop], _, %{jobs: jobs}, owner) do
    for job <- jobs do
      send(owner, {:fetch_visible, job.id, job.meta["execution_token"], db_utc()})
    end
  end

  def observe_clock(_event, _measurements, _metadata, _owner), do: :ok

  defp db_utc do
    %{rows: [[utc]]} = Repo.query!("SELECT clock_timestamp()")
    utc
  end

  defp later(first, second), do: if(DateTime.after?(first, second), do: first, else: second)

  defp watch_completion do
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        [:ticketing, :outbox, :queue_acknowledgement],
        &__MODULE__.observe_completion/4,
        {self(), id}
      )

    on_exit(fn -> :telemetry.detach(id) end)
    id
  end

  def observe_completion(
        _event,
        _measurements,
        %{action: :complete, outcome: outcome},
        {owner, id}
      ),
      do: send(owner, {id, outcome})

  def observe_completion(_event, _measurements, _meta, _config), do: :ok
end

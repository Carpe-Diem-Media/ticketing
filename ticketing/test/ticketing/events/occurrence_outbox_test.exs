defmodule Ticketing.Events.OccurrenceOutboxTest do
  @moduledoc """
  Runs the real create against real transactions, triggers and connections.

  Each create runs on its own one-connection Repo instance, and the test process reads
  the persisted effects through a separate connection. T numbers refer to section 6 of
  JIP-T0-02B-TICK-100.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 2]

  alias Ash.Error.Forbidden.Policy
  alias Ash.Error.Framework.AssumptionFailed
  alias Ash.Error.Invalid
  alias Ash.Error.Invalid.{TenantRequired, Timeout}
  alias Ash.Error.Query.{InvalidQuery, NotFound}
  alias Ash.Error.Unknown
  alias Ash.Error.Unknown.UnknownError
  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Migrator
  alias Oban.{Engine, Job}
  alias Oban.Engines.Basic
  alias Ticketing.Events
  alias Ticketing.Events.Actions.CreateOccurrence
  alias Ticketing.Events.{Occurrence, OccurrenceCreatedDescriptor}
  alias Ticketing.Identity.Actor
  alias Ticketing.Identity.OwnerFixtures
  alias Ticketing.MigrationRepo
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{EventDescriptor, JobKeyring, SanitizingObanEngine}
  alias Ticketing.Outbox.Jobs.DeliverEventWorker
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @moduletag :capture_log

  @starts ~U[2027-03-05 16:00:00.120000Z]
  @ends ~U[2027-03-05 20:00:00.000000Z]
  @query_event [:ticketing, :repo, :query]
  @producer_key {CreateOccurrence, :producer_errors}
  @enqueue_key {Outbox, :enqueue_errors}
  @marker "tick100-marker"

  @count ~r/count\(/
  @insert ~r/INSERT INTO "occurrences"/
  @policy_read ~r/FROM "occurrence_admission_policies"/
  @event_lock ~r/FROM "events".*FOR UPDATE/s
  @cursor_write ~r/INSERT INTO "outbox_stream_cursors"/
  # The signed binding is the last write of an enqueue.
  @last_enqueue_write ~r/UPDATE .*oban_jobs/s

  @internal {:error, %{code: "ERR_INTERNAL", subcode: nil}}
  @timeout {:error, %{code: "ERR_TIMEOUT", subcode: nil}}
  @validation {:error, %{code: "ERR_VALIDATION", subcode: nil}}
  @not_found {:error, %{code: "ERR_NOT_FOUND", subcode: nil}}
  @conflict {:error, %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}}
  @unique {:error, %{code: "ERR_CONFLICT", subcode: "LOCKS_UNIQUE_VIOLATION"}}
  @replay {:error, %{code: "ERR_CONFLICT", subcode: "EVT_IDEMPOTENCY_REPLAY"}}
  @out_of_policy {:error, %{code: "ERR_VALIDATION", subcode: "EVT_CHECK_IN_WINDOW_OUT_OF_POLICY"}}

  defmodule SpanTracer do
    @moduledoc false
    @behaviour Ash.Tracer

    # Reports metadata, with the span that carries it, to this process and its callers.
    def start_span(_type, name), do: put_spans([name | spans()])
    def stop_span, do: put_spans(tl(spans()))
    def get_span_context, do: nil
    def set_span_context(_context), do: :ok
    def set_error(_error), do: :ok

    def set_metadata(:action, %{operation_id: _operation} = metadata) do
      message = {:span, hd(spans()), metadata}
      Enum.each([self() | Process.get(:"$callers", [])], &send(&1, message))
    end

    def set_metadata(_type, _metadata), do: :ok

    defp spans, do: Process.get(__MODULE__, [])

    defp put_spans(spans) do
      Process.put(__MODULE__, spans)
      :ok
    end
  end

  setup_all do
    install_faults()
    # Reached only when this run created the schema, so teardown never drops another's.
    on_exit(fn -> as_owner(nil, "DROP SCHEMA tick100_faults CASCADE") end)
  end

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    config = Application.fetch_env!(:ticketing, Oban)
    start_supervised!({Oban, Keyword.merge(config, prefix: "public", peer: false, stager: false)})

    observer = make_ref()
    :ok = :telemetry.attach(observer, @query_event, &__MODULE__.observe/4, self())
    on_exit(fn -> :telemetry.detach(observer) end)

    fixture = seed!()
    repo = start_repo!()
    assert {:ok, seeded} = create(repo, fixture)
    queries()
    before = effects(fixture.org_id)
    assert Enum.map(before, &length/1) == [1, 1, 1, 1, 1]
    %{fixture: fixture, repo: repo, before: before, seeded: seeded}
  end

  describe "a committed create" do
    test "persists the exact event, dedupe, cursor and signed job with the Occurrence", ctx do
      %{fixture: fixture, repo: repo, before: before} = ctx
      test = self()

      staged = fn ->
        send(
          test,
          {:visible, separately(fn -> {effects(fixture.org_id), claimable(fixture)} end)}
        )
      end

      params = params(fixture)
      assert {:ok, created} = create(repo, params, fixture, [{@last_enqueue_write, staged}])

      # Every effect was staged, and no other session saw one before the commit.
      assert_received {:visible, {^before, [_seeded_job]}}
      assert ["commit", last_write | _] = queries() |> Enum.map(& &1.sql) |> Enum.reverse()
      assert last_write =~ @last_enqueue_write

      [occurrences, dedupes, [cursor], events, jobs] = effects(fixture.org_id)
      assert [_occurrence] = occurrences -- hd(before)
      assert [event] = events -- Enum.at(before, 3)
      assert [dedupe] = dedupes -- Enum.at(before, 1)
      assert [job] = jobs -- Enum.at(before, 4)

      assert %{
               "event_type" => "ticketing.occurrence.created.v1",
               "topic" => "ticketing.occurrence",
               "source" => "urn:ticketing:evt-2",
               "specversion" => "1.0",
               "datacontenttype" => "application/json",
               "state" => "pending",
               "ordering_sequence" => 2,
               "registry_version_sha" =>
                 "8c49bdee785f70cd26cece299f7251a854eaa7c2de4ca34fe2904a48024db0bf"
             } = event

      assert event["data"] == %{
               "occurrence_id" => created.occurrence_id,
               "event_id" => fixture.event_id,
               "starts_at_utc" => "2027-03-05T16:00:00.120000Z",
               "timezone" => "Africa/Johannesburg",
               "version" => 1
             }

      assert event["trace_id"] == params.trace_id
      assert event["request_id"] == params.request_id
      [occurrence] = occurrences -- hd(before)
      assert event["event_time_utc"] == occurrence["created_at_utc"]
      assert <<_::binary-size(14), "7", _::binary>> = event["cloud_event_id"]

      event_id = event["outbox_event_id"]
      assert dedupe["reserved_outbox_event_id"] == event_id
      assert dedupe["dedupe_key_sha256"] == event["dedupe_key_sha256"]

      assert event["dedupe_key_sha256"] ==
               sha256(
                 ~s({"event_type":"ticketing.occurrence.created.v1","ordered_dedupe_fields":) <>
                   ~s([["org_id","#{fixture.org_id}"],["occurrence_id","#{created.occurrence_id}"],["version",1]]})
               )

      assert event["ordering_key_sha256"] ==
               sha256(
                 ~s({"ordered_fields":[["org_id","#{fixture.org_id}"],["event_id","#{fixture.event_id}"]]})
               )

      assert cursor["ordering_key_sha256"] == event["ordering_key_sha256"]
      assert %{"last_enqueued_sequence" => 2, "last_delivered_sequence" => 0} = cursor

      assert job["worker"] == inspect(DeliverEventWorker)
      key = %{"org_id" => fixture.org_id, "outbox_event_id" => event_id}

      assert job["args"] == %{
               "tenant" => fixture.org_id,
               "primary_key" => key,
               "metadata" => %{},
               "action_arguments" => %{"ticketing_payload" => %{"version" => 1, "args" => key}}
             }

      assert_signed(job, params.request_id)
      assert job["id"] in claimable(fixture)
    end

    test "each Event has its own order and each call its own event", ctx do
      other = add_event!(ctx.fixture)
      assert {:ok, first} = create(ctx.repo, other)
      assert {:ok, second} = create(ctx.repo, other)
      assert {:ok, third} = create(ctx.repo, ctx.fixture)
      [_occurrences, dedupes, cursors, events, jobs] = effects(ctx.fixture.org_id)

      sequences = Map.new(events, &{&1["data"]["occurrence_id"], &1["ordering_sequence"]})
      ids = Enum.map([ctx.seeded, first, second, third], & &1.occurrence_id)
      assert Enum.map(ids, &sequences[&1]) == [1, 1, 2, 2]
      assert Enum.map([dedupes, cursors, events, jobs], &length/1) == [4, 2, 4, 4]
    end

    test "the descriptor matches the installed registry and the public attributes" do
      assert {:ok, %EventDescriptor{event_type: "ticketing.occurrence.created.v1"}} =
               OccurrenceCreatedDescriptor.register()
    end

    test "T25 the create issues only the approved setting SQL and never skips a lock", ctx do
      assert {:ok, _} = create(ctx.repo, ctx.fixture)
      statements = Enum.map(queries(), & &1.sql)
      refute Enum.any?(statements, &(&1 =~ ~r/NOWAIT|SKIP LOCKED/i))
      assert [_lock] = Enum.filter(statements, &(&1 =~ @event_lock))

      settings = Enum.filter(statements, &(&1 =~ ~r/\A\s*SET\b|set_config|current_setting/i))
      {tenant, rest} = Enum.split_with(settings, &(&1 =~ "app.current_org_id"))
      assert tenant != []

      assert rest == [
               "SELECT current_setting('transaction_isolation'), current_setting('transaction_timeout')",
               "SET LOCAL transaction_timeout = '1500ms'"
             ]

      assert %{rows: [["0"]]} =
               on_repo(ctx.repo, fn -> Repo.query!("SHOW transaction_timeout") end)
    end
  end

  describe "waiting for locks" do
    test "T1 an Event lock wait ends with the transaction timeout", ctx do
      peer = hold(ctx.fixture, "SELECT 1 FROM events FOR UPDATE")
      assert create(ctx.repo, ctx.fixture) == @timeout
      assert_failed_with(:transaction_timeout, @event_lock)
      release(peer)
      assert_unchanged(ctx)
    end

    test "T2 a shorter lock timeout is a confirmed timeout", ctx do
      repo = start_repo!(lock_timeout: "300")
      peer = hold(ctx.fixture, "SELECT 1 FROM events FOR UPDATE")
      assert create(repo, ctx.fixture) == @timeout
      assert_failed_with(:lock_not_available, @event_lock)
      release(peer)
      assert_unchanged(ctx)
    end

    test "T3 the count waits within the same budget", ctx do
      peer = hold(ctx.fixture, "SELECT 1")

      # The table lock starts after the Event lock so the count is what waits.
      hooks = [
        {@event_lock,
         fn -> lock_table(peer, "LOCK TABLE occurrences IN ACCESS EXCLUSIVE MODE") end}
      ]

      assert create(ctx.repo, params(ctx.fixture), ctx.fixture, hooks) == @timeout
      assert_failed_with(:transaction_timeout, @count)
      release(peer)
      assert_unchanged(ctx)
    end

    test "T4 the insert waits within the same budget", ctx do
      peer = hold(ctx.fixture, "LOCK TABLE occurrences IN SHARE MODE")
      assert create(ctx.repo, ctx.fixture) == @timeout
      assert_failed_with(:transaction_timeout, @insert)
      release(peer)
      assert_unchanged(ctx)
    end

    test "T5 the victim of a real deadlock reports a conflict and its peer commits", ctx do
      peer = hold(ctx.fixture, "LOCK TABLE occurrences IN SHARE MODE")
      backend = backend(ctx.repo)
      producer = start_create(ctx.repo, params(ctx.fixture), ctx.fixture, [])
      await_blocked(backend)
      send(peer.pid, {:finish, fn -> Repo.query!("UPDATE events SET featured = true") end})

      assert Task.await(producer) == @conflict
      assert {:ok, %{num_rows: 1}} = Task.await(peer)
      assert_failed_with(:deadlock_detected, @insert)
      assert_unchanged(ctx)
      assert %{rows: [[true]]} = in_org(ctx.fixture.org_id, "SELECT featured FROM events")
    end

    test "T9 a canceled statement is not a confirmed timeout", ctx do
      peer = hold(ctx.fixture, "SELECT 1 FROM events FOR UPDATE")
      assert create(start_repo!(statement_timeout: "300"), ctx.fixture) == @internal
      assert_failed_with(:query_canceled, @event_lock)

      backend = backend(ctx.repo)
      producer = start_create(ctx.repo, params(ctx.fixture), ctx.fixture, [])
      await_blocked(backend)
      assert %{rows: [[true]]} = Repo.query!("SELECT pg_cancel_backend($1)", [backend])
      assert Task.await(producer) == @internal
      assert_failed_with(:query_canceled, @event_lock)
      release(peer)
      assert_unchanged(ctx)
    end

    test "T14 an unsafe session is rejected before the Event lock", ctx do
      for parameters <- [
            [transaction_timeout: "30000"],
            [default_transaction_isolation: "repeatable read"],
            [default_transaction_isolation: "serializable"]
          ] do
        assert create(start_repo!(parameters), ctx.fixture) == @internal
        refute Enum.any?(queries(), &(&1.sql =~ @event_lock))
      end

      # Without the armed timer, a transaction timeout does not prove a rollback.
      idle = {~r/FROM "identity_sessions"/, fn -> Process.sleep(700) end}
      repo = start_repo!(transaction_timeout: "400")
      assert create(repo, params(ctx.fixture), ctx.fixture, [idle]) == @internal
      assert Enum.any?(queries(), &(&1.error == :transaction_timeout))
      assert_unchanged(ctx)
    end
  end

  describe "database failures in the producer" do
    test "T6 T23 T27 typed insert failures map to their registered results", ctx do
      for {code, expected, slot} <- [
            {"40001", @conflict, :canonical},
            {"40P01", @conflict, :canonical},
            {"42501", @not_found, :canonical},
            {"57014", @internal, :unclassified},
            {"XX000", @internal, :unclassified},
            {"P0001", @internal, :unclassified}
          ] do
        fault!(ctx.repo, "insert", code)
        assert {code, create(ctx.repo, ctx.fixture)} == {code, expected}
        assert %{sql: "rollback", producer: {:armed, evidence}} = List.last(queries())
        assert if(is_map(evidence), do: :canonical, else: evidence) == slot
        assert_unchanged(ctx)
      end
    end

    test "T7 a generated ID collision is a unique conflict without a retry", ctx do
      fault!(ctx.repo, "id", ctx.seeded.occurrence_id)
      assert create(ctx.repo, ctx.fixture) == @unique
      queries = queries()
      assert [%{error: :unique_violation}] = Enum.filter(queries, &(&1.sql =~ @insert))
      assert_unchanged(ctx)

      # The same ID in another organization is unrelated.
      other = seed!()
      id = ctx.seeded.occurrence_id
      assert {:ok, %{occurrence_id: ^id}} = create(ctx.repo, other)
      assert_unchanged(ctx)
    end

    test "T26 a declared check violation is a validation failure", ctx do
      fault!(ctx.repo, "invalid")
      assert create(ctx.repo, ctx.fixture) == @validation
      queries = queries()
      assert Enum.any?(queries, &(&1.error == :check_violation and &1.sql =~ @insert))
      assert %{producer: {:armed, :unclassified}} = List.last(queries)
      assert_unchanged(ctx)
    end
  end

  describe "failures inside enqueue" do
    test "T18 conflicts in every enqueue write roll back all five effects", ctx do
      for site <- ~w(dedupe cursor event job binding), code <- ~w(40P01 40001) do
        fault!(ctx.repo, site, code)
        assert {site, code, create(ctx.repo, ctx.fixture)} == {site, code, @conflict}
        assert %{producer: {:enqueue, nil}, enqueue: {_, :conflict}} = List.last(queries())
        assert_unchanged(ctx)
      end
    end

    test "T18 a transaction timeout inside enqueue stays the wrapper's result", ctx do
      peer = hold(ctx.fixture, "SELECT 1 FROM outbox_stream_cursors FOR UPDATE")
      assert create(ctx.repo, ctx.fixture) == @timeout
      failed = assert_failed_with(:transaction_timeout, ~r/outbox_stream_cursors/)
      assert {:enqueue, nil} = failed.producer
      release(peer)
      assert_unchanged(ctx)
    end

    test "a real statement timeout during an enqueue write is internal", ctx do
      # Shorter than the transaction timeout, so only the statement timer can fire.
      repo = start_repo!(statement_timeout: "300")
      assert setting(repo, "statement_timeout") == "300ms"

      peer = hold(ctx.fixture, "SELECT 1 FROM outbox_stream_cursors FOR UPDATE")
      assert create(repo, ctx.fixture) == @internal
      assert_enqueue_canceled()
      release(peer)
      assert_unchanged_elsewhere(ctx, repo)
    end

    test "a real external cancellation during an enqueue write is internal", ctx do
      # Without a statement timeout, only the cancel request can cancel the write.
      assert setting(ctx.repo, "statement_timeout") == "0"

      peer = hold(ctx.fixture, "SELECT 1 FROM outbox_stream_cursors FOR UPDATE")
      backend = backend(ctx.repo)
      producer = start_create(ctx.repo, params(ctx.fixture), ctx.fixture, [])
      await_blocked(backend)
      cancel_cursor_write!(backend)
      assert Task.await(producer) == @internal
      assert_enqueue_canceled()
      release(peer)
      assert_unchanged_elsewhere(ctx, ctx.repo)
    end

    test "T18 an active dedupe reservation is a replay conflict", ctx do
      id = Ash.UUIDv7.generate()
      reserve!(ctx, id)
      before = effects(ctx.fixture.org_id)
      fault!(ctx.repo, "id", id)
      assert create(ctx.repo, ctx.fixture) == @replay
      assert %{producer: {:enqueue, nil}} = List.last(queries())
      assert effects(ctx.fixture.org_id) == before
    end

    test "T8 T20 other enqueue database errors stay internal", ctx do
      for site <- ~w(dedupe event job), code <- ~w(23505 57014 XX000) do
        fault!(ctx.repo, site, code)
        assert {site, code, create(ctx.repo, ctx.fixture)} == {site, code, @internal}
        assert_unchanged(ctx)
      end

      # The producer does not supply a class that a detached enqueue handler lost.
      fault!(ctx.repo, "job", "40P01")
      lose = {~r/INSERT INTO "outbox_events"/, fn -> :telemetry.detach(@enqueue_key) end}
      assert create(ctx.repo, params(ctx.fixture), ctx.fixture, [lose]) == @internal
      assert %{producer: {:enqueue, nil}} = List.last(queries())
      assert_unchanged(ctx)
    end
  end

  describe "an older job for the same event" do
    test "a conflict-only insertion rolls back the create and keeps the older job", ctx do
      %{fixture: fixture, repo: repo, before: before} = ctx
      test = self()
      session = :trace.session_create(:tick100_conflict, self(), [])
      on_exit(fn -> :trace.session_destroy(session) end)
      :trace.function(session, {Basic, :insert_job, 3}, [{:_, [], [{:return_trace}]}], [])

      # Runs in the create after its event insert and before the generated trigger.
      conflict = fn ->
        :trace.process(session, self(), true, [:call])

        %{rows: [[event_id]]} =
          Repo.query!(
            "SELECT outbox_event_id::text FROM outbox_events WHERE ordering_sequence = 2"
          )

        send(test, {:older, separately(fn -> insert_older_job(fixture, event_id) end)})
      end

      hooks = [{~r/INSERT INTO "outbox_events"/, conflict}]
      assert create(repo, params(fixture), fixture, hooks) == @internal

      assert_received {:older, {older_id, with_older}}
      assert Enum.take(with_older, 4) == Enum.take(before, 4)
      assert [%{"id" => ^older_id}] = List.last(with_older) -- List.last(before)

      # Oban found the older row and reported a conflict without an error.
      assert_received {:trace, _pid, :return_from, {Basic, :insert_job, 3},
                       {:ok, %Job{id: ^older_id, conflict?: true}}}

      queries = queries()
      assert Enum.all?(queries, &(&1.error == nil))
      assert Enum.any?(queries, &(&1.sql =~ @insert))
      refute Enum.any?(queries, &(&1.sql =~ ~r/INSERT INTO .*oban_jobs/s))
      refute Enum.any?(queries, &(&1.sql =~ @last_enqueue_write))
      assert %{sql: "rollback", producer: {:enqueue, nil}} = List.last(queries)

      %{rows: [[observer]]} = Repo.query!("SELECT pg_backend_pid()")
      assert observer != backend(repo)
      assert effects(fixture.org_id) == with_older
    end
  end

  describe "the end of the transaction" do
    test "T10 a transaction timeout as the commit reply is a confirmed timeout", ctx do
      fault!(ctx.repo, "commit")
      assert create(ctx.repo, ctx.fixture) == @timeout
      assert_failed_with(:transaction_timeout, ~r/\Acommit\z/)
      assert_unchanged(ctx)
    end

    test "T11 a withheld commit error is unconfirmed", ctx do
      repo = proxied_repo!(:withhold_commit_reply)
      fault!(repo, "commit")
      assert create(repo, ctx.fixture) == @internal
      assert_received {:withheld, reply}
      assert reply =~ "25P04"
      assert_failed_with(:connection, ~r/\Acommit\z/)
      assert_unchanged(ctx)
    end

    test "T12 a lost commit reply is internal, is not retried and keeps every effect", ctx do
      repo = proxied_repo!(:withhold_commit_reply)
      assert create(repo, ctx.fixture) == @internal
      assert_received {:withheld, reply}
      assert reply =~ "COMMIT"
      assert [_one] = Enum.filter(queries(), &(&1.sql =~ @insert))

      now = effects(ctx.fixture.org_id)
      assert Enum.map(now, &length/1) == [2, 2, 1, 2, 2]
      assert [_, _, [%{"last_enqueued_sequence" => 2}], _, _] = now

      for {rows, before} <- Enum.zip(now, ctx.before),
          length(rows) == 2,
          do: assert(before -- rows == [])
    end

    test "T13 a deadline that passes after enqueue never sends the commit", ctx do
      assert create(ctx.repo, params(ctx.fixture), ctx.fixture, [
               {@last_enqueue_write, &outlast_budget/0}
             ]) == @timeout

      queries = queries()
      assert Enum.any?(queries, &(&1.sql =~ @last_enqueue_write and &1.error == nil))
      refute Enum.any?(queries, &(&1.sql == "commit"))
      assert_unchanged(ctx)
    end

    test "T16 a tagged failure inside the nested create keeps its result", ctx do
      hook = {@insert, &outlast_budget/0}
      assert create(ctx.repo, params(ctx.fixture), ctx.fixture, [hook]) == @timeout
      refute Enum.any?(queries(), &(&1.sql =~ "outbox"))
      assert_unchanged(ctx)
    end

    test "T15 a connection lost on BEGIN is internal", ctx do
      assert create(proxied_repo!(:cut_begin), ctx.fixture) == @internal
      refute Enum.any?(queries(), &(&1.sql =~ "identity"))
      assert_unchanged(ctx)
    end

    test "T17 a failing rollback does not hide the producer's failure", ctx do
      outside = %{params(ctx.fixture) | check_in_open_at_utc: ~U[2027-01-01 00:00:00.000000Z]}

      for {mode, error, invalid_result} <- [
            {:cut_rollback, :connection, @validation},
            {:fail_rollback, :internal_error, @internal}
          ] do
        assert create(proxied_repo!(mode), outside, ctx.fixture, []) == @out_of_policy
        assert_failed_with(error, ~r/\Arollback\z/)

        repo = proxied_repo!(mode)
        fault!(repo, "invalid")
        assert {mode, create(repo, ctx.fixture)} == {mode, invalid_result}
        assert_failed_with(error, ~r/\Arollback\z/)
        assert_unchanged(ctx)
      end
    end

    test "T24 the Event lock is held for less than two seconds and the pool recovers", ctx do
      %{fixture: fixture} = ctx
      sleep = [{@last_enqueue_write, &outlast_budget/0}]

      for {name, hooks, expected} <- [
            {:success, [], :ok},
            {:slow_commit, [], @timeout},
            {:late_deadline, sleep, @timeout},
            {:stalled_enqueue, [], @timeout}
          ] do
        repo = start_repo!()
        if name == :slow_commit, do: fault!(repo, "commit")

        peer =
          if name == :stalled_enqueue,
            do: hold(fixture, "SELECT 1 FROM outbox_stream_cursors FOR UPDATE")

        {result, held_ms} = measure_lock(repo, fixture, hooks)
        if peer, do: release(peer)

        if expected == :ok, do: assert({:ok, _} = result), else: assert(result == expected)
        IO.puts("TICK-100 Event lock hold, #{name}: #{held_ms} ms")
        assert held_ms < 2_000, "#{name} held the Event for #{held_ms} ms"

        # The same pool serves the next create, on a new connection where one was lost.
        assert {:ok, _} = create(repo, fixture)
      end
    end
  end

  describe "the producer scope" do
    test "T19 a missing handler is attached again before the transaction", ctx do
      :telemetry.detach(@producer_key)
      assert {:ok, _} = create(ctx.repo, ctx.fixture)
      assert Enum.any?(:telemetry.list_handlers(@query_event), &(&1.id == @producer_key))
    end

    test "T19 no transaction opens when the handler cannot be attached", ctx do
      :telemetry.detach(@producer_key)
      on_exit(fn -> :telemetry.detach(@producer_key) end)
      :ok = :telemetry.attach(@producer_key, @query_event, &__MODULE__.observe/4, nil)
      assert create(ctx.repo, ctx.fixture) == @internal
      assert queries() == []
      assert_unchanged(ctx)
    end

    test "T19 a handler lost later does not change the Ash translation", ctx do
      lose = [{@count, fn -> :telemetry.detach(@producer_key) end}]

      for {site, code, expected} <- [
            {"invalid", "", @validation},
            {"insert", "XX000", @internal}
          ] do
        fault!(ctx.repo, site, code)
        assert create(ctx.repo, params(ctx.fixture), ctx.fixture, lose) == expected
        assert %{producer: {:armed, nil}} = List.last(queries())
        assert_unchanged(ctx)
      end

      fault!(ctx.repo, "")
      assert {:ok, _} = create(ctx.repo, params(ctx.fixture), ctx.fixture, lose)
    end

    test "T21 every exit removes the scope and other processes do not reach it", ctx do
      scoped = &CreateOccurrence.with_producer_errors/1

      exits = [
        fn -> {:ok, :value} = scoped.(fn -> {:ok, :value} end) end,
        fn -> assert_raise ArgumentError, fn -> scoped.(fn -> raise ArgumentError end) end end,
        fn -> assert catch_throw(scoped.(fn -> throw(:out) end)) == :out end,
        fn -> assert catch_exit(scoped.(fn -> exit(:out) end)) == :out end
      ]

      for exit <- exits do
        on_repo(ctx.repo, fn ->
          exit.()
          assert Process.get(@producer_key) == nil

          assert {:ok, _} =
                   Events.create_occurrence(params(ctx.fixture), actor: ctx.fixture.actor)

          assert Process.get(@producer_key) == nil
          assert Process.get(CreateOccurrence) == nil
        end)
      end

      elsewhere =
        {@count,
         fn ->
           separately(fn -> assert {:error, _} = Repo.query("SELECT 1/0") end)

           for metadata <- [%{}, %{repo: Repo}, %{repo: MigrationRepo, result: {:error, :other}}] do
             CreateOccurrence.record_query_error(@query_event, %{}, metadata, nil)
           end
         end}

      queries()
      assert {:ok, _} = create(ctx.repo, params(ctx.fixture), ctx.fixture, [elsewhere])
      assert %{sql: "commit", producer: {:armed, nil}} = List.last(queries())
    end

    test "T21 a scope never opens inside another and a contradicted commit is unconfirmed" do
      nested = fn ->
        {:ok, CreateOccurrence.with_producer_errors(fn -> flunk("the function ran") end)}
      end

      assert {:ok, {:error, %UnknownError{error: {:outbox_producer, reason}}}} =
               CreateOccurrence.with_producer_errors(nested)

      assert {:error, reason} == @internal

      for code <- [:unique_violation, :internal_error] do
        assert translated(code, fn -> {:ok, :committed} end) == @internal
      end
    end

    test "T28 Ash errors translate by ERR-1 unless a canonical result exists" do
      not_found = NotFound.exception(resource: Occurrence)
      timeout = Timeout.exception(name: "create", timeout: 1)
      tenant = TenantRequired.exception(resource: Occurrence)
      forbidden = Policy.exception([])
      invalid = InvalidQuery.exception(message: @marker)
      framework = AssumptionFailed.exception(message: @marker)
      unknown = UnknownError.exception(error: @marker)
      no_tenant = {:error, %{code: "ERR_FORBIDDEN", subcode: "TEN_TENANT_CONTEXT_MISSING"}}
      denied = {:error, %{code: "ERR_FORBIDDEN", subcode: nil}}

      wrap = fn errors -> Ash.Error.to_error_class(errors) end

      cases = [
        {[not_found], @not_found},
        {[timeout], @timeout},
        {[tenant], no_tenant},
        {[forbidden], denied},
        {[invalid], @validation},
        {[framework], @internal},
        {[unknown], @internal},
        {[invalid, forbidden], denied},
        {[unknown, invalid], @validation},
        {[framework, invalid], @validation},
        {[forbidden, not_found], @not_found},
        {[tenant, timeout], @timeout}
      ]

      for {errors, expected} <- cases do
        leaf = if match?([_], errors), do: errors, else: []
        container = wrap.(errors)

        nested = Unknown.exception(errors: [Invalid.exception(errors: errors)])

        # An Invalid container around the errors is itself a validation failure.
        nested_expected = if expected == @internal, do: @validation, else: expected

        for {error, expected} <-
              Enum.map([container | leaf], &{&1, expected}) ++ [{nested, nested_expected}],
            run <- [fn -> {:error, error} end, fn -> raise error end] do
          assert {error, translated(nil, run)} == {error, expected}
          assert {error, translated(:check_violation, run)} == {error, expected}

          for {code, canonical} <- [
                deadlock_detected: @conflict,
                serialization_failure: @conflict,
                unique_violation: @unique,
                lock_not_available: @timeout,
                insufficient_privilege: @not_found
              ] do
            assert translated(code, run) == canonical
          end
        end
      end
    end

    test "a failure reports only the Event and Occurrence IDs it has verified", ctx do
      %{fixture: fixture, repo: repo} = ctx
      foreign = seed!()
      observe_outcomes()
      event_id = fixture.event_id
      event_only = %{event_id: event_id}
      params = params(fixture)

      # Nothing is known before the Event is found in the caller's tenant.
      for {changes, expected} <- [
            {%{event_id: Ash.UUIDv7.generate()}, @not_found},
            {%{event_id: foreign.event_id}, @not_found},
            {%{active_role: "unassigned"}, {:error, %{code: "ERR_FORBIDDEN", subcode: nil}}},
            {%{capacity_max: 0}, @validation}
          ] do
        params = Map.merge(params, changes)
        assert {^expected, ids, log} = outcome(fn -> create(repo, params, fixture, []) end)
        assert ids == %{}
        refute log =~ params.event_id
      end

      outside = %{params | check_in_open_at_utc: ~U[2027-01-01 00:00:00.000000Z]}

      assert {@out_of_policy, ^event_only, _} =
               outcome(fn -> create(repo, outside, fixture, []) end)

      # A failed insert returned no Occurrence.
      fault!(repo, "id", ctx.seeded.occurrence_id)
      assert {@unique, ^event_only, _} = outcome(fn -> create(repo, fixture) end)

      # The row was inserted, then rolled back by a failure inside enqueue.
      id = Ash.UUIDv7.generate()
      reserve!(ctx, id)
      fault!(repo, "id", id)
      assert {@replay, ids, _} = outcome(fn -> create(repo, fixture) end)
      assert ids == %{event_id: event_id, occurrence_id: id}

      # The same for a deadline between the insert and enqueue, and for a failed commit.
      fault!(repo, "")
      late = [{@insert, &outlast_budget/0}]
      assert {@timeout, ids, _} = outcome(fn -> create(repo, params, fixture, late) end)
      assert %{event_id: ^event_id, occurrence_id: late_id} = ids

      fault!(repo, "commit")
      assert {@timeout, ids, _} = outcome(fn -> create(repo, fixture) end)
      assert %{event_id: ^event_id, occurrence_id: commit_id} = ids
      assert length(Enum.uniq([ctx.seeded.occurrence_id, id, late_id, commit_id])) == 4

      # Without a commit reply, the reported ID finds the committed row.
      lost = proxied_repo!(:withhold_commit_reply)
      assert {@internal, ids, _} = outcome(fn -> create(lost, fixture) end)
      assert %{event_id: ^event_id, occurrence_id: committed} = ids
      sql = "SELECT occurrence_id::text FROM occurrences WHERE occurrence_id = '#{committed}'"
      assert in_org(fixture.org_id, sql).rows == [[committed]]
    end

    test "a create does not report the IDs of an earlier create in its process", ctx do
      observe_outcomes()
      %{fixture: fixture} = ctx
      missing = %{params(fixture) | event_id: Ash.UUIDv7.generate()}
      run = fn params -> Events.create_occurrence(params, actor: fixture.actor) end

      for {site, code, expected} <- [{"", "", nil}, {"job", "40P01", @conflict}] do
        fault!(ctx.repo, site, code)

        {first, second} =
          on_repo(ctx.repo, fn ->
            {outcome(fn -> run.(params(fixture)) end), outcome(fn -> run.(missing) end)}
          end)

        assert {result, %{event_id: event_id, occurrence_id: _}, _} = first
        assert event_id == fixture.event_id
        if expected, do: assert(result == expected), else: assert({:ok, _} = result)
        assert {@not_found, ids, _} = second
        assert ids == %{}
      end
    end

    test "T22 no input, SQL or database text escapes", ctx do
      test = self()

      events =
        for name <- [:stop, :authorization], do: [:ticketing, :events, :create_occurrence, name]

      handler = make_ref()
      forward = fn event, _, metadata, _ -> send(test, {:action_event, event, metadata}) end
      :ok = :telemetry.attach_many(handler, events, forward, nil)
      on_exit(fn -> :telemetry.detach(handler) end)
      Logger.put_module_level(CreateOccurrence, :debug)
      on_exit(fn -> Logger.delete_module_level(CreateOccurrence) end)

      marked = %{params(ctx.fixture) | venue: %{"name" => @marker}}

      for {site, code} <- [
            {"insert", "40001"},
            {"insert", "XX000"},
            {"invalid", ""},
            {"id", ctx.seeded.occurrence_id},
            {"job", "40P01"},
            {"", ""}
          ] do
        fault!(ctx.repo, site, code)

        {result, log} =
          with_log([metadata: :all], fn -> create(ctx.repo, marked, ctx.fixture, []) end)

        assert log =~ "Occurrence create finished"
        scopes = Enum.map(queries(), &{&1.producer, &1.enqueue})
        assert_received {:action_event, [_, _, _, :authorization], authorization}
        assert_received {:action_event, [_, _, _, :stop], stop}
        assert Enum.sort(Map.keys(stop)) == [:error_code, :operation_id]
        assert Enum.sort(Map.keys(authorization)) == [:operation_id, :verdict]
        # A successful result returns the caller's own Occurrence.
        failure = if match?({:error, _}, result), do: result

        for output <- [inspect(failure), inspect(scopes), inspect({stop, authorization}), log],
            secret <- [@marker, "occurrences_", "INSERT", "40P01", "40001", "XX000", "23514"] do
          refute output =~ secret
        end
      end
    end
  end

  # Reports each create's span metadata and stop event for `outcome/1`.
  defp observe_outcomes do
    tracer = Application.get_env(:ash, :tracer)
    Application.put_env(:ash, :tracer, SpanTracer)
    on_exit(fn -> restore_tracer(tracer) end)
    Logger.put_module_level(CreateOccurrence, :debug)
    on_exit(fn -> Logger.delete_module_level(CreateOccurrence) end)

    handler = make_ref()
    stop = [:ticketing, :events, :create_occurrence, :stop]
    :ok = :telemetry.attach(handler, stop, &__MODULE__.forward_stop/4, nil)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp restore_tracer(nil), do: Application.delete_env(:ash, :tracer)
  defp restore_tracer(tracer), do: Application.put_env(:ash, :tracer, tracer)

  def forward_stop(_event, _measurements, metadata, _config) do
    Enum.each([self() | Process.get(:"$callers", [])], &send(&1, {:stop, metadata}))
  end

  # Returns the result, the IDs on the create's span and its log. The log must carry the
  # same IDs, and neither the metric nor a returned failure may carry any.
  defp outcome(run) do
    {result, log} = with_log([metadata: :all], run)
    assert_receive {:span, "EVT-2.create_occurrence", span}
    assert_receive {:stop, stop}
    refute_received {:span, _name, _metadata}
    assert Enum.sort(Map.keys(stop)) == [:error_code, :operation_id]
    assert log =~ "Occurrence create finished"

    ids = Map.take(span, [:event_id, :occurrence_id])
    allowed = [:operation_id, :request_id, :trace_id, :error_code, :event_id, :occurrence_id]
    assert Map.keys(span) -- allowed == []

    for key <- [:event_id, :occurrence_id] do
      if id = ids[key],
        do: assert(log =~ "#{key}=#{id}"),
        else: refute(log =~ "#{key}=")
    end

    with {:error, reason} <- result do
      assert Enum.sort(Map.keys(reason)) == [:code, :subcode]
      assert span.error_code == reason.code
      for {_key, id} <- ids, do: refute(inspect(reason) =~ id)
    end

    {result, ids, log}
  end

  # Records one database error in a fresh scope, then runs `fun` to a result.
  defp translated(code, fun) do
    result =
      CreateOccurrence.with_producer_errors(fn ->
        if code do
          error = %Postgrex.Error{postgres: %{code: code, message: @marker}}
          metadata = %{repo: Repo, query: "SELECT 1", result: {:error, error}}
          :telemetry.execute(@query_event, %{}, metadata)
        end

        fun.()
      end)

    assert {:error, %UnknownError{error: {:outbox_producer, reason}}} = result
    {:error, reason}
  end

  defp outlast_budget, do: Process.sleep(1_600)

  # Measures from before the create requests the Event lock until an independent waiter
  # for the same Event gets it.
  defp measure_lock(repo, fixture, hooks) do
    test = self()

    report = fn name -> send(test, {name, System.monotonic_time(:millisecond)}) end
    acquired = fn -> report.(:acquired) end
    lock = fn -> in_org(fixture.org_id, "SELECT 1 FROM events FOR UPDATE", acquired) end
    waiter = fn -> spawn_link(fn -> separately(lock) end) end
    before_lock = fn -> report.(:requested) end
    hooks = [{@policy_read, before_lock}, {@event_lock, waiter} | hooks]
    result = create(repo, params(fixture), fixture, hooks)
    assert_receive {:requested, requested}
    assert_receive {:acquired, acquired}, 5_000
    {result, acquired - requested}
  end

  defp create(repo, fixture), do: create(repo, params(fixture), fixture, [])

  defp create(repo, params, fixture, hooks) do
    repo |> start_create(params, fixture, hooks) |> Task.await(15_000)
  end

  # Each hook is `{pattern, fun}` and runs once in the creating process, after the first
  # matching query succeeds.
  defp start_create(repo, params, fixture, hooks) do
    Task.async(fn ->
      Repo.put_dynamic_repo(repo)
      Process.put(:tick100_hooks, hooks)
      Events.create_occurrence(params, actor: fixture.actor)
    end)
  end

  def observe(_event, _measurements, %{query: query, result: result}, test) do
    if hooks = Process.get(:tick100_hooks) do
      send(test, {
        :query,
        %{
          sql: query,
          error: error_code(result),
          producer: Process.get(@producer_key),
          enqueue: Process.get(@enqueue_key)
        }
      })

      if match?({:ok, _}, result), do: run_hook(hooks, query)
    end
  end

  defp run_hook(hooks, query) do
    with {_pattern, fun} = hook <- Enum.find(hooks, fn {pattern, _} -> query =~ pattern end) do
      Process.put(:tick100_hooks, List.delete(hooks, hook))
      fun.()
    end
  end

  defp error_code({:error, %Postgrex.Error{postgres: %{code: code}}}), do: code
  defp error_code({:error, _connection}), do: :connection
  defp error_code(_result), do: nil

  defp queries do
    receive do
      {:query, query} -> [query | queries()]
    after
      0 -> []
    end
  end

  defp assert_failed_with(code, pattern) do
    queries = queries()
    failed = Enum.find(queries, &(&1.error == code and &1.sql =~ pattern))
    assert failed, "no #{code} in #{inspect(Enum.map(queries, &{&1.error, &1.sql}))}"
    failed
  end

  # PostgreSQL canceled the cursor write inside enqueue, and nothing was committed.
  defp assert_enqueue_canceled do
    queries = queries()
    assert [failed] = Enum.filter(queries, &(&1.error != nil))
    assert %{error: :query_canceled, producer: {:enqueue, nil}} = failed
    assert failed.sql =~ @cursor_write
    assert Enum.any?(queries, &(&1.sql =~ @insert and &1.error == nil))
    refute Enum.any?(queries, &(&1.sql == "commit"))

    assert %{sql: "rollback", producer: {:enqueue, nil}, enqueue: {_, :other}} =
             List.last(queries)
  end

  defp assert_unchanged_elsewhere(ctx, repo) do
    %{rows: [[observer]]} = Repo.query!("SELECT pg_backend_pid()")
    assert observer != backend(repo)
    assert_unchanged(ctx)
  end

  defp assert_unchanged(ctx), do: assert(effects(ctx.fixture.org_id) == ctx.before)

  defp start_repo!(parameters \\ [], options \\ []) do
    options =
      [name: nil, pool: DBConnection.ConnectionPool, pool_size: 1, parameters: parameters] ++
        options

    start_supervised!({Repo, options}, id: make_ref())
  end

  defp on_repo(repo, fun) do
    Task.async(fn ->
      Repo.put_dynamic_repo(repo)
      fun.()
    end)
    |> Task.await(15_000)
  end

  defp backend(repo) do
    on_repo(repo, fn -> Repo.query!("SELECT pg_backend_pid()").rows |> hd() |> hd() end)
  end

  defp setting(repo, name) do
    on_repo(repo, fn -> Repo.query!("SHOW #{name}").rows |> hd() |> hd() end)
  end

  defp separately(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)
      result = fun.()
      Sandbox.checkin(Repo)
      result
    end)
    |> Task.await(15_000)
  end

  # Another session that keeps its locks until it is told how to finish.
  defp hold(fixture, sql) do
    test = self()

    peer =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(
          fn ->
            TenantContext.put_current_org!(fixture.org_id)
            Repo.query!(sql)
            send(test, {:held, self()})
            await_finish()
          end,
          timeout: 15_000
        )
      end)

    pid = peer.pid
    assert_receive {:held, ^pid}, 5_000
    peer
  end

  defp await_finish do
    receive do
      {:lock, from, sql} ->
        Repo.query!(sql)
        send(from, {:locked, self()})
        await_finish()

      {:finish, finish} ->
        finish.()

      :release ->
        Repo.rollback(:released)
    end
  end

  defp lock_table(%{pid: pid}, sql) do
    send(pid, {:lock, self(), sql})
    assert_receive {:locked, ^pid}, 5_000
  end

  defp release(peer) do
    send(peer.pid, :release)
    assert {:error, :released} = Task.await(peer)
  end

  defp await_blocked(backend, attempts \\ 500)
  defp await_blocked(_backend, 0), do: flunk("the create never waited for a lock")

  defp await_blocked(backend, attempts) do
    query = "SELECT cardinality(pg_blocking_pids($1)) > 0, pg_sleep(0.01)"
    %{rows: [[blocked?, _]]} = Repo.query!(query, [backend])
    unless blocked?, do: await_blocked(backend, attempts - 1)
  end

  # Cancels only while that backend, in this database and role, waits on the cursor write.
  defp cancel_cursor_write!(backend) do
    query = """
    SELECT pg_cancel_backend(pid) FROM pg_stat_activity
    WHERE pid = $1 AND datname = current_database() AND usename = current_user
      AND state = 'active' AND wait_event_type = 'Lock'
      AND query LIKE 'INSERT INTO "outbox_stream_cursors"%'
    """

    assert %{rows: [[true]]} = Repo.query!(query, [backend])
  end

  # Relays one connection and interferes with its transaction control messages.
  defp proxied_repo!(mode) do
    test = self()
    config = Repo.config()
    upstream = {String.to_charlist(config[:hostname]), config[:port]}
    proxy = start_supervised!({Task, fn -> run_proxy(test, upstream, mode) end}, id: make_ref())
    assert_receive {:proxy_port, ^proxy, port}, 3_000
    start_repo!([], hostname: "127.0.0.1", port: port)
  end

  defp run_proxy(test, {host, port}, mode) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, local_port} = :inet.port(listener)
    send(test, {:proxy_port, self(), local_port})
    {:ok, client} = :gen_tcp.accept(listener)
    # One connection only, so a reconnect cannot hide a retry.
    :ok = :gen_tcp.close(listener)
    {:ok, server} = :gen_tcp.connect(host, port, [:binary, active: true])
    :ok = :inet.setopts(client, active: true)
    relay(%{test: test, client: client, server: server, mode: mode})
  end

  defp relay(%{client: client, server: server} = proxy) do
    receive do
      {:tcp, ^client, data} ->
        case {proxy.mode, control(data)} do
          {:cut_begin, "BEGIN"} ->
            close(proxy)

          {:cut_rollback, "ROLLBACK"} ->
            close(proxy)

          {:fail_rollback, "ROLLBACK"} ->
            :gen_tcp.send(client, rollback_failure())
            relay(proxy)

          {:withhold_commit_reply, "COMMIT"} ->
            :ok = :gen_tcp.send(server, data)
            withhold(proxy, "")

          _forward ->
            :ok = :gen_tcp.send(server, data)
            relay(proxy)
        end

      {:tcp, ^server, data} ->
        :gen_tcp.send(client, data)
        relay(proxy)

      {:tcp_closed, _socket} ->
        close(proxy)
    end
  end

  defp withhold(%{server: server} = proxy, reply) do
    receive do
      {:tcp, ^server, data} ->
        reply = reply <> data
        if reply =~ "COMMIT", do: withheld(proxy, reply), else: withhold(proxy, reply)

      {:tcp_closed, ^server} ->
        withheld(proxy, reply)
    end
  end

  defp withheld(proxy, reply) do
    send(proxy.test, {:withheld, reply})
    close(proxy)
  end

  defp close(%{client: client, server: server}) do
    :gen_tcp.close(client)
    :gen_tcp.close(server)
  end

  defp control(data) do
    Enum.find(~w(BEGIN COMMIT ROLLBACK), &(:binary.match(data, &1 <> <<0>>) != :nomatch))
  end

  # A PostgreSQL ErrorResponse, then ReadyForQuery in a failed transaction.
  defp rollback_failure do
    fields = "SERROR\0VERROR\0CXX000\0M#{@marker}\0\0"
    [<<?E, byte_size(fields) + 4::32>>, fields, <<?Z, 5::32, ?E>>]
  end

  # Fault points stay inert until a session names one. The runtime role performs every write.
  defp install_faults do
    %{rows: [[runtime_role]]} =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn -> Repo.query!("SELECT quote_ident(current_user)") end)
      end)
      |> Task.await()

    triggers =
      for {site, operation, table} <- [
            {"insert", "INSERT", "occurrences"},
            {"dedupe", "INSERT", "outbox_dedupe_keys"},
            {"cursor", "INSERT", "outbox_stream_cursors"},
            {"event", "INSERT", "outbox_events"},
            {"job", "INSERT", "oban_jobs"},
            {"binding", "UPDATE", "oban_jobs"}
          ] do
        """
        CREATE TRIGGER tick100_#{site} BEFORE #{operation} ON public.#{table}
        FOR EACH ROW EXECUTE FUNCTION tick100_faults.fail_write('#{site}')
        """
      end

    as_owner(
      nil,
      [
        "CREATE SCHEMA tick100_faults",
        "GRANT USAGE ON SCHEMA tick100_faults TO #{runtime_role}",
        """
        CREATE FUNCTION tick100_faults.fail_write() RETURNS trigger LANGUAGE plpgsql AS $$
        DECLARE
          site text := current_setting('tick100.site', true);
        BEGIN
          IF site = TG_ARGV[0] THEN
            RAISE EXCEPTION '#{@marker} at %', site
              USING ERRCODE = current_setting('tick100.value');
          END IF;
          RETURN NEW;
        END;
        $$
        """,
        """
        CREATE FUNCTION tick100_faults.change_occurrence() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          CASE current_setting('tick100.site', true)
            WHEN 'id' THEN NEW.occurrence_id := current_setting('tick100.value')::uuid;
            WHEN 'invalid' THEN NEW.capacity_max := 0;
            ELSE NULL;
          END CASE;
          RETURN NEW;
        END;
        $$
        """,
        """
        CREATE FUNCTION tick100_faults.delay_commit() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          IF current_setting('tick100.site', true) = 'commit' THEN
            PERFORM pg_sleep(5);
          END IF;
          RETURN NULL;
        END;
        $$
        """,
        """
        CREATE TRIGGER tick100_change BEFORE INSERT ON public.occurrences
        FOR EACH ROW EXECUTE FUNCTION tick100_faults.change_occurrence()
        """,
        """
        CREATE CONSTRAINT TRIGGER tick100_commit AFTER INSERT ON public.occurrences
        DEFERRABLE INITIALLY DEFERRED
        FOR EACH ROW EXECUTE FUNCTION tick100_faults.delay_commit()
        """
      ] ++ triggers
    )
  end

  # Applies to the pool's current connection and ends with it.
  defp fault!(repo, site, value \\ "") do
    on_repo(repo, fn ->
      Repo.query!(
        "SELECT set_config('tick100.site', $1, false), set_config('tick100.value', $2, false)",
        [site, value]
      )
    end)
  end

  # Reserves the dedupe identity that an Occurrence with this ID will use.
  defp reserve!(ctx, id) do
    {:ok, descriptor} = OccurrenceCreatedDescriptor.register()
    occurrence = %{ctx.seeded | occurrence_id: id}
    context = OccurrenceCreatedDescriptor.context(occurrence, "request", "trace")
    data = OccurrenceCreatedDescriptor.data(occurrence)
    {:ok, digests} = EventDescriptor.digests(descriptor, context, data)
    org_id = ctx.fixture.org_id

    assert {:ok, {:ok, _}} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(org_id)

               Outbox.reserve_dedupe(
                 descriptor.event_type,
                 digests.dedupe_key_sha256,
                 60,
                 Ash.UUIDv7.generate(),
                 tenant: org_id,
                 actor: %{org_id: org_id}
               )
             end)
  end

  # Commits a job with the generated trigger's arguments for an uncommitted event.
  defp insert_older_job(fixture, event_id) do
    key = %{"org_id" => fixture.org_id, "outbox_event_id" => event_id}

    job =
      Repo.insert!(%Job{
        args: %{
          "tenant" => fixture.org_id,
          "primary_key" => key,
          "metadata" => %{},
          "action_arguments" => %{"ticketing_payload" => %{"version" => 1, "args" => key}}
        },
        queue: "integrations",
        worker: inspect(DeliverEventWorker),
        meta: %{"request_binding" => %{"request_id" => "older-request"}}
      })

    {job.id, effects(fixture.org_id)}
  end

  defp claimable(fixture) do
    conf = Oban.config()
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 100)

    {:error, ids} =
      Repo.transaction(fn ->
        assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
        Repo.rollback(for job <- jobs, job.args["tenant"] == fixture.org_id, do: job.id)
      end)

    ids
  end

  defp assert_signed(job, request_id) do
    assert %{"key_id" => key, "request_id" => ^request_id, "signature" => encoded} =
             job["meta"]["request_binding"]

    {:ok, signature} = Base.url_decode64(encoded, padding: false)
    assert %{Oban => %{verify: keyset}} = Application.fetch_env!(:ticketing, SanitizingObanEngine)

    signed = fn id ->
      input = {:ticketing_outbox_request_v1, "public", job["queue"], id, request_id}
      JobKeyring.verify(keyset, :erlang.term_to_binary(input), key, signature)
    end

    assert signed.(job["id"])
    refute signed.(job["id"] + 1)
  end

  defp sha256(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  defp effects(org_id) do
    for {source, order} <- [
          {"occurrences AS t", "occurrence_id"},
          {"outbox_dedupe_keys AS t", "dedupe_key_sha256"},
          {"outbox_stream_cursors AS t", "ordering_key_sha256"},
          {"outbox_events AS t", "outbox_event_id"},
          {"oban_jobs AS t WHERE args->>'tenant' = '#{org_id}'", "id"}
        ] do
      sql = "SELECT jsonb_agg(to_jsonb(t) ORDER BY #{order}) FROM #{source}"
      in_org(org_id, sql).rows |> hd() |> hd()
    end
  end

  defp in_org(org_id, sql, then \\ fn -> :ok end) do
    {:ok, result} =
      Repo.transaction(fn ->
        TenantContext.put_current_org!(org_id)
        result = Repo.query!(sql)
        then.()
        result
      end)

    result
  end

  defp params(fixture) do
    %{
      org_id: fixture.org_id,
      active_scope: "org",
      active_role: "org_admin",
      event_id: fixture.event_id,
      occurrence_kind: "main",
      timezone: "Africa/Johannesburg",
      starts_at_utc: @starts,
      ends_at_utc: @ends,
      check_in_open_at_utc: @starts,
      check_in_close_at_utc: @ends,
      capacity_max: 500,
      inventory_mode: "ga_capacity",
      venue: %{"name" => "Main hall"},
      workshops_require_primary_access: true,
      standalone_allowed: false,
      sales_open_at_utc: nil,
      sales_close_at_utc: nil,
      depth_level: 0,
      reentry_policy: "none",
      scan_preferred_authority: "edge",
      scan_max_offline_age_seconds: 3_600,
      scan_duplicate_grace_seconds: 5,
      scan_stale_behavior: "deny",
      actor_id: fixture.actor.user_id,
      actor_kind: "human",
      request_id: Ash.UUIDv7.generate(),
      trace_id: Ash.UUIDv7.generate()
    }
  end

  defp seed! do
    org_id = Ash.UUIDv7.generate()
    user_id = Ash.UUIDv7.generate()
    session_id = Ash.UUIDv7.generate()
    on_exit(fn -> cleanup(org_id, user_id) end)

    OwnerFixtures.insert_user!(%{id: user_id})
    member = %{org_id: org_id, user_id: user_id}

    OwnerFixtures.insert_org_membership!(
      Map.put(member, :org_membership_id, Ash.UUIDv7.generate())
    )

    OwnerFixtures.insert_session!(Map.put(member, :id, session_id))

    OwnerFixtures.insert_org_role_assignment!(
      Map.merge(member, %{role_assignment_id: Ash.UUIDv7.generate(), role: "org_admin"})
    )

    fixture = %{org_id: org_id, actor: Actor.authenticated_session(user_id, session_id)}

    {:ok, _policy} =
      Events.set_occurrence_admission_policy(
        Map.merge(request(fixture), %{
          max_check_in_early_seconds: 3_600,
          max_check_in_late_seconds: 3_600
        }),
        actor: fixture.actor
      )

    add_event!(fixture)
  end

  defp add_event!(fixture) do
    {:ok, event} =
      Events.create_event(
        Map.merge(request(fixture), %{
          slug: "event-#{Ash.UUIDv7.generate()}",
          visibility: "public",
          default_locale: "en",
          supported_locales: ["en"],
          featured: false,
          taxonomy_refs: []
        }),
        actor: fixture.actor
      )

    Map.put(fixture, :event_id, event.event_id)
  end

  defp request(fixture) do
    %{
      org_id: fixture.org_id,
      active_scope: "org",
      active_role: "org_admin",
      request_id: Ash.UUIDv7.generate(),
      trace_id: Ash.UUIDv7.generate()
    }
  end

  defp cleanup(org_id, user_id) do
    as_owner(org_id, [
      "DELETE FROM oban_jobs WHERE args->>'tenant' = '#{org_id}'"
      | for table <-
              ~w(outbox_events outbox_dedupe_keys outbox_stream_cursors occurrences events
                 occurrence_admission_policies identity_org_role_assignments identity_sessions
                 identity_org_memberships) do
          "DELETE FROM #{table} WHERE org_id = '#{org_id}'"
        end
    ])

    as_owner(org_id, "DELETE FROM identity_users WHERE id = '#{user_id}'")
  end

  # One owner transaction. RLS is also forced on the owner, so tenant rows need the tenant.
  defp as_owner(org_id, statements) do
    run = fn repo -> repo.transaction(fn -> run_statements(repo, org_id, statements) end) end
    {:ok, {:ok, :ok}, _} = Migrator.with_repo(MigrationRepo, run)
    :ok
  end

  defp run_statements(repo, org_id, statements) do
    if org_id,
      do: SQL.query!(repo, "SELECT set_config('app.current_org_id', $1, true)", [org_id])

    Enum.each(List.wrap(statements), &SQL.query!(repo, &1, [], log: false))
  end
end

defmodule Ticketing.Outbox.EnqueueTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import ExUnit.CaptureLog, only: [with_log: 1]

  alias Ash.Error.Unknown.UnknownError
  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Migrator
  alias Oban.{Engine, Job}
  alias Oban.Engines.Basic
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{EnqueueFixture, EventDescriptor, JobKeyring, OutboxEvent}
  alias Ticketing.Outbox.Jobs.DeliverEventWorker
  alias Ticketing.Outbox.SanitizingObanEngine, as: QueueEngine
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @unique [period: :infinity, states: :incomplete, fields: [:args, :queue, :worker]]
  @query_event [:ticketing, :repo, :query]
  @evidence_handler {Outbox, :enqueue_errors}
  @scope_key {Outbox, :enqueue_errors}
  @conflict {:error, %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}}
  @timeout {:error, %{code: "ERR_TIMEOUT", subcode: nil}}
  @internal {:error, :ERR_INTERNAL}

  setup_all do
    install_fault_points()
    # Reached only when this run created the schema, so teardown never drops another's.
    on_exit(&remove_fault_points/0)
  end

  setup tags do
    unless tags[:committed], do: :ok = Sandbox.checkout(Repo)

    prefix = if tags[:temp_queue], do: "pg_temp", else: "public"
    config = Application.fetch_env!(:ticketing, Oban)
    options = Keyword.merge(config, prefix: prefix, peer: false, stager: false)
    options = Keyword.merge(options, Keyword.take(Map.to_list(tags), [:notifier]))
    start_supervised!({Oban, options})

    if tags[:temp_queue] do
      Repo.query!("CREATE TEMP TABLE oban_jobs (LIKE public.oban_jobs INCLUDING ALL)")
    end

    Map.put(EnqueueFixture.input(), :prefix, prefix)
  end

  @tag :committed
  test "commits all four effects and exposes a claimable job only after commit", input do
    on_exit(fn -> cleanup(input.org) end)

    event =
      unboxed(fn ->
        assert {:ok, event} =
                 produce(input, fn ->
                   assert {:ok, event} = enqueue(input)
                   assert counts(input) == [1, 1, 1, 1]
                   assert [] = separately_claimable_jobs(input.org)
                   event
                 end)

        event
      end)

    assert event.org_id == input.org
    assert event.state == "pending"
    assert event.ordering_sequence == 1
    assert event.retention_deadline_at_utc == DateTime.add(event.event_time_utc, 365, :day)
    assert event.pending_head_deadline_at_utc == nil

    unboxed(fn ->
      assert counts(input) == [1, 1, 1, 1]

      in_org(input.org, fn ->
        assert %{rows: [[1, 0]]} =
                 Repo.query!(
                   "SELECT last_enqueued_sequence, last_delivered_sequence FROM outbox_stream_cursors"
                 )

        event_id = event.outbox_event_id

        assert %{rows: [[^event_id]]} =
                 Repo.query!("SELECT reserved_outbox_event_id::text FROM outbox_dedupe_keys")
      end)

      assert [job] = jobs(input)
      assert job.args == expected_args(event)
      assert job.worker == inspect(DeliverEventWorker)
      assert_binding(job, event)
      assert [job.id] == separately_claimable_jobs(input.org)
    end)
  end

  test "both persisted dedupe deadlines equal transaction time plus the registered window",
       input do
    window = input.descriptor.dedupe_window_seconds

    assert {:ok, :ok} =
             produce(input, fn ->
               assert {:ok, event} = enqueue(input)

               expected =
                 Repo.query!(
                   """
                   SELECT (transaction_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $1)
                   """,
                   [window * 1.0]
                 )

               assert %{rows: [[deadline]]} = expected

               assert %{rows: [[^deadline, ^deadline]]} =
                        Repo.query!(
                          """
                          SELECT reservation.active_until_utc, event.dedupe_active_until_utc
                          FROM outbox_dedupe_keys AS reservation
                          JOIN outbox_events AS event
                            ON event.org_id = reservation.org_id
                           AND event.outbox_event_id = reservation.reserved_outbox_event_id
                          WHERE event.outbox_event_id = $1::text::uuid
                          """,
                          [event.outbox_event_id]
                        )

               :ok
             end)
  end

  test "a producer rollback after the job insert removes all four effects", input do
    assert {:error, :ERR_INTERNAL} =
             produce(input, fn ->
               assert {:ok, event} = enqueue(input)
               assert counts(input) == [1, 1, 1, 1]
               assert [job] = jobs(input)
               assert_binding(job, event)
               {:error, :forced_rollback}
             end)

    assert counts(input) == [0, 0, 0, 0]
  end

  test "an in-window duplicate leaves the existing rows and job unchanged", input do
    assert {:ok, _event} = enqueue(input)
    assert [job] = jobs(input)
    assert {:error, :EVT_IDEMPOTENCY_REPLAY} = enqueue(input)
    assert counts(input) == [1, 1, 1, 1]
    assert jobs(input) == [job]
  end

  test "a missing signer rolls back the event, reservation, cursor and unsigned job", input do
    install_signer(nil)
    assert_failed_enqueue(input)
  end

  test "failed enqueue leaves an existing stream cursor at its previous sequence", input do
    assert {:ok, _event} = enqueue(input)
    assert [job] = jobs(input)
    install_signer(nil)

    second = %{input | payload: Map.put(input.payload, "version", "next")}
    assert {:error, :ERR_INTERNAL} = enqueue(second)
    assert counts(input) == [1, 1, 1, 1]
    assert jobs(input) == [job]

    in_org(input.org, fn ->
      assert %{rows: [[1]]} =
               Repo.query!("SELECT last_enqueued_sequence FROM outbox_stream_cursors")
    end)
  end

  test "a missing verifier rolls back the signed but unverifiable job and the other effects",
       input do
    update_capabilities(&Map.delete(&1, :verify))
    assert_failed_enqueue(input)
  end

  test "an unbound generated job rolls back all writes", input do
    install_metadata_reader(fn _event -> %{unexpected: true} end)
    assert_failed_enqueue(input)
  end

  test "a missing transaction insertion context rolls back all writes", input do
    install_metadata_reader(fn _event ->
      Process.delete({QueueEngine, :insert_context})
      %{}
    end)

    assert_failed_enqueue(input)
  end

  @tag :temp_queue
  test "a row that differs from the generated job is unverifiable and rolls back", input do
    fault_queue("INSERT", "NEW.args := NEW.args || '{\"unexpected\": true}'::jsonb; RETURN NEW;")
    reject_signing_attempts()
    assert_failed_enqueue(input)
    refute_received :unexpected_signing
  end

  @tag :temp_queue
  test "an empty insertion result rolls back all writes", input do
    fault_queue("INSERT", "RETURN NULL;")
    reject_signing_attempts()
    assert_failed_enqueue(input)
    refute_received :unexpected_signing
  end

  @tag :temp_queue
  test "a failed binding write rolls back all writes", input do
    fault_queue("UPDATE", "RETURN NULL;")
    assert_failed_enqueue(input)
  end

  @tag :committed
  test "a conflict-only result leaves the older row and its metadata intact", input do
    on_exit(fn -> cleanup(input.org) end)
    owner = self()
    reject_signing_attempts()

    install_metadata_reader(fn event ->
      existing =
        on_separate_connection(fn ->
          job =
            Repo.insert!(%Job{
              args: expected_args(event),
              queue: "integrations",
              worker: inspect(DeliverEventWorker),
              meta: %{"request_binding" => %{"request_id" => "older-request"}}
            })

          Repo.get!(Job, job.id, prefix: input.prefix)
        end)

      send(owner, {:older_job, existing})
      %{}
    end)

    unboxed(fn ->
      assert {:error, :ERR_INTERNAL} = enqueue(input)
      assert_received {:older_job, existing}
      assert counts(input) == [0, 0, 0, 1]
      assert jobs(input) == [existing]
      refute_received :unexpected_signing
    end)
  end

  @tag :committed
  test "two tenant enqueues collide on Basic's lock and only the winner commits", input do
    winner = collision_input(input, "01962a76-c000-7000-8000-000000000087")
    loser = collision_input(input, "01962a76-c000-7000-8000-000000000088")
    collision = EnqueueFixture.basic_collision(Oban.config(), winner.org, loser.org, @unique)

    assert {expected_key, winner_event, loser_event} = collision,
           "The loaded Basic build produced no collision in the bounded fixture search"

    on_exit(fn -> cleanup(winner.org) end)
    on_exit(fn -> cleanup(loser.org) end)

    existing = seed_existing_enqueue(loser)
    session = :trace.session_create(:outbox_basic_conflict, self(), [])
    :trace.function(session, {Basic, :insert_job, 3}, [{:_, [], [{:return_trace}]}], [])
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(handler, [:ticketing, :repo, :query], &__MODULE__.observe_lock/4, self())

    first = contend(winner, winner_event, :winner, session)
    second = contend(loser, loser_event, :loser, session)

    try do
      assert_collision_overlap(second.pid, expected_key, loser.org, loser_event)
      send(first.pid, :finish_insert)

      assert_receive {:enqueue_returned, :winner, winner_backend, {:ok, event}}, 3_000
      assert event.outbox_event_id == winner_event
      assert_receive {:enqueue_returned, :loser, loser_backend, {:error, :ERR_INTERNAL}}, 3_000

      on_separate_connection(fn ->
        assert backend_pid() not in [winner_backend, loser_backend]
        assert counts(winner) == [1, 1, 1, 1]
        assert [job] = jobs(winner)
        assert job.args == expected_args(event)
        assert_binding(job, event)
        assert persisted_effects(loser) == existing
      end)
    after
      send(first.pid, :finish_insert)
      send(second.pid, :begin_enqueue)
      Enum.each([first, second], &send(&1.pid, :release_checkout))
      Task.await(first)
      Task.await(second)
      :trace.session_destroy(session)
      :telemetry.detach(handler)
    end
  end

  @tag :temp_queue
  test "a first-deployment queue receives only the v1 reference envelope", input do
    assert Repo.all(Job, prefix: input.prefix) == []
    assert {:ok, event} = enqueue(input)

    assert [job] = jobs(input)
    assert job.args == expected_args(event)
    assert byte_size(Jason.encode!(job.args)) <= 2_048
    assert job.max_attempts == 7
    assert job.tags == []
    assert job.errors == []
    assert_binding(job, event)
  end

  test "the real trigger protects reserved arguments and fresh binding metadata", input do
    assert {:ok, event} = enqueue(input)
    [existing] = jobs(input)

    reserved = %{
      actor: "raw-actor",
      metadata: "raw-metadata",
      primary_key: "bad-key",
      tenant: "wrong-tenant",
      action_arguments: "bad-payload"
    }

    options = [
      args: reserved,
      tenant: event.org_id,
      action_arguments: expected_args(event)["action_arguments"],
      meta: %{"execution_token" => "forged", "request_binding" => "forged"},
      tags: ["synthetic-personal-data"],
      unique: @unique
    ]

    # Use a fresh reference so the engine must actually insert and sign.
    fresh_event = %{event | outbox_event_id: Ash.UUIDv7.generate()}

    options =
      Keyword.put(options, :action_arguments, expected_args(fresh_event)["action_arguments"])

    changeset = AshOban.build_trigger(fresh_event, :deliver_event, options)
    assert {:error, :unbound_job} = QueueEngine.insert_job(Oban.config(), changeset, [])

    binding = %{
      org_id: event.org_id,
      event_id: fresh_event.outbox_event_id,
      request_id: event.request_id
    }

    assert {:error, :unbound_job} =
             QueueEngine.with_insertion_context(
               %{binding | event_id: event.outbox_event_id},
               fn ->
                 QueueEngine.insert_job(Oban.config(), changeset, [])
               end
             )

    assert [^existing] = jobs(input)

    assert %Job{id: id} =
             inserted =
             QueueEngine.with_insertion_context(binding, fn ->
               AshOban.run_trigger(fresh_event, :deliver_event, options)
             end)

    assert id != existing.id
    assert inserted.args == expected_args(fresh_event)
    assert inserted.tags == []
    assert Map.keys(inserted.meta) == ["request_binding"]
    assert_binding(inserted, fresh_event)
  end

  test "cross-tenant requests fail closed before persistence", input do
    assert {:error, :ERR_NOT_FOUND} =
             enqueue(input, tenant: input.org, actor: %{org_id: Ash.UUIDv7.generate()})

    assert {:error, :ERR_NOT_FOUND} =
             enqueue(%{input | context: %{input.context | "org_id" => Ash.UUIDv7.generate()}})

    assert counts(input) == [0, 0, 0, 0]
  end

  test "callers cannot replace framework job options or event state", input do
    assert {:error, :EVT_CONTEXT_MISSING} =
             enqueue(input, options(input) ++ [args: %{tenant: Ash.UUIDv7.generate()}])

    context = Map.put(input.context, "state", "delivered")
    assert {:error, :EVT_CONTEXT_MISSING} = enqueue(%{input | context: context})
    assert counts(input) == [0, 0, 0, 0]
  end

  test "rejects a forged descriptor or missing request ID", input do
    descriptor = %{input.descriptor | dedupe_window_seconds: 1}
    assert {:error, :EVT_INVALID_TYPE} = enqueue(%{input | descriptor: descriptor})

    context = Map.delete(input.context, "request_id")
    assert {:error, :EVT_CONTEXT_MISSING} = enqueue(%{input | context: context})
    assert counts(input) == [0, 0, 0, 0]
  end

  describe "typed database errors" do
    @describetag :committed

    setup input do
      on_exit(fn -> cleanup(input.org) end)
      seeded = seed(input)
      %{next: %{input | payload: Map.put(input.payload, "version", "next")}, seeded: seeded}
    end

    for site <- ~w(dedupe cursor event job binding), mode <- [:standalone, :nested] do
      test "E1 #{mode} conflicts in the #{site} write roll back every effect", input do
        for code <- ~w(40P01 40001) do
          result = with_fault(unquote(site), code, fn -> attempt(unquote(mode), input.next) end)

          assert {code, result} == {code, @conflict}
          assert snapshot(input) == input.seeded
        end
      end
    end

    test "a second fault point install fails and leaves the first one intact", input do
      installed = fault_point_oids()

      assert Enum.frequencies_by(installed, &hd/1) ==
               %{"schema" => 1, "relation" => 1, "function" => 4, "trigger" => 5}

      error = assert_raise Postgrex.Error, &install_fault_points/0
      assert error.postgres.code == :duplicate_schema

      # A failure after earlier statements succeeded rolls those back too.
      late_collision = [
        "CREATE TABLE tick98_faults.partial_install (id integer)",
        "CREATE SCHEMA tick98_faults"
      ]

      error = assert_raise Postgrex.Error, fn -> as_owner(late_collision) end
      assert error.postgres.code == :duplicate_schema

      assert fault_point_oids() == installed
      assert snapshot(input) == input.seeded
    end

    test "E1 faults run under the constrained role, which owns none of the tables", input do
      unboxed(fn ->
        assert %{rows: [[false, false, false]]} =
                 Repo.query!("""
                 SELECT role.rolsuper, role.rolbypassrls,
                        bool_or(relation.relowner = role.oid)
                 FROM pg_roles AS role
                 CROSS JOIN pg_class AS relation
                 WHERE role.rolname = current_user
                   AND relation.oid IN ('outbox_events'::regclass, 'oban_jobs'::regclass)
                 GROUP BY role.rolsuper, role.rolbypassrls
                 """)
      end)

      assert snapshot(input) == input.seeded
    end

    test "E2 the victim of a real deadlock reports a conflict and spares the other session",
         input do
      observe_queries()
      next = input.next
      {:ok, digests} = EventDescriptor.digests(next.descriptor, next.context, next.payload)
      reserved_event = Ash.UUIDv7.generate()

      peer =
        hold_cursor(next, fn ->
          assert {:ok, _reservation} =
                   Outbox.reserve_dedupe(
                     next.descriptor.event_type,
                     digests.dedupe_key_sha256,
                     60,
                     reserved_event,
                     options(next)
                   )
        end)

      result =
        unboxed(fn ->
          send(peer.pid, {:finish_after_blocking, backend_pid()})
          attempt(:nested, next)
        end)

      assert {:ok, _reservation} = Task.await(peer)
      assert result == @conflict
      assert_received {:query_error, _pid, :deadlock_detected, _query}

      # The peer committed one reservation and one sequence. Nothing else changed.
      {{[dedupe, [cursor], events], jobs}, producers} = snapshot(input)
      {{[seeded_dedupe, [seeded_cursor], seeded_events], seeded_jobs}, seeded} = input.seeded
      assert [%{"reserved_outbox_event_id" => ^reserved_event}] = dedupe -- seeded_dedupe
      assert seeded_dedupe -- dedupe == []
      assert cursor["last_enqueued_sequence"] == seeded_cursor["last_enqueued_sequence"] + 1
      assert {events, jobs, producers} == {seeded_events, seeded_jobs, seeded}
    end

    for mode <- [:standalone, :nested] do
      test "E3 #{mode} job insert failure makes one Basic attempt on one backend", input do
        session = :trace.session_create(:outbox_basic_attempts, self(), [])
        :trace.function(session, {Basic, :insert_unique, 5}, true, [:local])

        try do
          for code <- ~w(40P01 40001) do
            # A tracer cannot trace itself, so the enqueue runs in its own process.
            {before, result, later} =
              Task.async(fn ->
                :trace.process(session, self(), true, [:call, :arity])

                with_fault("job", code, fn ->
                  {backend_pid(), attempt(unquote(mode), input.next), backend_pid()}
                end)
              end)
              |> Task.await()

            assert result == @conflict
            assert before == later
            assert_receive {:trace, _pid, :call, {Basic, :insert_unique, 5}}
            refute_received {:trace, _pid, :call, {Basic, :insert_unique, 5}}
            assert snapshot(input) == input.seeded
          end
        after
          :trace.session_destroy(session)
        end
      end
    end

    @tag notifier: Oban.Notifiers.Postgres
    test "E4 discarded advisory-lock and notification errors still decide the result", input do
      assert %{testing: :disabled, notifier: {Oban.Notifiers.Postgres, _}} = Oban.config()
      observe_queries()

      for {site, sql} <- [
            {"lock", "SELECT pg_try_advisory_xact_lock($1)"},
            {"notify", "SELECT pg_notify($1, payload)"}
          ],
          mode <- [:standalone, :nested],
          {code, name, expected} <- [
            {"40P01", :deadlock_detected, @conflict},
            {"55P03", :lock_not_available, @timeout}
          ] do
        result =
          with_settings([{"search_path", "tick98_faults, pg_catalog, public"}], fn ->
            with_fault(site, code, fn -> attempt(mode, input.next) end)
          end)

        assert {site, mode, result} == {site, mode, expected}
        assert_received {:query_error, _pid, ^name, query}
        assert query =~ sql
        _later_errors = received_error_codes()
        assert snapshot(input) == input.seeded
      end
    end

    test "E5 a real statement timeout is an unconfirmed cancellation", input do
      assert_blocked_enqueue(input, "statement_timeout", :query_canceled, @internal)
    end

    test "E6 an external cancellation reports the same internal error", input do
      observe_queries()
      peer = hold_cursor(input.next, fn -> Repo.rollback(:released) end)

      result =
        unboxed(fn ->
          backend = backend_pid()

          canceller =
            Task.async(fn ->
              unboxed(fn ->
                await_blocked(backend)
                assert %{rows: [[true]]} = Repo.query!("SELECT pg_cancel_backend($1)", [backend])
              end)
            end)

          result = attempt(:nested, input.next)
          Task.await(canceller)
          result
        end)

      release(peer)
      assert result == @internal
      assert_received {:query_error, _pid, :query_canceled, _query}
      assert snapshot(input) == input.seeded
    end

    test "E7 a received transaction timeout is a confirmed timeout", input do
      assert_blocked_enqueue(input, "transaction_timeout", :transaction_timeout, @timeout)
    end

    test "E8 a real lock timeout is a confirmed timeout", input do
      assert_blocked_enqueue(input, "lock_timeout", :lock_not_available, @timeout)
    end

    test "E8 no enqueue statement can raise 55P03 without a lock timeout", input do
      # NOWAIT is the other ordinary source of 55P03. Qualify the generated SQL.
      observe_queries(&__MODULE__.observe_statement/4)
      assert {:ok, _event} = unboxed(fn -> attempt(:nested, input.next) end)

      statements = received_statements()

      for table <- ~w(outbox_dedupe_keys outbox_stream_cursors outbox_events oban_jobs) do
        assert Enum.any?(statements, &(&1 =~ table)), "no statement for #{table}"
      end

      refute Enum.any?(statements, &(&1 =~ ~r/\bNOWAIT\b/i))
    end

    test "E9 connection loss without a typed error is internal and is not retried", input do
      owner = self()
      proxy = start_proxy()
      observe_queries()

      install_metadata_reader(fn _event ->
        send(owner, :metadata_read)
        proxy_call(proxy, :cut)
        %{}
      end)

      {result, _log} =
        with_log(fn -> through_proxy(proxy, fn -> attempt(:nested, input.next) end) end)

      assert result == @internal
      assert_received :metadata_read
      refute_received :metadata_read
      assert Enum.uniq(received_error_codes()) == [:connection]
      assert snapshot(input) == input.seeded
    end

    test "E10 a lost commit reply is unconfirmed although all five effects committed", input do
      owner = self()
      proxy = start_proxy()

      {result, _log} =
        with_log(fn ->
          through_proxy(proxy, fn ->
            produce(input.next, fn ->
              assert {:ok, event} = enqueue(input.next)
              send(owner, {:provisional, event.outbox_event_id})
              proxy_call(proxy, :drop_commit_reply)
              event
            end)
          end)
        end)

      assert result == @internal
      assert_received {:dropped_commit_reply, reply}
      assert reply =~ "COMMIT"
      assert_received {:provisional, event_id}

      {{[dedupe, [cursor], events], jobs}, producers} = snapshot(input)
      {{[seeded_dedupe, [seeded_cursor], seeded_events], seeded_jobs}, seeded} = input.seeded
      assert [%{"reserved_outbox_event_id" => ^event_id}] = dedupe -- seeded_dedupe
      assert cursor["last_enqueued_sequence"] == seeded_cursor["last_enqueued_sequence"] + 1
      assert [%{"outbox_event_id" => ^event_id}] = events -- seeded_events

      assert [%{args: %{"primary_key" => %{"outbox_event_id" => ^event_id}}}] =
               jobs -- seeded_jobs

      assert producers == seeded + 1
    end

    test "E11 a tagged producer failure passes through and any other shape is internal", input do
      coded = %{code: "ERR_PRECONDITION", subcode: nil}
      subcoded = %{code: "ERR_CONFLICT", subcode: "SOME_SUBCODE"}

      for {error, expected} <- [
            {tagged(:capacity_reached), {:error, {:producer, :capacity_reached}}},
            {tagged(coded), {:error, {:producer, coded}}},
            {tagged(subcoded), {:error, {:producer, subcoded}}},
            {tagged("text"), @internal},
            {tagged(%{code: "ERR_CONFLICT"}), @internal},
            {tagged(%{code: :ERR_CONFLICT, subcode: nil}), @internal},
            {tagged(Map.put(coded, :detail, "text")), @internal},
            {UnknownError.exception(error: "text"), @internal},
            {:untagged, @internal}
          ] do
        result =
          unboxed(fn ->
            produce(input.next, fn ->
              assert {:ok, _event} = enqueue(input.next)
              {:error, error}
            end)
          end)

        assert {error, result} == {error, expected}
        assert snapshot(input) == input.seeded
      end
    end

    test "E11 a nested enqueue without a scope writes nothing and aborts its producer", input do
      owner = self()
      observe_queries(&__MODULE__.observe_writes/4)

      assert {:error, %UnknownError{error: {:outbox_enqueue, :ERR_INTERNAL}}} =
               unboxed(fn ->
                 Ash.transact(
                   OutboxEvent,
                   fn ->
                     insert_producer(input.next)
                     send(owner, :producer_written)
                     enqueue(input.next)
                     send(owner, :producer_continued)
                   end,
                   tenant: input.org
                 )
               end)

      assert_received :producer_written
      refute_received :producer_continued
      refute_received :outbox_write
      assert snapshot(input) == input.seeded

      # The same observer sees the writes of an enqueue that does run.
      assert {:ok, _event} = unboxed(fn -> attempt(:nested, input.next) end)
      assert_received :outbox_write
    end

    test "E11 a second scope or a scope inside a transaction never runs its function", input do
      never = fn -> flunk("the function ran") end

      unboxed(fn ->
        assert {:ok, @internal} =
                 Outbox.with_enqueue_errors(fn -> {:ok, Outbox.with_enqueue_errors(never)} end)

        assert {:ok, @internal} =
                 Ash.transact(OutboxEvent, fn -> {:ok, Outbox.with_enqueue_errors(never)} end,
                   tenant: input.org
                 )
                 |> flatten()

        # Enqueue without a transaction would commit on its own inside the scope.
        assert {:ok, @internal} = Outbox.with_enqueue_errors(fn -> {:ok, enqueue(input.next)} end)
      end)

      assert snapshot(input) == input.seeded
    end

    test "E12 errors outside this process, enqueue call or repository are not recorded", input do
      install_metadata_reader(fn _event ->
        on_separate_connection(fn -> assert {:error, _} = Repo.query("SELECT 1/0") end)

        for metadata <- [
              %{},
              %{repo: Repo},
              %{repo: Repo, result: :unexpected},
              %{repo: Ticketing.MigrationRepo, result: {:error, :other_repo}}
            ] do
          :telemetry.execute(@query_event, %{}, metadata)
        end

        %{}
      end)

      result =
        unboxed(fn ->
          Outbox.with_enqueue_errors(fn ->
            assert {:error, _} = Repo.query("SELECT 1/0")

            result =
              Ash.transact(
                OutboxEvent,
                fn ->
                  assert {:ok, event} = enqueue(input.next)
                  event
                end,
                tenant: input.org
              )

            assert {:error, _} = Repo.query("SELECT 1/0")
            result
          end)
        end)

      assert {:ok, %OutboxEvent{}} = result
      assert handler_attached?()
    end

    test "E13 the scope ends on return, raise, throw and exit", input do
      unboxed(fn ->
        assert {:ok, :value} = Outbox.with_enqueue_errors(fn -> {:ok, :value} end)
        assert_no_scope()

        assert_raise ArgumentError, "producer", fn ->
          Outbox.with_enqueue_errors(fn -> raise ArgumentError, "producer" end)
        end

        assert_no_scope()
        assert catch_throw(Outbox.with_enqueue_errors(fn -> throw(:producer) end)) == :producer
        assert_no_scope()
        assert catch_exit(Outbox.with_enqueue_errors(fn -> exit(:producer) end)) == :producer
        assert_no_scope()

        for error <- [
              %Postgrex.Error{message: "lost"},
              %DBConnection.ConnectionError{message: "lost"}
            ] do
          assert @internal = Outbox.with_enqueue_errors(fn -> raise error end)
          assert_no_scope()
        end

        assert {:ok, _event} = enqueue(input.next)
        assert_no_scope()
      end)
    end

    test "E13 a missing handler is attached again before the first write", input do
      :telemetry.detach(@evidence_handler)
      refute handler_attached?()
      assert {:ok, _event} = unboxed(fn -> enqueue(input.next) end)
      assert handler_attached?()

      :telemetry.detach(@evidence_handler)

      result =
        with_fault("job", "40P01", fn ->
          attempt(:nested, %{input.next | payload: other(input)})
        end)

      assert result == @conflict
    end

    test "E13 enqueue fails before writing when its handler cannot be attached", input do
      :telemetry.detach(@evidence_handler)
      # Another function under the reserved identifier makes attachment fail.
      :ok =
        :telemetry.attach(@evidence_handler, @query_event, &__MODULE__.observe_writes/4, self())

      on_exit(fn -> :telemetry.detach(@evidence_handler) end)

      assert @internal = unboxed(fn -> attempt(:standalone, input.next) end)
      assert @internal = unboxed(fn -> attempt(:nested, input.next) end)
      refute_received :outbox_write
      :telemetry.detach(@evidence_handler)
      assert snapshot(input) == input.seeded
    end

    test "E13 losing the handler during a call rolls back a provisional success", input do
      install_metadata_reader(fn _event ->
        :telemetry.detach(@evidence_handler)
        %{}
      end)

      for mode <- [:standalone, :nested] do
        assert {mode, @internal} == {mode, unboxed(fn -> attempt(mode, input.next) end)}
        assert snapshot(input) == input.seeded
      end
    end

    test "E14 no database text, SQL or payload escapes", input do
      marked = %{input.next | payload: Map.put(input.payload, "version", "payload-tick98-marker")}
      owner = self()

      for site <- ~w(dedupe cursor event job binding), code <- ~w(40P01 57014 XX000) do
        {result, log} =
          with_log(fn ->
            with_fault(site, code, fn ->
              assert {:error, _} = attempt(:standalone, marked)

              Outbox.with_enqueue_errors(fn ->
                result =
                  Ash.transact(
                    OutboxEvent,
                    fn ->
                      insert_producer(marked)
                      enqueue(marked)
                    end,
                    tenant: marked.org
                  )

                send(owner, {:scope, Process.get(@scope_key)})
                result
              end)
            end)
          end)

        assert result == if(code == "40P01", do: @conflict, else: @internal)
        assert_received {:scope, scope}
        refute is_nil(scope)

        for output <- [inspect(result), inspect(scope), log] do
          refute output =~ "tick98"
          refute output =~ code
          refute output =~ "INSERT"
        end
      end

      assert snapshot(input) == input.seeded
    end

    test "E15 existing atom failures are unchanged, standalone and nested", input do
      next = input.next

      cases = [
        {:EVT_IDEMPOTENCY_REPLAY, %{next | payload: input.payload}},
        {:EVT_CONTEXT_MISSING, %{next | context: Map.delete(next.context, "request_id")}},
        {:EVT_INVALID_TYPE, %{next | descriptor: %{next.descriptor | dedupe_window_seconds: 1}}},
        {:ERR_NOT_FOUND, %{next | context: %{next.context | "org_id" => Ash.UUIDv7.generate()}}}
      ]

      for {code, failing} <- cases, mode <- [:standalone, :nested] do
        assert {mode, {:error, code}} == {mode, unboxed(fn -> attempt(mode, failing) end)}
      end

      install_signer(nil)

      for mode <- [:standalone, :nested] do
        assert {mode, @internal} == {mode, unboxed(fn -> attempt(mode, next) end)}
      end

      assert snapshot(input) == input.seeded
    end
  end

  # Owner-only fault points for this module. Each one stays inert until a test names
  # it in a session setting. The runtime role still performs every enqueue write.
  # An existing schema belongs to someone else, so creation fails and changes nothing.
  defp install_fault_points do
    %{rows: [[runtime_role]]} =
      on_separate_connection(fn -> Repo.query!("SELECT quote_ident(current_user)") end)

    triggers =
      for {site, operation, table} <- [
            {"dedupe", "INSERT", "outbox_dedupe_keys"},
            {"cursor", "INSERT", "outbox_stream_cursors"},
            {"event", "INSERT", "outbox_events"},
            {"job", "INSERT", "oban_jobs"},
            {"binding", "UPDATE", "oban_jobs"}
          ] do
        """
        CREATE TRIGGER tick98_#{site} BEFORE #{operation} ON public.#{table}
        FOR EACH ROW EXECUTE FUNCTION tick98_faults.fail_write('#{site}')
        """
      end

    as_owner(
      [
        "CREATE SCHEMA tick98_faults",
        "GRANT USAGE ON SCHEMA tick98_faults TO #{runtime_role}",
        "CREATE TABLE tick98_faults.producer_rows (org_id uuid NOT NULL)",
        "GRANT SELECT, INSERT, DELETE ON tick98_faults.producer_rows TO #{runtime_role}",
        """
        CREATE FUNCTION tick98_faults.fail(site text) RETURNS void LANGUAGE plpgsql AS $$
        BEGIN
          IF current_setting('tick98.site', true) = site THEN
            RAISE EXCEPTION 'tick98-marker at %', site
              USING ERRCODE = current_setting('tick98.code');
          END IF;
        END;
        $$
        """,
        """
        CREATE FUNCTION tick98_faults.fail_write() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          PERFORM tick98_faults.fail(TG_ARGV[0]);
          RETURN NEW;
        END;
        $$
        """,
        # These shadow the built-ins only for a session that puts this schema first.
        """
        CREATE FUNCTION tick98_faults.pg_try_advisory_xact_lock(key bigint) RETURNS boolean
        LANGUAGE plpgsql AS $$
        BEGIN
          PERFORM tick98_faults.fail('lock');
          RETURN pg_catalog.pg_try_advisory_xact_lock(key);
        END;
        $$
        """,
        """
        CREATE FUNCTION tick98_faults.pg_notify(channel text, payload text) RETURNS void
        LANGUAGE plpgsql AS $$
        BEGIN
          PERFORM tick98_faults.fail('notify');
          PERFORM pg_catalog.pg_notify(channel, payload);
        END;
        $$
        """
      ] ++ triggers
    )
  end

  defp remove_fault_points, do: as_owner(["DROP SCHEMA tick98_faults CASCADE"])

  # One transaction, so a failed statement leaves none of the others behind.
  defp as_owner(statements) do
    {:ok, {:ok, :ok}, _} =
      Migrator.with_repo(Ticketing.MigrationRepo, fn repo ->
        repo.transaction(fn ->
          Enum.each(statements, &SQL.query!(repo, &1, [], log: false))
        end)
      end)
  end

  defp fault_point_oids do
    on_separate_connection(fn ->
      Repo.query!("""
      SELECT 'schema', oid FROM pg_namespace WHERE nspname = 'tick98_faults'
      UNION ALL
      SELECT 'relation', oid FROM pg_class WHERE relnamespace = 'tick98_faults'::regnamespace
      UNION ALL
      SELECT 'function', oid FROM pg_proc WHERE pronamespace = 'tick98_faults'::regnamespace
      UNION ALL
      SELECT 'trigger', oid FROM pg_trigger WHERE tgname LIKE 'tick98\\_%'
      ORDER BY 1, 2
      """).rows
    end)
  end

  defp with_fault(site, code, fun) do
    unboxed_unless_checked_out(fn ->
      with_settings([{"tick98.code", code}, {"tick98.site", site}], fun)
    end)
  end

  defp with_settings(settings, fun) do
    unboxed_unless_checked_out(fn ->
      for {name, value} <- settings do
        Repo.query!("SELECT set_config($1, $2, false)", [name, value])
      end

      try do
        fun.()
      after
        # A lost connection has no session left to reset.
        for {name, _value} <- settings, do: Repo.query("RESET #{name}")
      end
    end)
  end

  defp unboxed_unless_checked_out(fun) do
    if Process.get({__MODULE__, :unboxed}) do
      fun.()
    else
      Process.put({__MODULE__, :unboxed}, true)

      try do
        unboxed(fun)
      after
        Process.delete({__MODULE__, :unboxed})
      end
    end
  end

  defp seed(input) do
    assert {:ok, _event} = unboxed(fn -> attempt(:nested, input) end)
    seeded = snapshot(input)
    assert {{[[_], [_], [_]], [_]}, 1} = seeded
    seeded
  end

  defp snapshot(input) do
    on_separate_connection(fn ->
      %{rows: [[producers]]} =
        Repo.query!(
          "SELECT count(*) FROM tick98_faults.producer_rows WHERE org_id = $1::text::uuid",
          [input.org]
        )

      {persisted_effects(input), producers}
    end)
  end

  defp attempt(:standalone, input), do: enqueue(input)

  defp attempt(:nested, input) do
    produce(input, fn ->
      assert {:ok, event} = enqueue(input)
      event
    end)
  end

  defp produce(input, fun) do
    Outbox.with_enqueue_errors(fn ->
      Ash.transact(
        OutboxEvent,
        fn ->
          insert_producer(input)
          fun.()
        end,
        tenant: input.org
      )
    end)
  end

  defp insert_producer(input) do
    Repo.query!("INSERT INTO tick98_faults.producer_rows VALUES ($1::text::uuid)", [input.org])
  end

  defp tagged(reason), do: UnknownError.exception(error: {:outbox_producer, reason})
  defp other(input), do: Map.put(input.payload, "version", "other")
  defp flatten({:ok, {:ok, value}}), do: {:ok, value}
  defp flatten(result), do: result

  # Holds the input's stream cursor in another session until told to finish.
  defp hold_cursor(input, finish) do
    owner = self()
    {:ok, digests} = EventDescriptor.digests(input.descriptor, input.context, input.payload)

    hold = fn ->
      TenantContext.put_current_org!(input.org)
      assert {:ok, _} = Outbox.allocate_sequence(digests.ordering_key_sha256, options(input))
      send(owner, {:cursor_held, self()})
      await_finish()
      finish.()
    end

    peer = Task.async(fn -> unboxed(fn -> Repo.transaction(hold) end) end)
    pid = peer.pid
    assert_receive {:cursor_held, ^pid}, 3_000
    peer
  end

  defp await_finish do
    receive do
      {:finish_after_blocking, backend} -> await_blocked(backend)
      :finish -> :ok
    end
  end

  defp release(peer) do
    send(peer.pid, :finish)
    assert {:error, :released} = Task.await(peer)
  end

  defp await_blocked(backend, attempts \\ 500)
  defp await_blocked(_backend, 0), do: flunk("the enqueue never waited for a lock")

  defp await_blocked(backend, attempts) do
    query = "SELECT cardinality(pg_blocking_pids($1)) > 0, pg_sleep(0.01)"
    %{rows: [[blocked?, _]]} = Repo.query!(query, [backend])
    unless blocked?, do: await_blocked(backend, attempts - 1)
  end

  # Blocks the cursor write on a peer until the server's own timeout ends it.
  defp assert_blocked_enqueue(input, setting, code, expected) do
    observe_queries()
    peer = hold_cursor(input.next, fn -> Repo.rollback(:released) end)

    {result, _log} =
      with_log(fn ->
        with_settings([{setting, "1000ms"}], fn -> attempt(:nested, input.next) end)
      end)

    release(peer)
    assert result == expected
    assert_received {:query_error, _pid, ^code, query}
    assert query =~ "outbox_stream_cursors"
    assert snapshot(input) == input.seeded
  end

  defp observe_queries(observer \\ &__MODULE__.observe_error/4) do
    handler = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(handler, @query_event, observer, self())
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  def observe_error(_, _, %{result: {:error, error}, query: query}, owner) do
    code =
      case error do
        %Postgrex.Error{postgres: %{code: code}} -> code
        %DBConnection.ConnectionError{} -> :connection
        _other -> :other
      end

    send(owner, {:query_error, self(), code, query})
  end

  def observe_error(_, _, _, _), do: :ok

  def observe_statement(_, _, %{query: query}, owner), do: send(owner, {:statement, query})

  def observe_writes(_, _, %{query: query}, owner) do
    if query =~ ~r/(INSERT INTO|UPDATE) "?(public"\.")?(outbox|oban)/,
      do: send(owner, :outbox_write)
  end

  defp received_statements do
    receive do
      {:statement, query} -> [query | received_statements()]
    after
      0 -> []
    end
  end

  defp received_error_codes do
    receive do
      {:query_error, _pid, code, _query} -> [code | received_error_codes()]
    after
      0 -> []
    end
  end

  defp handler_attached? do
    Enum.any?(:telemetry.list_handlers(@query_event), &(&1.id == @evidence_handler))
  end

  defp assert_no_scope, do: assert(Process.get(@scope_key) == nil)

  # A TCP proxy for one Repo connection. It can cut the connection, or let the server
  # commit and then discard the reply. Neither leaves a typed server error behind.
  defp start_proxy do
    owner = self()
    config = Repo.config()
    upstream = {String.to_charlist(config[:hostname]), config[:port]}
    pid = start_supervised!({Task, fn -> run_proxy(owner, upstream) end})
    assert_receive {:proxy_port, ^pid, port}, 3_000
    %{pid: pid, port: port}
  end

  defp run_proxy(owner, {host, port}) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, local_port} = :inet.port(listener)
    send(owner, {:proxy_port, self(), local_port})
    {:ok, client} = :gen_tcp.accept(listener)
    # One connection only, so a reconnect cannot hide a retry.
    :ok = :gen_tcp.close(listener)
    {:ok, server} = :gen_tcp.connect(host, port, [:binary, active: true])
    :ok = :inet.setopts(client, active: true)
    forward(owner, client, server)
  end

  defp forward(owner, client, server) do
    receive do
      {:tcp, ^client, data} ->
        :ok = :gen_tcp.send(server, data)
        forward(owner, client, server)

      {:tcp, ^server, data} ->
        :ok = :gen_tcp.send(client, data)
        forward(owner, client, server)

      {:proxy, from, :cut} ->
        :gen_tcp.close(client)
        :gen_tcp.close(server)
        send(from, {:proxy_done, self()})

      {:proxy, from, :drop_commit_reply} ->
        send(from, {:proxy_done, self()})
        drop_commit_reply(owner, client, server, "")

      {:tcp_closed, _socket} ->
        :ok
    end
  end

  defp drop_commit_reply(owner, client, server, reply) do
    receive do
      {:tcp, ^client, data} ->
        :ok = :gen_tcp.send(server, data)
        drop_commit_reply(owner, client, server, reply)

      {:tcp, ^server, data} ->
        reply = reply <> data

        if reply =~ "COMMIT" do
          send(owner, {:dropped_commit_reply, reply})
          :gen_tcp.close(client)
          :gen_tcp.close(server)
        else
          drop_commit_reply(owner, client, server, reply)
        end
    end
  end

  defp proxy_call(%{pid: pid}, request) do
    send(pid, {:proxy, self(), request})
    assert_receive {:proxy_done, ^pid}, 3_000
  end

  defp through_proxy(proxy, fun) do
    repo =
      start_supervised!(
        {Repo,
         name: nil,
         hostname: "127.0.0.1",
         port: proxy.port,
         pool: DBConnection.ConnectionPool,
         pool_size: 1}
      )

    previous = Repo.put_dynamic_repo(repo)

    try do
      fun.()
    after
      Repo.put_dynamic_repo(previous)
      stop_supervised!(Repo)
    end
  end

  defp collision_input(input, org),
    do: %{input | org: org, context: %{input.context | "org_id" => org}}

  defp seed_existing_enqueue(loser) do
    on_separate_connection(fn ->
      assert counts(loser) == [0, 0, 0, 0]
      payload = Map.new(loser.payload, fn {field, _} -> {field, "existing"} end)
      assert {:ok, _} = enqueue(%{loser | payload: payload})
      persisted_effects(loser)
    end)
  end

  defp persisted_effects(input) do
    in_org(input.org, fn ->
      %{rows: [snapshot]} =
        Repo.query!("""
        SELECT (SELECT jsonb_agg(to_jsonb(d) ORDER BY event_type, dedupe_key_sha256) FROM outbox_dedupe_keys AS d),
               (SELECT jsonb_agg(to_jsonb(c) ORDER BY ordering_key_sha256) FROM outbox_stream_cursors AS c),
               (SELECT jsonb_agg(to_jsonb(e) ORDER BY outbox_event_id) FROM outbox_events AS e)
        """)

      {snapshot, jobs(input)}
    end)
  end

  defp contend(input, event_id, role, session) do
    owner = self()

    Task.async(fn ->
      unboxed(fn ->
        Process.put({Outbox, :fixture_event_id}, event_id)
        Process.put({__MODULE__, :contender}, role)
        :trace.process(session, self(), true, [:call, :arity])

        await_enqueue_start(role)

        backend = backend_pid()
        result = enqueue(input)
        send(owner, {:enqueue_returned, role, backend, result})
        receive do: (:release_checkout -> :ok)
      end)
    end)
  end

  defp await_enqueue_start(:loser), do: receive(do: (:begin_enqueue -> :ok))
  defp await_enqueue_start(:winner), do: :ok

  defp backend_pid do
    %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
    pid
  end

  defp assert_collision_overlap(loser, expected_key, org, event_id) do
    assert_receive {:advisory_lock, :winner, winner_key, true}, 3_000
    assert winner_key == expected_key
    send(loser, :begin_enqueue)

    assert_receive {:advisory_lock, :loser, loser_key, locked?}, 3_000
    assert loser_key == expected_key
    refute locked?

    assert_receive {:trace, ^loser, :return_from, {Basic, :insert_job, 3},
                    {:ok, %Job{id: nil, conflict?: true, args: args}}},
                   3_000

    assert args.primary_key == %{org_id: org, outbox_event_id: event_id}
    refute_received {:enqueue_returned, :winner, _, _}
  end

  def observe_lock(
        _,
        _,
        %{
          query: "SELECT pg_try_advisory_xact_lock($1)",
          params: [key],
          result: {:ok, %{rows: [[locked]]}}
        },
        owner
      ) do
    if role = Process.get({__MODULE__, :contender}) do
      send(owner, {:advisory_lock, role, key, locked})
      if role == :winner and locked, do: receive(do: (:finish_insert -> :ok))
    end
  end

  def observe_lock(_, _, _, _), do: :ok

  defp enqueue(input, opts \\ nil) do
    Outbox.enqueue(input.descriptor, input.context, input.payload, opts || options(input))
  end

  defp options(input), do: [tenant: input.org, actor: %{org_id: input.org}]

  defp assert_failed_enqueue(input) do
    assert {:error, :ERR_INTERNAL} = enqueue(input)
    assert counts(input) == [0, 0, 0, 0]
  end

  defp counts(input) do
    in_org(input.org, fn ->
      %{rows: [counts]} =
        Repo.query!("""
        SELECT (SELECT count(*) FROM outbox_dedupe_keys),
               (SELECT count(*) FROM outbox_stream_cursors),
               (SELECT count(*) FROM outbox_events)
        """)

      counts ++ [length(jobs(input))]
    end)
  end

  defp jobs(input) do
    query = from(job in Job, where: fragment("?->>'tenant' = ?", job.args, ^input.org))
    Repo.all(query, prefix: input.prefix)
  end

  defp expected_args(event) do
    %{
      "tenant" => event.org_id,
      "primary_key" => %{"org_id" => event.org_id, "outbox_event_id" => event.outbox_event_id},
      "metadata" => %{},
      "action_arguments" => %{
        "ticketing_payload" => %{
          "version" => 1,
          "args" => %{"org_id" => event.org_id, "outbox_event_id" => event.outbox_event_id}
        }
      }
    }
  end

  defp assert_binding(job, event) do
    assert %{"request_binding" => binding} = job.meta
    assert %{"key_id" => id, "request_id" => request_id, "signature" => encoded} = binding
    assert request_id == event.request_id
    assert {:ok, signature} = Base.url_decode64(encoded, padding: false)
    assert %{Oban => %{verify: keyset}} = Application.fetch_env!(:ticketing, QueueEngine)
    assert JobKeyring.verify(keyset, binding_input(job.id, request_id, job.queue), id, signature)

    refute JobKeyring.verify(
             keyset,
             binding_input(job.id + 1, request_id, job.queue),
             id,
             signature
           )
  end

  defp binding_input(id, request_id, queue) do
    :erlang.term_to_binary(
      {:ticketing_outbox_request_v1, Oban.config().prefix, queue, id, request_id}
    )
  end

  defp separately_claimable_jobs(org) do
    on_separate_connection(fn -> claim_jobs_then_rollback(org) end)
  end

  defp claim_jobs_then_rollback(org) do
    conf = Oban.config()
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 10)

    assert {:error, ids} =
             Repo.transaction(fn ->
               assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
               ids = for job <- jobs, job.args["tenant"] == org, do: job.id
               Repo.rollback(ids)
             end)

    ids
  end

  defp fault_queue(operation, body) do
    Repo.query!("""
    CREATE FUNCTION pg_temp.interfere_with_outbox_job() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      #{body}
    END;
    $$
    """)

    Repo.query!("""
    CREATE TRIGGER interfere_with_outbox_job BEFORE #{operation} ON pg_temp.oban_jobs
    FOR EACH ROW EXECUTE FUNCTION pg_temp.interfere_with_outbox_job()
    """)
  end

  defp reject_signing_attempts do
    owner = self()

    install_signer(fn _input ->
      send(owner, :unexpected_signing)
      :error
    end)
  end

  defp install_signer(signer) do
    original = Application.fetch_env!(:ticketing, :outbox_job_signing)
    Application.put_env(:ticketing, :outbox_job_signing, %{Oban => signer})
    on_exit(fn -> Application.put_env(:ticketing, :outbox_job_signing, original) end)
  end

  defp update_capabilities(update) do
    original = Application.fetch_env!(:ticketing, QueueEngine)
    Application.put_env(:ticketing, QueueEngine, Map.update!(original, Oban, update))
    on_exit(fn -> Application.put_env(:ticketing, QueueEngine, original) end)
  end

  defp install_metadata_reader(reader) do
    trigger = AshOban.Info.oban_trigger(OutboxEvent, :deliver_event)
    install_trigger(%{trigger | read_metadata: reader})
  end

  defp on_separate_connection(fun) do
    Task.async(fn -> unboxed(fun) end) |> Task.await()
  end

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp in_org(org, fun) do
    if Repo.in_transaction?() do
      fun.()
    else
      assert {:ok, result} =
               Repo.transaction(fn ->
                 TenantContext.put_current_org!(org)
                 fun.()
               end)

      result
    end
  end

  defp cleanup(org) do
    unboxed(fn ->
      in_org(org, fn ->
        Repo.query!("DELETE FROM oban_jobs WHERE args->>'tenant' = $1", [org])
        Repo.query!("DELETE FROM outbox_events")
        Repo.query!("DELETE FROM outbox_dedupe_keys")
        Repo.query!("DELETE FROM outbox_stream_cursors")

        Repo.query!("DELETE FROM tick98_faults.producer_rows WHERE org_id = $1::text::uuid", [org])
      end)
    end)
  end

  defp install_trigger(trigger) do
    Application.put_env(:ticketing, :outbox_enqueue_trigger, trigger)
    on_exit(fn -> Application.delete_env(:ticketing, :outbox_enqueue_trigger) end)
  end
end

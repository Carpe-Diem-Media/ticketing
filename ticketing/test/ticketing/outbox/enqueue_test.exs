defmodule Ticketing.Outbox.EnqueueTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Engine, Job}
  alias Oban.Engines.Basic
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{EnqueueFixture, JobKeyring, OutboxEvent}
  alias Ticketing.Outbox.Jobs.DeliverEventWorker
  alias Ticketing.Outbox.SanitizingObanEngine, as: QueueEngine
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @unique [period: :infinity, states: :incomplete, fields: [:args, :queue, :worker]]

  setup tags do
    unless tags[:committed], do: :ok = Sandbox.checkout(Repo)

    prefix = if tags[:temp_queue], do: "pg_temp", else: "public"
    config = Application.fetch_env!(:ticketing, Oban)
    options = Keyword.merge(config, prefix: prefix, peer: false, stager: false)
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
                 Ash.transact(
                   OutboxEvent,
                   fn ->
                     assert {:ok, event} = enqueue(input)
                     assert counts(input) == [1, 1, 1, 1]
                     assert [] = separately_claimable_jobs(input.org)
                     event
                   end,
                   tenant: input.org
                 )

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
             Ash.transact(
               OutboxEvent,
               fn ->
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
               end,
               tenant: input.org
             )
  end

  test "a producer rollback after the job insert removes all four effects", input do
    assert {:error, _rollback} =
             Ash.transact(
               OutboxEvent,
               fn ->
                 assert {:ok, event} = enqueue(input)
                 assert counts(input) == [1, 1, 1, 1]
                 assert [job] = jobs(input)
                 assert_binding(job, event)
                 {:error, :forced_rollback}
               end,
               tenant: input.org
             )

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
      end)
    end)
  end

  defp install_trigger(trigger) do
    Application.put_env(:ticketing, :outbox_enqueue_trigger, trigger)
    on_exit(fn -> Application.delete_env(:ticketing, :outbox_enqueue_trigger) end)
  end
end

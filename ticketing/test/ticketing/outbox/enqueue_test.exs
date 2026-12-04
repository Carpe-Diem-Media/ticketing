defmodule Ticketing.Outbox.EnqueueTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Engine, Job}
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{EventDescriptor, GeneratedEnqueueFixture, JobKeyring, OutboxEvent}
  alias Ticketing.Outbox.SanitizingObanEngine, as: QueueEngine
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  setup tags do
    unless tags[:committed], do: :ok = Sandbox.checkout(Repo)

    prefix = if tags[:temp_queue], do: "pg_temp", else: "public"
    config = Application.fetch_env!(:ticketing, Oban)
    options = Keyword.merge(config, prefix: prefix, peer: false, stager: false)
    start_supervised!({Oban, options})
    install_trigger(GeneratedEnqueueFixture.trigger())

    if tags[:temp_queue] do
      Repo.query!("CREATE TEMP TABLE oban_jobs (LIKE public.oban_jobs INCLUDING ALL)")
    end

    org = Ash.UUIDv7.generate()

    contents =
      File.read!(
        Application.app_dir(:ticketing, "priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json")
      )

    registry = Jason.decode!(contents)
    type = "ticketing.event.published.v1"
    entry = registry["event_types"][type]

    {:ok, descriptor} =
      EventDescriptor.register(
        %{
          event_type: type,
          registry_source: entry["schema_governance"]["source"],
          topic: entry["topic"],
          required_data_keys: entry["required_data_keys"],
          dedupe_key_fields: entry["idempotency"]["dedupe_key"],
          dedupe_window_seconds: entry["idempotency"]["dedupe_window_days"] * 86_400,
          ordering_key_fields: entry["ordering"]["key"] || entry["ordering"]["ordering_key"],
          ordering_mode: :monotonic
        },
        registry
      )

    context = %{
      "org_id" => org,
      "trace_id" => Ash.UUIDv7.generate(),
      "request_id" => Ash.UUIDv7.generate(),
      "registry_version_sha" => :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower),
      "source" => "/test/outbox",
      "event_time_utc" => DateTime.utc_now()
    }

    payload = Map.new(descriptor.required_data_keys, &{&1, "fixture"})

    %{org: org, descriptor: descriptor, context: context, payload: payload, prefix: prefix}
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
      assert job.worker == inspect(GeneratedEnqueueFixture.Worker)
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
              worker: inspect(GeneratedEnqueueFixture.Worker),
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
    install_trigger(%{GeneratedEnqueueFixture.trigger() | read_metadata: reader})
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

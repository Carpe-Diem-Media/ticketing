defmodule Ticketing.Outbox.DeliveryClaimTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.Queues.Executor
  alias Ticketing.Outbox
  alias Ticketing.Outbox.EnqueueFixture
  alias Ticketing.Outbox.OutboxEvent
  alias Ticketing.Outbox.OutboxStreamCursor
  alias Ticketing.Outbox.SanitizingObanEngine
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @digest String.duplicate("a", 64)
  @private %{private: %{outbox_interaction?: true}}
  @worker %{private: %{outbox_interaction?: true, ash_oban?: true}}

  setup tags do
    if tags[:conflict] do
      {state, sqlstate} = tags.conflict
      input = EnqueueFixture.input()
      inject_conflict(input.org, state, sqlstate)
      Ticketing.DataCase.setup_sandbox(tags)
      {:ok, input: input}
    else
      unless tags[:unboxed], do: Ticketing.DataCase.setup_sandbox(tags)
      :ok
    end
  end

  defmodule EffectDomain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource Ticketing.Outbox.DeliveryClaimTest.Effect
    end
  end

  defmodule Effect do
    use Ash.Resource,
      domain: Ticketing.Outbox.DeliveryClaimTest.EffectDomain,
      data_layer: AshPostgres.DataLayer,
      authorizers: [Ash.Policy.Authorizer]

    postgres do
      table "delivery_claim_test_effects"
      repo Ticketing.Repo
    end

    actions do
      create :record do
        accept [:event_id]
        upsert? true
        upsert_fields []
      end
    end

    policies do
      policy action(:record) do
        authorize_if AshOban.Checks.AshObanInteraction
      end
    end

    multitenancy do
      strategy :attribute
      attribute :org_id
    end

    attributes do
      attribute :org_id, :uuid_v7, primary_key?: true, allow_nil?: false
      attribute :event_id, :uuid_v7, primary_key?: true, allow_nil?: false
    end
  end

  defmodule Handler do
    def deliver(event, opts) do
      case Ash.create(
             Effect,
             %{event_id: event.outbox_event_id},
             Keyword.put(opts, :action, :record)
           ) do
        {:ok, _effect} -> Process.get({__MODULE__, :result}, :ok)
        {:error, _} = error -> error
      end
    end
  end

  test "implicit event read denies access without worker context" do
    {event, _job, _conf} = delivery_fixture()

    opts = [tenant: event.org_id, authorize?: true]

    assert {:ok, {:ok, []}} =
             in_org(event.org_id, fn ->
               assert {:ok, [visible]} =
                        Ash.read(OutboxEvent, Keyword.put(opts, :context, @worker))

               assert visible.outbox_event_id == event.outbox_event_id
               refute Ash.Resource.selected?(visible, :data)

               # Ash filters unauthorized reads, so the same visible row must disappear.
               Ash.read(OutboxEvent, opts)
             end)
  end

  test "the fetched worker refuses a payload without its organization" do
    {_event, job, conf} = delivery_fixture()
    {_, args} = pop_in(job.args, ["action_arguments", "ticketing_payload", "args", "org_id"])

    assert %Executor{state: :cancelled, result: {:cancel, :invalid_delivery_identity}} =
             execute(conf, %{job | args: args})

    assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")
  end

  test "the fetched worker commits the effect, delivered event and contiguous cursor" do
    {event, job, conf} = delivery_fixture()
    org = event.org_id

    assert %Executor{state: :success} =
             execute(conf, job)

    # The same fetched execution must not invoke the handler again.
    Process.put({Handler, :result}, {:error, :retryable})
    assert %Executor{state: :success} = execute(conf, job)

    assert %{rows: [["delivered", 1, true, 120]]} =
             Repo.query!(
               """
               SELECT state, claim_generation, claim_execution_token::text = $1::text,
                      extract(epoch from lease_expires_at_utc - claimed_at_utc)::int
               FROM outbox_events WHERE outbox_event_id::text = $2::text
               """,
               [job.meta["execution_token"], event.outbox_event_id]
             )

    assert %{rows: [[1]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")

    assert %{rows: [[1]]} =
             Repo.query!(
               "SELECT last_delivered_sequence FROM outbox_stream_cursors WHERE org_id::text = $1::text",
               [org]
             )
  end

  test "delivery arms the database backstop before locking cursor then event" do
    {_event, job, conf} = delivery_fixture()
    assert %{rows: [["0"]]} = Repo.query!("SHOW transaction_timeout")

    handler_id = {__MODULE__, make_ref()}

    assert :ok =
             :telemetry.attach(
               handler_id,
               [:ticketing, :repo, :query],
               &__MODULE__.observe_lock_query/4,
               self()
             )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert %{state: :success} = execute(conf, job)

    for expected <- [:event, :backstop, :cursor, :event] do
      assert_received {:delivery_lock, observed}
      assert observed == expected
    end

    refute_received {:delivery_lock, _}
  end

  def observe_lock_query(_name, _measurements, %{query: query}, owner)
      when self() == owner and is_binary(query) do
    cond do
      query == "SET LOCAL transaction_timeout = '1500ms'" ->
        send(owner, {:delivery_lock, :backstop})

      String.contains?(query, "FOR UPDATE") ->
        target = if String.contains?(query, "outbox_stream_cursors"), do: :cursor, else: :event
        send(owner, {:delivery_lock, target})

      true ->
        :ok
    end
  end

  def observe_lock_query(_name, _measurements, _metadata, _owner), do: :ok

  test "retryable handler failure rolls back its effect and releases the live lease" do
    {event, job, conf} = delivery_fixture()
    Process.put({Handler, :result}, {:error, :retryable})

    assert %Executor{state: :failure} =
             execute(conf, job)

    assert %{rows: [["pending", 1, nil, true]]} =
             Repo.query!(
               """
               SELECT state, claim_generation, lease_expires_at_utc,
                      retry_not_before_utc >= retry_released_at_utc + interval '15 seconds'
               FROM outbox_events WHERE outbox_event_id::text = $1::text
               """,
               [event.outbox_event_id]
             )

    assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")

    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT last_delivered_sequence FROM outbox_stream_cursors WHERE org_id::text = $1::text",
               [event.org_id]
             )

    # TICK-78 wires the actual retry acknowledgement to governed evidence.
    # Stage this same job to verify the next qualified fetch may dispatch.
    assert %{num_rows: 1} =
             Repo.query!(
               "UPDATE oban_jobs SET state = 'available', scheduled_at = now() WHERE id = $1",
               [job.id]
             )

    Process.delete({Handler, :result})
    retry = fetch_delivery(conf, event.org_id)
    assert retry.id == job.id
    assert retry.attempt == job.attempt + 1
    assert %{state: :success} = execute(conf, retry)

    assert %{rows: [["delivered", 2, true]]} =
             Repo.query!(
               "SELECT state, claim_generation, claim_execution_token::text = $1::text FROM outbox_events WHERE outbox_event_id::text = $2::text",
               [retry.meta["execution_token"], event.outbox_event_id]
             )

    assert %{rows: [[1]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")
  end

  test "post-claim snooze is rejected and a stale fence cannot write or advance the cursor" do
    {event, job, conf} = delivery_fixture()
    Process.put({Handler, :result}, {:snooze, 30})

    assert %Executor{state: :failure} =
             execute(conf, job)

    org = event.org_id

    for fence <- [
          %{generation: 1, token: Ash.UUIDv7.generate()},
          %{generation: 0, token: job.meta["execution_token"]},
          %{generation: 1, token: nil}
        ],
        action <- [:deliver_claim, :release_claim] do
      args = if action == :release_claim, do: Map.put(fence, :retry_delay, 15), else: fence

      assert {:ok, {:error, %Ash.Error.Invalid{}}} =
               in_org(org, fn ->
                 Ash.update(event, args, action: action, tenant: org, context: @worker)
               end)
    end

    assert %{rows: [["claimed", 1]]} =
             Repo.query!(
               "SELECT state, claim_generation FROM outbox_events WHERE outbox_event_id::text = $1::text",
               [event.outbox_event_id]
             )

    assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")

    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT last_delivered_sequence FROM outbox_stream_cursors WHERE org_id::text = $1::text",
               [org]
             )
  end

  test "a snoozed refetch with the same tuple uses the fresh execution token" do
    {event, original, conf} = delivery_fixture()

    assert :ok = Oban.Engine.snooze_job(conf, original, 30)

    assert %{num_rows: 1} =
             Repo.query!(
               "UPDATE oban_jobs SET state = 'available', scheduled_at = now() WHERE id = $1 AND state = 'scheduled'",
               [original.id]
             )

    refetched = fetch_delivery(conf, event.org_id)
    assert refetched.id == original.id
    assert refetched.attempt == original.attempt
    refute refetched.meta["execution_token"] == original.meta["execution_token"]

    # Equal timestamps are allowed across node clocks. The timestamp is diagnostic.
    refetched = %{refetched | attempted_at: original.attempted_at}
    assert :ok = Oban.Engine.complete_job(conf, original)
    assert Repo.get!(Oban.Job, original.id).state == "executing"

    Process.put({Handler, :result}, {:snooze, 30})

    assert %Executor{state: :failure} =
             execute(conf, refetched)

    assert %{rows: [["claimed", true]]} =
             Repo.query!(
               "SELECT state, claim_execution_token::text = $1::text FROM outbox_events WHERE outbox_event_id::text = $2::text",
               [refetched.meta["execution_token"], event.outbox_event_id]
             )

    assert {:ok, {:error, %Ash.Error.Invalid{}}} =
             in_org(event.org_id, fn ->
               Ash.update(event, %{generation: 1, token: original.meta["execution_token"]},
                 action: :deliver_claim,
                 tenant: event.org_id,
                 context: @worker
               )
             end)
  end

  for {fault, mutation} <- [
        serialization:
          "RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'private-conflict-marker';",
        expiry: """
        UPDATE outbox_events SET lease_expires_at_utc = clock_timestamp() - interval '1 second'
        WHERE org_id = NEW.org_id AND outbox_event_id = NEW.event_id;
        """,
        stale_cursor: """
        UPDATE outbox_stream_cursors SET last_delivered_sequence = 1
        WHERE org_id = NEW.org_id;
        """
      ] do
    test "#{fault} during the effect aborts delivery and cursor advance" do
      {event, job, conf} = delivery_fixture()

      # Inject the fault after the real Ash effect writes, on the same backend.
      Repo.query!("""
      CREATE FUNCTION pg_temp.inject_delivery_fault() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        #{unquote(mutation)}
        RETURN NEW;
      END;
      $$
      """)

      Repo.query!("""
      CREATE TRIGGER inject_delivery_fault
      AFTER INSERT ON delivery_claim_test_effects
      FOR EACH ROW EXECUTE FUNCTION pg_temp.inject_delivery_fault()
      """)

      assert %{state: :failure} = result = execute(conf, job)
      if unquote(fault) == :serialization, do: assert_conflict(result)
      assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")

      assert %{rows: [[0]]} =
               Repo.query!("SELECT last_delivered_sequence FROM outbox_stream_cursors")

      assert %{rows: [["claimed", nil, 120]]} =
               Repo.query!(
                 """
                 SELECT state, delivered_at_utc,
                        extract(epoch from lease_expires_at_utc - claimed_at_utc)::int
                 FROM outbox_events WHERE outbox_event_id::text = $1::text
                 """,
                 [event.outbox_event_id]
               )
    end
  end

  test "a blocked successor snoozes while another stream can deliver" do
    {head, first_job, conf} = delivery_fixture()
    input = EnqueueFixture.input()

    context =
      Map.merge(input.context, %{
        "org_id" => head.org_id,
        "source" => "/test/outbox/delivery-claim"
      })

    actor = %{org_id: head.org_id}

    assert {:ok, successor} =
             Outbox.enqueue(input.descriptor, context, Map.put(input.payload, "version", "next"),
               tenant: head.org_id,
               actor: actor
             )

    independent_payload = Map.put(input.payload, "event_id", "independent")

    assert {:ok, other_head} =
             Outbox.enqueue(
               input.descriptor,
               %{context | "request_id" => Ash.UUIDv7.generate()},
               independent_payload,
               tenant: head.org_id,
               actor: actor
             )

    assert successor.ordering_sequence == 2
    assert other_head.ordering_sequence == 1

    assert {:ok, meta} = Oban.Engine.init(conf, queue: "integrations", limit: 10)
    assert {:ok, {_, jobs}} = Oban.Engine.fetch_jobs(conf, meta, %{})
    jobs_by_event = Map.new(jobs, &{&1.args["primary_key"]["outbox_event_id"], &1})

    assert %{result: {:snooze, 30}} =
             execute(conf, Map.fetch!(jobs_by_event, successor.outbox_event_id))

    assert %{state: :success} =
             execute(conf, Map.fetch!(jobs_by_event, other_head.outbox_event_id))

    assert %{state: :success} = execute(conf, first_job)

    assert %{state: :success} =
             execute(conf, Map.fetch!(jobs_by_event, successor.outbox_event_id))

    assert %{rows: [[1], [2]]} =
             Repo.query!("SELECT last_delivered_sequence FROM outbox_stream_cursors ORDER BY 1")
  end

  @tag :unboxed
  test "equal diagnostic tuples race for exactly one durable claim" do
    config = Application.fetch_env!(:ticketing, Oban)
    start_supervised!({Oban, Keyword.merge(config, peer: false, stager: false)})
    input = EnqueueFixture.input()

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        in_org(input.org, fn ->
          Repo.delete_all(
            from job in Oban.Job, where: fragment("?->>'tenant' = ?", job.args, ^input.org)
          )

          Repo.query!("DELETE FROM outbox_events")
          Repo.query!("DELETE FROM outbox_dedupe_keys")
          Repo.query!("DELETE FROM outbox_stream_cursors")
        end)
      end)
    end)

    {event, job, competitor} =
      Sandbox.unboxed_run(Repo, fn ->
        context = Map.put(input.context, "source", "/test/outbox/delivery-claim")

        assert {:ok, event} =
                 Outbox.enqueue(input.descriptor, context, input.payload,
                   tenant: input.org,
                   actor: %{org_id: input.org}
                 )

        job = fetch_delivery(Oban.config(), input.org)

        # Reset the queue row directly. A snooze would close the first admission.
        assert {1, _} =
                 Repo.update_all(from(row in Oban.Job, where: row.id == ^job.id),
                   set: [state: "available", attempt: job.attempt - 1]
                 )

        {event, job, fetch_delivery(Oban.config(), input.org)}
      end)

    # Equal timestamps are allowed across node clocks. The timestamp is diagnostic.
    competitor = %{competitor | attempted_at: job.attempted_at}
    # The executor sets the same configuration before it runs a job.
    contestants = Enum.map([job, competitor], &%{&1 | conf: Oban.config()})

    assert [{:ok, original}, {:ok, refetched}] =
             Enum.map(contestants, &OutboxEvent.claim_execution/1)

    assert Map.delete(original, :token) == Map.delete(refetched, :token)
    refute original.token == refetched.token
    refute job.meta.ack_deadline == competitor.meta.ack_deadline

    for contestant <- contestants,
        do: assert({:ok, _refs} = SanitizingObanEngine.delivery_identity(contestant))

    parent = self()

    tasks =
      for execution <- contestants do
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            # The rejected result rolls back the effect and retains the claim.
            Process.put({Handler, :result}, {:snooze, 30})
            create_effects_table()
            send(parent, {:ready, self()})

            receive do
              :claim -> :ok
            after
              5_000 -> flunk("claim barrier was not released")
            end

            result = execute(Oban.config(), execution)

            # Only the worker that won this fetch's own admission may continue it.
            # An unadmitted contestant would also snooze.
            assert :ok = SanitizingObanEngine.admit_delivery(execution)
            Repo.query!("DROP TABLE pg_temp.delivery_claim_test_effects")
            {execution.meta["execution_token"], result}
          end)
        end)
      end

    for task <- tasks do
      pid = task.pid
      assert_receive {:ready, ^pid}, 5_000
    end

    Enum.each(tasks, &send(&1.pid, :claim))
    results = Task.await_many(tasks, 5_000)
    assert [{winner, _}] = Enum.filter(results, fn {_, result} -> result.state == :failure end)

    assert [{loser, _}] =
             Enum.filter(results, fn {_, result} -> result.result == {:snooze, 30} end)

    refute winner == loser

    Sandbox.unboxed_run(Repo, fn ->
      assert {:ok, %{rows: [["claimed", 1, 1, true]]}} =
               in_org(input.org, fn ->
                 Repo.query!(
                   "SELECT state, claim_generation, attempt_count, claim_execution_token::text = $1::text FROM outbox_events",
                   [winner]
                 )
               end)

      for action <- [:deliver_claim, :release_claim] do
        fence = %{generation: 1, token: loser}
        args = if action == :release_claim, do: Map.put(fence, :retry_delay, 15), else: fence

        assert {:ok, {:error, %Ash.Error.Invalid{}}} =
                 in_org(input.org, fn ->
                   Ash.update(event, args, action: action, tenant: input.org, context: @worker)
                 end)
      end
    end)
  end

  defp execute(conf, job),
    do: conf |> Executor.new(job, ack: false) |> Executor.call()

  for {target, sqlstate, prior, generation} <- [
        {"claimed", "40P01", "pending", 0},
        {"delivered", "40001", "claimed", 1},
        {"pending", "40P01", "claimed", 1}
      ] do
    @tag conflict: {target, sqlstate}
    test "#{sqlstate} on transition to #{target} returns a bounded conflict and rolls back", %{
      input: input
    } do
      {_event, job, conf} = delivery_fixture(input)
      if unquote(target) == "pending", do: Process.put({Handler, :result}, {:error, :retryable})

      assert_conflict(execute(conf, job))

      assert %{rows: [[unquote(prior), unquote(generation)]]} =
               Repo.query!("SELECT state, claim_generation FROM outbox_events")

      assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM delivery_claim_test_effects")

      assert %{rows: [[0]]} =
               Repo.query!("SELECT last_delivered_sequence FROM outbox_stream_cursors")
    end
  end

  defp assert_conflict(%Executor{state: :failure, error: error, stacktrace: []}) do
    assert %Ash.Error.Unknown{
             errors: [
               %Ash.Error.Unknown.UnknownError{
                 error: %{
                   code: "ERR_CONFLICT",
                   subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"
                 }
               }
             ]
           } = error

    refute :erlang.term_to_binary(error) =~ "private-conflict-marker"
  end

  # Install before sandbox checkout so on_exit releases the test transaction before removing DDL.
  defp inject_conflict(org, state, sqlstate) do
    name = "claim_error_" <> String.replace(org, "-", "")

    on_exit(fn ->
      owner_ddl([
        "DROP TRIGGER IF EXISTS #{name} ON outbox_events",
        "DROP FUNCTION IF EXISTS #{name}()"
      ])
    end)

    owner_ddl([
      """
      CREATE FUNCTION #{name}() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION USING ERRCODE = '#{sqlstate}', MESSAGE = 'private-conflict-marker';
      END $$
      """,
      """
      CREATE TRIGGER #{name} BEFORE UPDATE ON outbox_events
      FOR EACH ROW WHEN (NEW.org_id = '#{org}'::uuid AND NEW.state = '#{state}')
      EXECUTE FUNCTION #{name}()
      """
    ])
  end

  defp owner_ddl(statements) do
    {:ok, {:ok, :ok}, _} =
      Ecto.Migrator.with_repo(Ticketing.MigrationRepo, fn repo ->
        repo.transaction(fn -> Enum.each(statements, &SQL.query!(repo, &1, [])) end)
      end)
  end

  defp delivery_fixture(input \\ EnqueueFixture.input()) do
    config = Application.fetch_env!(:ticketing, Oban)
    start_supervised!({Oban, Keyword.merge(config, peer: false, stager: false)})

    create_effects_table("ON COMMIT DROP")

    ctx = Map.put(input.context, "source", "/test/outbox/delivery-claim")

    assert {:ok, event} =
             Outbox.enqueue(input.descriptor, ctx, input.payload,
               tenant: input.org,
               actor: %{org_id: input.org}
             )

    conf = Oban.config()
    {event, fetch_delivery(conf, input.org), conf}
  end

  defp create_effects_table(on_commit \\ "") do
    Repo.query!("""
    CREATE TEMP TABLE delivery_claim_test_effects (
      org_id uuid NOT NULL, event_id uuid NOT NULL, PRIMARY KEY (org_id, event_id)
    ) #{on_commit}
    """)
  end

  defp fetch_delivery(conf, org) do
    assert {:ok, meta} = Oban.Engine.init(conf, queue: "integrations", limit: 10)
    assert {:ok, {_, jobs}} = Oban.Engine.fetch_jobs(conf, meta, %{})
    assert %Oban.Job{} = job = Enum.find(jobs, &(&1.args["tenant"] == org))
    job
  end

  test "claim execution rejects an absent or malformed token" do
    for meta <- [%{}, %{"execution_token" => "invalid"}] do
      assert :error = OutboxEvent.claim_execution(%Oban.Job{meta: meta})
    end
  end

  test "claim execution carries the fetch token and diagnostic tuple" do
    token = Ash.UUIDv7.generate()
    fetched_at = ~U[2026-12-04 10:00:00.000001Z]

    assert {:ok, %{token: ^token, job_id: 42, job_attempt: 1, job_attempted_at: ^fetched_at}} =
             OutboxEvent.claim_execution(%Oban.Job{
               id: 42,
               attempt: 1,
               attempted_at: fetched_at,
               meta: %{"execution_token" => token}
             })
  end

  test "worker may acknowledge the next sequence with its tenant" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, {:ok, %{last_delivered_sequence: 1}}} =
             in_org(org, fn -> acknowledge(cursor, org, @worker) end)
  end

  test "nil actor without AshOban context cannot acknowledge" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:error, %Ash.Error.Forbidden{}} =
             in_org(org, fn -> acknowledge(cursor, org, @private) end)
  end

  test "AshOban context alone cannot acknowledge without the private outbox context" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:error, %Ash.Error.Forbidden{}} =
             in_org(org, fn -> acknowledge(cursor, org, %{private: %{ash_oban?: true}}) end)
  end

  test "a tenant actor retains the existing acknowledgement path" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, :ok} =
             in_org(org, fn ->
               Outbox.acknowledge_delivery(cursor, 1, tenant: org, actor: %{org_id: org})
             end)
  end

  test "worker context cannot acknowledge a different tenant's cursor" do
    org = Ash.UUIDv7.generate()
    other = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, {:error, %Ash.Error.Invalid{}}} =
             in_org(org, fn -> acknowledge(cursor, other, @worker) end)

    assert {:ok, [stored]} =
             OutboxStreamCursor
             |> Ash.Query.for_read(:read_for_outbox, %{},
               tenant: org,
               actor: %{org_id: org},
               context: @private
             )
             |> Ash.read()

    assert stored.last_delivered_sequence == 0
  end

  test "allocation still requires a tenant actor" do
    org = Ash.UUIDv7.generate()

    assert {:ok, {:error, %Ash.Error.Forbidden{}}} =
             in_org(org, fn ->
               Ash.create(OutboxStreamCursor, %{ordering_key_sha256: @digest},
                 action: :allocate_sequence,
                 tenant: org,
                 actor: nil,
                 context: @worker
               )
             end)
  end

  defp acknowledge(cursor, tenant, context) do
    cursor
    |> Ash.Changeset.for_update(:acknowledge_delivery, %{sequence: 1},
      tenant: tenant,
      actor: nil,
      context: context
    )
    |> Ash.update()
  end

  defp cursor!(org) do
    assert {:ok, {:ok, cursor}} =
             in_org(org, fn ->
               Outbox.allocate_sequence(@digest, tenant: org, actor: %{org_id: org})
             end)

    cursor
  end

  defp in_org(org, fun) do
    Repo.transaction(fn ->
      TenantContext.put_current_org!(org)
      fun.()
    end)
  end
end

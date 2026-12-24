defmodule Ticketing.Outbox.DeliveryRecoveryTest do
  @moduledoc """
  Qualifies recovery through the generated worker, the configured engine and the real
  evidence reader. Every process uses its own committed connection under FORCE RLS.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Engine, Job}
  alias Oban.Queues.Executor
  alias Ticketing.Outbox

  alias Ticketing.Outbox.{
    EnqueueFixture,
    OutboxEvent,
    OutboxStreamCursor,
    SanitizingObanEngine
  }

  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @moduletag capture_log: true
  @source "/test/outbox/delivery-recovery"
  @error_fields ~w(category code occurred_at request_id retryable)

  defmodule EffectDomain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource Ticketing.Outbox.DeliveryRecoveryTest.Effect
    end
  end

  defmodule Effect do
    use Ash.Resource,
      domain: Ticketing.Outbox.DeliveryRecoveryTest.EffectDomain,
      data_layer: AshPostgres.DataLayer,
      authorizers: [Ash.Policy.Authorizer]

    postgres do
      table "delivery_recovery_test_effects"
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
      %{owner: owner, run: run} = Application.fetch_env!(:ticketing, __MODULE__)

      {:ok, _effect} =
        Ash.create(
          Effect,
          %{event_id: event.outbox_event_id},
          Keyword.put(opts, :action, :record)
        )

      send(owner, {:dispatched, self(), event.outbox_event_id})
      run.()
    end
  end

  defmodule FaultTracer do
    @behaviour Ash.Tracer

    def start_span(_, _), do: :ok
    def stop_span, do: :ok
    def get_span_context, do: nil
    def set_span_context(_), do: :ok
    def set_error(_), do: :ok

    # Fails the first governed read, before a claim. The final rescue then runs.
    def set_metadata([:authorization, :authorize_related], %{action: :read_for_delivery_recovery}) do
      if Process.delete(__MODULE__), do: raise("one-shot pre-claim fault")
      :ok
    end

    def set_metadata(_, _), do: :ok
  end

  defmodule LossyRepo do
    @moduledoc false
    # Commits every write through the real repository, then loses the reply of the first
    # acknowledgement write. Only acknowledgement updates return no selected rows.
    alias Ticketing.Repo

    for {name, arity} <- Repo.__info__(:functions), {name, arity} != {:update_all, 3} do
      arguments = Macro.generate_arguments(arity, __MODULE__)
      defdelegate unquote(name)(unquote_splicing(arguments)), to: Repo
    end

    def update_all(query, updates, opts) do
      result = Repo.update_all(query, updates, opts)
      if match?({1, nil}, result), do: lose_first_reply()
      result
    end

    defp lose_first_reply do
      %{owner: owner, lost: lost} = Application.fetch_env!(:ticketing, __MODULE__)

      if :atomics.compare_exchange(lost, 1, 0, 1) == :ok do
        send(owner, {:reply_lost, self()})
        receive do: (:continue -> raise(DBConnection.ConnectionError, "fixture reply loss"))
      end
    end
  end

  setup_all do
    role = Repo.config()[:username]

    on_exit(fn -> owner_ddl(["DROP TABLE IF EXISTS delivery_recovery_test_effects"]) end)

    owner_ddl([
      "DROP TABLE IF EXISTS delivery_recovery_test_effects",
      """
      CREATE TABLE delivery_recovery_test_effects (
        org_id uuid NOT NULL, event_id uuid NOT NULL, PRIMARY KEY (org_id, event_id)
      )
      """,
      "ALTER TABLE delivery_recovery_test_effects ENABLE ROW LEVEL SECURITY",
      "ALTER TABLE delivery_recovery_test_effects FORCE ROW LEVEL SECURITY",
      """
      CREATE POLICY tenant ON delivery_recovery_test_effects
      USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
      WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
      """,
      ~s(GRANT SELECT, INSERT, UPDATE, DELETE ON delivery_recovery_test_effects TO "#{role}")
    ])
  end

  setup do
    # Each process checks out a plain connection. Nothing is wrapped or shared.
    Sandbox.mode(Repo, :auto)
    capabilities = Application.fetch_env!(:ticketing, SanitizingObanEngine)
    input = EnqueueFixture.input()
    input = %{input | context: Map.put(input.context, "source", @source)}

    on_exit(fn ->
      Application.put_env(:ticketing, SanitizingObanEngine, capabilities)
      Application.delete_env(:ticketing, Handler)
      Application.delete_env(:ticketing, LossyRepo)
      Sandbox.mode(Repo, :auto)
      cleanup(input.org)
      Sandbox.mode(Repo, :manual)
    end)

    Application.put_env(
      :ticketing,
      SanitizingObanEngine,
      put_in(capabilities, [Oban, :read_evidence], &OutboxEvent.read_evidence/2)
    )

    start_oban([])
    handle(fn -> :ok end)
    %{input: input}
  end

  describe "acknowledged outcomes of the generated worker" do
    test "delivery completes and a refetch after a lost acknowledgement does not dispatch", %{
      input: input
    } do
      {event, job} = enqueue_and_fetch(input)
      assert %{state: :success} = execute(job, ack: false)
      assert %{state: "executing", errors: []} = stored(job)
      assert %{"state" => "delivered"} = delivered = event_state(event)
      assert_received {:dispatched, _, _}

      refetched = refetch(job)
      assert %{state: :success} = execute(refetched)
      refute_received {:dispatched, _, _}
      assert %{state: "completed", errors: []} = stored(job)
      assert event_state(event) == delivered
      assert {cursor(event), effects(event)} == {1, 1}
      assert_cleared_context()
    end

    test "a released claim retries the same job with one idempotent effect", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      handle(fn -> {:error, :retryable} end)
      assert %{state: :failure} = execute(job)

      assert %{state: "retryable", errors: [error]} = retryable = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
      assert DateTime.diff(retryable.scheduled_at, job.attempted_at) in 14..20

      assert %{"state" => "pending", "claim_generation" => 1, "last_error_retryable" => true} =
               released = event_state(event)

      assert seconds(released, "retry_released_at_utc", "retry_not_before_utc") == 16
      assert effects(event) == 0

      handle(fn -> :ok end)
      retry = refetch(job)
      assert retry.attempt == 2
      assert %{state: :success} = execute(retry)
      assert %{"state" => "delivered", "claim_generation" => 2} = event_state(event)
      assert {cursor(event), effects(event)} == {1, 1}
    end

    test "a permitted retry keeps the one matching effect that already exists", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      handle(fn -> {:error, :retryable} end)
      assert %{state: :failure} = execute(job)
      assert %{"state" => "pending"} = event_state(event)
      assert effects(event) == 0
      seed_effect(event)

      handle(fn -> :ok end)
      retry = refetch(job)
      assert {retry.id, retry.attempt} == {job.id, 2}
      assert %{state: :success} = execute(retry)
      assert %{"state" => "delivered"} = event_state(event)
      assert {cursor(event), effects(event)} == {1, 1}
    end

    test "the final retryable attempt commits recovery with its alert intent, then discards", %{
      input: input
    } do
      {event, job} = enqueue_and_fetch(input, 7)
      handle(fn -> {:error, :retryable} end)
      assert %{state: :exhausted} = execute(job)

      assert %{state: "discarded", errors: [error]} = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
      recovered = assert_recovery(event, job, "ERR_UNAVAILABLE", "unavailable", true)
      assert {cursor(event), effects(event)} == {0, 0}

      # A refetch of a recovered event is terminal and dispatches nothing.
      assert_received {:dispatched, _, _}
      handle(fn -> :ok end)
      assert %{state: :success} = execute(refetch(job, 6))
      refute_received {:dispatched, _, _}
      assert event_state(event) == recovered
      assert_cleared_context()
    end

    test "a permanent failure recovers and discards with attempts remaining", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      handle(fn -> {:error, {:permanent, "ERR_VALIDATION"}} end)
      assert %{state: :failure} = execute(job)

      assert %{state: "discarded", attempt: 1, errors: [error]} = stored(job)
      assert_error(error, event, "ERR_VALIDATION", "validation", false)
      assert_recovery(event, job, "ERR_VALIDATION", "validation", false)
      assert {cursor(event), effects(event)} == {0, 0}
    end

    test "an unregistered handler commits one fenced recovery with attempts left", %{input: input} do
      context = Map.put(input.context, "source", "/test/outbox/unregistered-handler")
      {event, job} = enqueue_and_fetch(%{input | context: context})
      observe_lock_hold()
      assert %{state: :failure} = execute(job)
      assert_receive {:lock_hold, _, %{outcome: :aborted}}

      assert %{state: "discarded", attempt: 1, max_attempts: 7, errors: [error]} = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", false)
      recovered = assert_recovery(event, job, "ERR_UNAVAILABLE", "unavailable", false)
      assert {cursor(event), effects(event)} == {0, 0}

      # The terminal event keeps its single alert intent when the job is fetched again.
      assert %{state: :success} = execute(refetch(job))
      assert event_state(event) == recovered
      assert {cursor(event), effects(event)} == {0, 0}
      refute_received {:dispatched, _, _}
    end

    test "an unregistered handler cannot recover after its lease is lost", %{input: input} do
      context = Map.put(input.context, "source", "/test/outbox/unregistered-handler")
      {event, job} = enqueue_and_fetch(%{input | context: context})
      org = input.org
      before_recovery(fn -> in_process(fn -> expire_lease(org) end) end)
      assert %{state: :failure} = execute(job)
      assert_received :before_recovery
      assert %{state: "retryable", errors: [error]} = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
      assert_unrecovered(event, "claimed")
      assert {cursor(event), effects(event)} == {0, 0}
    end

    test "each refetch after committed recovery counts one suppressed execution", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      observe([[:ticketing, :outbox, :outbox_scheduled_execution_suppressed_total]])
      handle(fn -> {:error, {:permanent, "ERR_VALIDATION"}} end)
      execute(job)
      assert_received {:dispatched, _, _}
      recovered = assert_recovery(event, job, "ERR_VALIDATION", "validation", false)
      # The recovering execution ran its handler, so nothing was suppressed.
      refute_received {:outbox_scheduled_execution_suppressed_total, _, _}

      for _refetch <- 1..2 do
        assert %{state: :success} = execute(refetch(job))
        assert_received {:outbox_scheduled_execution_suppressed_total, measurements, metadata}
        assert {measurements, metadata} == {%{count: 1}, %{}}
        refute_received {:outbox_scheduled_execution_suppressed_total, _, _}
      end

      refute_received {:dispatched, _, _}
      assert event_state(event) == recovered
    end

    test "a delivered refetch is not counted as a suppressed execution", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      observe([[:ticketing, :outbox, :outbox_scheduled_execution_suppressed_total]])
      execute(job, ack: false)
      assert %{state: :success} = execute(refetch(job))
      assert %{"state" => "delivered"} = event_state(event)
      refute_received {:outbox_scheduled_execution_suppressed_total, _, _}
    end

    test "an unknown permanent code keeps the claim and invents no recovery", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      handle(fn -> {:error, {:permanent, "private-unregistered-code"}} end)
      assert %{state: :failure} = execute(job)
      assert %{state: "retryable", errors: [error]} = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
      assert_unrecovered(event, "claimed")
    end
  end

  describe "final rescue before delivery" do
    # {seeded claim history, owner of the seeded token, job state, event state}
    for {history, owner, job_state, event_state} <- [
          {:never_claimed, :none, "cancelled", "pending"},
          {:live_lease, :own, "discarded", "recovery_required"},
          {:expired_lease, :own, "cancelled", "claimed"},
          {:released, :own, "cancelled", "pending"},
          {:live_lease, :earlier, "cancelled", "claimed"},
          {:expired_lease, :earlier, "cancelled", "claimed"},
          {:released, :earlier, "cancelled", "pending"}
        ] do
      test "#{history} held by #{owner} execution ends #{job_state} and #{event_state}", %{
        input: input
      } do
        {event, job} = enqueue_and_fetch(input, 7)
        token = if unquote(owner) == :own, do: token(job), else: Ash.UUIDv7.generate()
        seed(event, job, unquote(history), token)
        before = event_state(event)

        result = rescue_before_claim(job)
        assert %{state: unquote(job_state), errors: [error]} = stored(job)
        assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)

        if unquote(event_state) == "recovery_required" do
          assert_recovery(event, job, "ERR_UNAVAILABLE", "unavailable", true)
        else
          assert result.result == {:cancel, :trigger_no_longer_applies}
          assert event_state(event) == before
        end

        refute_received {:dispatched, _, _}
        assert_cleared_context()
      end

      test "#{history} held by #{owner} execution never dispatches before the guard allows it", %{
        input: input
      } do
        {event, job} = enqueue_and_fetch(input)
        token = if unquote(owner) == :own, do: token(job), else: Ash.UUIDv7.generate()
        seed(event, job, unquote(history), token)
        before = event_state(event)
        result = execute(job)

        cond do
          before["state"] == "claimed" ->
            assert result.state == :snoozed
            assert %{state: "scheduled", attempt: 0} = stored(job)
            assert event_state(event) == before

          unquote({history, owner}) == {:released, :own} ->
            # One execution cannot claim twice.
            assert result.state == :failure
            assert %{state: "retryable"} = stored(job)
            assert event_state(event) == before

          true ->
            assert result.state == :success
            assert %{state: "completed"} = stored(job)
            assert %{"state" => "delivered"} = event_state(event)
        end
      end
    end

    test "a missing event fails closed without a fabricated classification", %{input: input} do
      {event, job} = enqueue_and_fetch(input, 7)
      in_org(input.org, fn -> Repo.query!("DELETE FROM outbox_events") end)
      expire_in(job, 500)
      assert %{result: {:cancel, :trigger_no_longer_applies}} = execute(job)
      assert %{state: "executing", errors: []} = stored(job)
      assert event_state(event) == nil
    end

    test "a closed admission prevents the final rescue from becoming a writer", %{input: input} do
      {event, job} = enqueue_and_fetch(input, 7)
      seed(event, job, :released, Ash.UUIDv7.generate())
      before = event_state(event)

      # The producer observed a shutdown before the worker reached governed code.
      in_process(fn -> Engine.cancel_job(job.conf, shutdown(job)) end)
      assert %{state: "cancelled", errors: [error]} = cancelled = stored(job)
      assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)

      in_process(fn -> rescue_before_claim(job) end)
      in_process(fn -> execute(job, ack: false) end)
      assert event_state(event) == before
      assert stored(job) == cancelled
      refute_received {:dispatched, _, _}
    end

    test "closure before entry proves shutdown but not an unrelated cancellation", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      expire_in(job, 400)
      cancelled = %{job | unsaved_error: %{kind: :error, reason: :user_cancel, stacktrace: []}}
      Engine.cancel_job(job.conf, cancelled)
      assert %{state: "executing", errors: []} = stored(job)
      assert %{"state" => "pending"} = event_state(event)
    end
  end

  describe "abnormal worker ends acknowledged by the producer" do
    # {commit point, exit reason, attempt, job state, event state, code}
    timeout = Macro.escape(%Oban.TimeoutError{message: "fixture", reason: :timeout})

    for {point, reason, attempt, job_state, event_state, code} <- [
          {:recovery, :kill, 1, "discarded", "recovery_required", "ERR_VALIDATION"},
          {:recovery, :shutdown, 1, "discarded", "recovery_required", "ERR_VALIDATION"},
          {:recovery, timeout, 1, "discarded", "recovery_required", "ERR_VALIDATION"},
          {:recovery, timeout, 7, "discarded", "recovery_required", "ERR_VALIDATION"},
          {:delivery, :kill, 1, "retryable", "delivered", "ERR_UNAVAILABLE"},
          {:release, :kill, 1, "retryable", "pending", "ERR_UNAVAILABLE"},
          {:effect, :kill, 1, "retryable", "claimed", "ERR_UNAVAILABLE"},
          {:effect, :shutdown, 1, "cancelled", "claimed", "ERR_UNAVAILABLE"},
          {:effect, timeout, 1, "retryable", "claimed", "ERR_UNAVAILABLE"},
          {:effect, timeout, 7, "discarded", "claimed", "ERR_UNAVAILABLE"}
        ] do
      name = if is_atom(reason), do: reason, else: :timeout

      test "#{name} at #{point} on attempt #{attempt} stores #{job_state}", %{input: input} do
        {event, inserted} = enqueue(input)
        set_attempt(inserted, unquote(attempt))
        handle(abnormal_end(unquote(point), unquote(reason)))
        observe_ack()
        start_oban(queues: [integrations: 1])
        assert_receive {:dispatched, worker, _}, 3_000
        assert_receive {:ack, detached, _action, :applied}, 5_000
        refute detached == worker
        :ok = stop_supervised(Oban)

        assert %{state: unquote(job_state), errors: [error]} = job = stored(inserted)
        assert error["code"] == unquote(code)
        assert error["retryable"] == (unquote(code) == "ERR_UNAVAILABLE")
        assert Enum.sort(Map.keys(error)) == @error_fields

        if unquote(event_state) == "recovery_required" do
          assert_recovery(event, job, "ERR_VALIDATION", "validation", false)
        else
          assert_unrecovered(event, unquote(event_state))
        end

        delivered = if unquote(point == :delivery), do: 1, else: 0
        assert {cursor(event), effects(event)} == {delivered, delivered}

        # Only a released claim may dispatch again.
        if unquote(job_state) == "retryable" do
          start_oban([])
          handle(fn -> :ok end)
          retried = execute(refetch(inserted))

          if unquote(point == :release) do
            assert_received {:dispatched, _, _}
            assert effects(event) == 1
          else
            refute_received {:dispatched, _, _}
          end

          assert retried.state == unquote(if point == :effect, do: :snoozed, else: :success)
        end
      end
    end

    for attempt <- [1, 7] do
      test "a stop before perform on attempt #{attempt} cancels without governed work", %{
        input: input
      } do
        {event, inserted} = enqueue(input)
        set_attempt(inserted, unquote(attempt))
        before = event_state(event)
        assert configured_reader() == (&OutboxEvent.read_evidence/2)
        halt_worker(:before_perform)
        observe_ack()
        start_oban(queues: [integrations: 1])
        assert_receive {:halted, worker, execution}, 3_000
        assert admission(execution) == 0

        producer_stop(inserted)
        assert_receive {:ack, detached, :cancel, :applied}, 5_000
        refute detached == worker
        # The acknowledgement closed this fetch before any governed entry.
        assert admission(execution) < 0
        :ok = stop_supervised(Oban)

        assert %{state: "cancelled", attempt: unquote(attempt), errors: [error]} =
                 job = stored(inserted)

        assert token(job) == token(execution)
        assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
        assert event_state(event) == before
        assert {cursor(event), effects(event)} == {0, 0}
        refute_received {:dispatched, _, _}
        refute_received {:ack, _, _, _}
      end
    end

    # {claim history, point at which the producer stops the entered worker}
    for {history, point} <- [
          {:never_claimed, :before_claim},
          {:live_lease, :before_claim},
          {:released, :before_claim},
          {:aborted_claim, :in_handler}
        ] do
      test "a shutdown with a lost cancellation reply is confirmed once for #{history}", %{
        input: input
      } do
        {event, inserted} = enqueue(input)

        if unquote(history) != :aborted_claim,
          do: seed(event, %{inserted | attempt: 1}, unquote(history), Ash.UUIDv7.generate())

        halt_worker(unquote(point))
        handle(&__MODULE__.halt/0)
        observe_ack()
        lose_ack_reply()
        start_oban(queues: [integrations: 1], repo: LossyRepo)
        assert_receive {:halted, worker, execution}, 3_000
        assert admission(execution) > 0
        before = event_state(event)

        if unquote(history) == :aborted_claim do
          assert %{"state" => "claimed", "claim_execution_token" => claim} = before
          assert claim == token(execution)
          assert_received {:dispatched, ^worker, _}
        else
          refute before["claim_execution_token"] == token(execution)
        end

        producer_stop(inserted)
        assert_receive {:reply_lost, writer}, 5_000
        # Another connection sees the committed cancellation before its reply is lost.
        assert %{state: "cancelled", errors: [error]} = committed = stored(inserted)
        assert %DateTime{} = committed.cancelled_at
        assert token(committed) == token(execution)
        refute_received {:ack, _, _, _}

        send(writer, :continue)
        assert_receive {:ack, detached, :cancel, :applied}, 5_000
        refute detached == worker
        :ok = stop_supervised(Oban)

        assert stored(inserted) == committed
        assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
        assert event_state(event) == before
        assert {cursor(event), effects(event)} == {0, 0}
        refute_received {:dispatched, _, _}
        refute_received {:ack, _, _, _}
      end
    end

    test "a lost cancellation reply keeps one record and its first cancel time", %{input: input} do
      {_event, job} = enqueue_and_fetch(input)
      in_process(fn -> execute(job, ack: false) end)
      observe_ack()

      for _reply <- 1..2, do: in_process(fn -> Engine.cancel_job(job.conf, shutdown(job)) end)
      assert_received {:ack, _, :cancel, :applied}
      assert_received {:ack, _, :cancel, :applied}
      assert %{state: "cancelled", errors: [_error]} = cancelled = stored(job)
      in_process(fn -> Engine.cancel_job(job.conf, shutdown(job)) end)
      assert stored(job) == cancelled
    end

    test "a missing or refetched queue row confirms nothing", %{input: input} do
      {_event, job} = enqueue_and_fetch(input)
      in_process(fn -> execute(job, ack: false) end)
      current = refetch(job)
      before = stored(job)
      observe_ack()

      in_process(fn -> Engine.discard_job(job.conf, failed(job)) end)
      assert_received {:ack, _, :discard, :stale}
      assert stored(job) == before

      Repo.delete!(before)
      in_process(fn -> Engine.discard_job(job.conf, failed(current)) end)
      assert_received {:ack, _, :discard, :unconfirmed}
    end
  end

  describe "uncertain acknowledgement of a committed permanent recovery" do
    for route <- [:executor, :detached] do
      test "#{route} retries a failed discard write into one stored discard", %{input: input} do
        run = commit_recovery(input)
        attempts = fail_discard(input.org, :once)
        resume(run, unquote(route))
        assert_ack(run, unquote(route), :applied, 5_000)

        assert discard_attempts(attempts) == 2
        assert_one_discard(run, stored(run.job))
      end

      test "#{route} confirms a committed discard whose reply was lost", %{input: input} do
        lose_ack_reply()
        run = commit_recovery(input, repo: LossyRepo)
        resume(run, unquote(route))
        assert_receive {:reply_lost, writer}, 5_000
        assert %{state: "discarded"} = committed = stored(run.job)
        refute_received {:ack, _, _, _}
        send(writer, :continue)
        assert_ack(run, unquote(route), :applied, 5_000)

        assert stored(run.job) == committed
        assert_one_discard(run, committed)
      end

      @tag timeout: 90_000
      test "#{route} leaves a sustained discard failure unconfirmed at the bound", %{
        input: input
      } do
        run = commit_recovery(input)
        attempts = fail_discard(input.org, :sustained)
        started = System.monotonic_time(:millisecond)
        resume(run, unquote(route))
        assert_ack(run, unquote(route), :unconfirmed, 32_000)

        assert_shared_bound(run, started)
        # Each retry follows a 100 ms pause inside one 30-second budget.
        assert discard_attempts(attempts) in 2..300
        assert_unconfirmed(run)
      end

      @tag timeout: 90_000
      test "#{route} leaves unavailable classification unconfirmed at the bound", %{
        input: input
      } do
        run = commit_recovery(input)
        attempts = fail_discard(input.org, :sustained)
        # The configured reader cannot lock the committed rows, so it verifies nothing.
        holder = hold_stream(run.event)
        started = System.monotonic_time(:millisecond)
        resume(run, unquote(route))
        assert_ack(run, unquote(route), :unconfirmed, 32_000)

        assert_shared_bound(run, started)
        assert discard_attempts(attempts) == 0
        monitor = Process.monitor(holder)
        send(holder, {:commit, fn -> :ok end})
        assert_receive {:DOWN, ^monitor, _, _, :normal}, 2_000
        assert_unconfirmed(run)
      end
    end
  end

  describe "transaction-end evidence" do
    test "a lingering lock holder delays the decision and its commit decides it", %{input: input} do
      {event, job} = claimed_by_dead_worker(input)
      holder = hold_stream(event)
      observe_ack()
      ack = Task.async(fn -> Engine.error_job(job.conf, failed(job), 15) end)

      refute_receive {:ack, _, _, _}, 400
      assert %{state: "executing", errors: []} = stored(job)

      # The old backend finishes a recovery that the dead worker never confirmed.
      send(holder, {:commit, fn -> recover_fixture(event, "owning_worker", false) end})
      assert Task.await(ack) == :ok
      assert_received {:ack, _, :retry, :applied}

      assert %{state: "discarded", errors: [%{"code" => "ERR_VALIDATION", "retryable" => false}]} =
               stored(job)
    end

    test "locks held past the shared bound leave the queue row unconfirmed", %{input: input} do
      {event, job} = claimed_by_dead_worker(input)
      holder = hold_stream(event)
      expire_in(job, 700)
      observe_ack()
      in_process(fn -> Engine.error_job(job.conf, failed(job), 15) end)
      assert_received {:ack, _, :retry, :unconfirmed}
      in_process(fn -> Engine.discard_job(job.conf, failed(job)) end)
      assert_received {:ack, _, :discard, :unconfirmed}
      assert %{state: "executing", errors: []} = stored(job)
      send(holder, {:commit, fn -> :ok end})
    end

    test "a living worker blocks every acknowledgement from another process", %{input: input} do
      {event, job} = enqueue_and_fetch(input)

      handle(fn ->
        receive do
          :finish -> :ok
        end
      end)

      worker = Task.async(fn -> execute(job, ack: false) end)
      assert_receive {:dispatched, pid, _}, 2_000
      observe_ack()
      Engine.discard_job(job.conf, failed(job))
      Engine.complete_job(job.conf, job)
      assert_received {:ack, _, :discard, :unconfirmed}
      assert_received {:ack, _, :complete, :unconfirmed}
      assert %{state: "executing"} = stored(job)
      send(pid, :finish)
      # The fixture hold must stay below the 1,500 ms database backstop.
      assert %{state: :success} = Task.await(worker)
      assert %{"state" => "delivered"} = event_state(event)
    end

    for {source, expected} <- [
          {"periodic_reconciler", {"retryable", "ERR_UNAVAILABLE"}},
          {"unrecognized", {"executing", nil}}
        ] do
      test "#{source} disposition never classifies as worker recovery", %{input: input} do
        {event, job} = claimed_by_dead_worker(input)
        in_org(input.org, fn -> recover_fixture(event, unquote(source), false) end)
        expire_in(job, 1_000)
        in_process(fn -> Engine.error_job(job.conf, failed(job), 15) end)

        {state, code} = unquote(expected)
        assert %{state: ^state, errors: errors} = stored(job)
        assert Enum.map(errors, & &1["code"]) == List.wrap(code)
      end
    end

    test "a contradictory request identity stays unknown", %{input: input} do
      {event, job} = claimed_by_dead_worker(input)

      in_org(event.org_id, fn ->
        Repo.query!("UPDATE outbox_events SET request_id = $1", [Ash.UUIDv7.generate()])
      end)

      expire_in(job, 500)
      in_process(fn -> Engine.error_job(job.conf, failed(job), 15) end)
      assert %{state: "executing", errors: []} = stored(job)
    end
  end

  describe "authorization of evidence and recovery" do
    test "no caller-supplied identity, context or tenant opens the evidence reads", %{
      input: input
    } do
      {event, job} = claimed_by_dead_worker(input)
      before = event_state(event)

      identity = %{
        org_id: event.org_id,
        event_id: event.outbox_event_id,
        execution_token: token(job),
        request_id: event.request_id,
        branch: :retry,
        phase: :entered
      }

      assert OutboxEvent.read_evidence(identity, 1_000) == :unknown

      for context <- [
            %{},
            identity,
            %{private: %{outbox_interaction?: true, ash_oban?: true}, ash_oban: %{job: job}}
          ],
          {resource, action} <- evidence_reads() do
        assert {:error, %Ash.Error.Forbidden{}} = read(resource, action, event.org_id, context)
      end

      for {resource, action} <- evidence_reads(),
          do: assert({:error, %Ash.Error.Invalid{}} = read(resource, action, nil, %{}))

      assert event_state(event) == before
    end

    test "the verified callback reads its own tenant, grants no writes and then expires", %{
      input: input
    } do
      {event, job} = claimed_by_dead_worker(input)
      other = Ash.UUIDv7.generate()
      owner = self()

      read_evidence(fn identity, timeout ->
        own = for {r, a} <- evidence_reads(), do: transact_read(r, a, event.org_id)
        foreign = for {r, a} <- evidence_reads(), do: transact_read(r, a, other)
        write = update(event, :recover_claim, recovery_arguments(job), %{})

        nested =
          Ash.transact(OutboxEvent, fn -> {:ok, OutboxEvent.read_evidence(identity, 500)} end,
            tenant: event.org_id
          )

        forged = OutboxEvent.read_evidence(%{identity | event_id: other}, timeout)
        send(owner, {:callback, own, foreign, write, nested, forged})
        OutboxEvent.read_evidence(identity, timeout)
      end)

      in_process(fn ->
        Engine.error_job(job.conf, failed(job), 15)
        send(owner, {:after, SanitizingObanEngine.evidence_identity()})
      end)

      assert_received {:callback, own, foreign, write, nested, forged}
      assert [{:ok, %OutboxEvent{}}, {:ok, %OutboxStreamCursor{}}] = own
      assert [{:error, _}, {:error, _}] = foreign
      assert {:error, %Ash.Error.Forbidden{}} = write
      assert {:ok, {:ok, :unknown}} = nested
      assert forged == :unknown
      assert_received {:after, nil}

      assert {:error, %Ash.Error.Forbidden{}} =
               read(OutboxEvent, :read_acknowledgement_evidence, event.org_id, %{})

      assert %{state: "retryable"} = stored(job)
      assert_cleared_context()
    end

    test "recovery writes need the generated context and the bound live execution", %{
      input: input
    } do
      {event, job} = claimed_by_dead_worker(input)
      before = event_state(event)
      worker = %{private: %{ash_oban?: true, outbox_interaction?: true}}
      arguments = recovery_arguments(job)

      for context <- [%{}, %{private: %{outbox_interaction?: true}}] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 update(event, :recover_claim, arguments, context)

        assert {:error, _} = update(event, :reject_delivery_recovery, %{}, context)
      end

      # The final action also needs the admitted, signed job of this tenant.
      bad_jobs = [nil, job, %{job | meta: Map.delete(job.meta, "request_binding")}]

      for bad <- bad_jobs do
        context = Map.put(worker, :ash_oban, %{job: bad})
        assert {:error, _} = update(event, :reject_delivery_recovery, %{}, context)
      end

      for bad <- [
            %{arguments | token: Ash.UUIDv7.generate()},
            %{arguments | generation: 0},
            %{arguments | generation: 2}
          ] do
        assert {:error, %Ash.Error.Invalid{}} = update(event, :recover_claim, bad, worker)
      end

      foreign = %{event | org_id: Ash.UUIDv7.generate()}
      assert {:error, _} = update(foreign, :recover_claim, arguments, worker)
      assert event_state(event) == before

      in_org(input.org, fn ->
        Repo.query!("UPDATE outbox_events SET lease_expires_at_utc = now() - interval '1 second'")
      end)

      expired = event_state(event)
      assert {:error, %Ash.Error.Invalid{}} = update(event, :recover_claim, arguments, worker)
      assert event_state(event) == expired
      assert_cleared_context()
    end
  end

  describe "database failures" do
    for {attempt, job_state} <- [{1, "retryable"}, {7, "discarded"}] do
      test "a failed recovery write on attempt #{attempt} leaves no partial recovery", %{
        input: input
      } do
        {event, job} = enqueue_and_fetch(input, unquote(attempt))
        fail_transition(input.org, "recovery_required")
        handle(fn -> {:error, {:permanent, "ERR_VALIDATION"}} end)

        log = capture_log(fn -> execute(job) end)
        assert %{state: unquote(job_state), errors: [error]} = stored(job)
        assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
        refute log =~ "private-conflict-marker"
        assert_unrecovered(event, "claimed")
        assert_cleared_context()
      end
    end

    test "the conflict mapping survives the recovery path", %{input: input} do
      {_event, job} = enqueue_and_fetch(input)
      fail_transition(input.org, "recovery_required")
      handle(fn -> {:error, {:permanent, "ERR_VALIDATION"}} end)

      assert %{error: %Ash.Error.Unknown{errors: [%{error: %{code: "ERR_CONFLICT"}}]}} =
               execute(job, ack: false)
    end

    for {attempt, lease, job_state, event_state} <- [
          {1, :live, "retryable", "claimed"},
          {7, :live, "discarded", "recovery_required"},
          {7, :lost, "cancelled", "claimed"}
        ] do
      test "the database backstop on attempt #{attempt} with a #{lease} lease", %{input: input} do
        {event, job} = enqueue_and_fetch(input, unquote(attempt))
        org = input.org

        handle(fn ->
          result = Repo.query("SELECT pg_sleep(5)", [])
          if unquote(lease) == :lost, do: in_process(fn -> expire_lease(org) end)
          {:error, _terminated} = result
          raise "private-backstop-marker"
        end)

        {elapsed, _} = :timer.tc(fn -> execute(job) end, :millisecond)
        assert elapsed < 5_000
        assert %{state: unquote(job_state), errors: [error]} = stored(job)
        assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)

        if unquote(event_state) == "recovery_required",
          do: assert_recovery(event, job, "ERR_UNAVAILABLE", "unavailable", true),
          else: assert_unrecovered(event, "claimed")

        assert {cursor(event), effects(event)} == {0, 0}
        assert_cleared_context()
      end
    end

    test "a stalled commit alerts past 2,000 ms and stays safe under contention", %{input: input} do
      {event, job} = enqueue_and_fetch(input)
      stall_commit(input.org)
      observe_lock_hold()
      # The fixture disables the backstop only to reach a commit that stalls.
      handle(fn ->
        Repo.query!("SET LOCAL transaction_timeout = 0")
        :ok
      end)

      worker = Task.async(fn -> execute(job) end)
      assert_receive {:dispatched, _, _}, 2_000

      # A contender cannot read either row until the stalled commit ends.
      contender = Task.async(fn -> locked_state(event) end)
      assert_receive {:lock_hold_alert, %{count: 1}, %{outcome: :in_progress}}, 2_600
      assert Task.yield(contender, 0) == nil

      assert %{state: :success} = Task.await(worker, 10_000)
      assert Task.await(contender) == {"delivered", 1}
      assert_receive {:lock_hold, %{count: 1, duration_ms: held}, %{outcome: :committed}}
      assert held > 2_000
      refute_received {:lock_hold_alert, _, _}
      assert effects(event) == 1
    end

    test "ordinary holds report their outcome without an alert", %{input: input} do
      {_event, job} = enqueue_and_fetch(input)
      observe_lock_hold()
      handle(fn -> {:error, :retryable} end)
      execute(job)
      assert_receive {:lock_hold, %{duration_ms: aborted}, %{outcome: :aborted}}

      handle(fn -> :ok end)
      job = refetch(job)
      execute(job)
      assert_receive {:lock_hold, %{duration_ms: committed}, %{outcome: :committed}}
      assert max(aborted, committed) < 2_000
      refute_received {:lock_hold_alert, _, _}
    end

    test "a killed worker reports an unconfirmed hold without a duration", %{input: input} do
      {_event, job} = enqueue_and_fetch(input)
      observe_lock_hold()
      handle(fn -> Process.exit(self(), :kill) end)
      in_process(fn -> execute(job) end)
      assert_receive {:lock_hold, measurements, %{outcome: :unconfirmed}}
      assert measurements == %{count: 1}
    end
  end

  @tag timeout: 90_000
  test "the monitored timeout ends a stuck handler and its ack inside the worker phase", %{
    input: input
  } do
    {event, inserted} = enqueue(input)
    handle(fn -> Process.sleep(:infinity) end)
    observe_ack()
    start_oban(queues: [integrations: 1])
    assert_receive {:dispatched, worker, _}, 3_000
    monitor = Process.monitor(worker)
    assert_receive {:DOWN, ^monitor, _, _, %Oban.TimeoutError{}}, 52_000
    assert_receive {:ack, _detached, :retry, :applied}, 10_000

    assert %{state: "retryable", errors: [error]} = job = stored(inserted)
    assert_error(error, event, "ERR_UNAVAILABLE", "unavailable", true)
    {:ok, acknowledged, 0} = DateTime.from_iso8601(error["occurred_at"])
    assert DateTime.diff(acknowledged, job.attempted_at, :millisecond) in 49_000..60_000
    assert_unrecovered(event, "claimed")
    assert effects(event) == 0
  end

  # Execution

  defp handle(run),
    do: Application.put_env(:ticketing, Handler, %{owner: self(), run: run})

  defp start_oban(opts) do
    _ = stop_supervised(Oban)
    config = Application.fetch_env!(:ticketing, Oban)
    defaults = if opts == [], do: [peer: false, stager: false], else: []
    start_supervised!({Oban, Keyword.merge(config, defaults ++ opts)})
  end

  defp enqueue(input) do
    assert {:ok, event} =
             Outbox.enqueue(input.descriptor, input.context, input.payload,
               tenant: input.org,
               actor: %{org_id: input.org}
             )

    {event, Repo.one!(from j in Job, where: fragment("?->>'tenant' = ?", j.args, ^input.org))}
  end

  defp enqueue_and_fetch(input, attempt \\ 1) do
    {event, job} = enqueue(input)
    set_attempt(job, attempt)
    {event, fetch(job)}
  end

  defp set_attempt(job, attempt),
    do: Repo.update_all(from(j in Job, where: j.id == ^job.id), set: [attempt: attempt - 1])

  defp fetch(%{id: id}) do
    conf = Oban.config()
    assert {:ok, meta} = Engine.init(conf, queue: "integrations", limit: 10)
    assert {:ok, {_, jobs}} = Engine.fetch_jobs(conf, meta, %{})
    assert %Job{} = job = Enum.find(jobs, &(&1.id == id))
    %{job | conf: conf}
  end

  defp refetch(job, attempt \\ nil) do
    changes = [state: "available", scheduled_at: DateTime.utc_now()]
    changes = if attempt, do: [attempt: attempt] ++ changes, else: changes
    Repo.update_all(from(j in Job, where: j.id == ^job.id), set: changes)
    fetch(job)
  end

  defp execute(job, opts \\ []),
    do: Oban.config() |> Executor.new(job, opts) |> Executor.call()

  # Runs and ends in its own process, as a queue worker does.
  defp in_process(fun) do
    {pid, monitor} = spawn_monitor(fun)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}, 10_000
    :ok
  end

  defp rescue_before_claim(job) do
    original = Application.get_env(:ash, :tracer)
    Application.put_env(:ash, :tracer, FaultTracer)
    Process.put(FaultTracer, true)

    try do
      execute(job)
    after
      if original,
        do: Application.put_env(:ash, :tracer, original),
        else: Application.delete_env(:ash, :tracer)
    end
  end

  defp claimed_by_dead_worker(input) do
    {event, job} = enqueue_and_fetch(input)
    handle(fn -> Process.exit(self(), :kill) end)
    in_process(fn -> execute(job, ack: false) end)
    assert %{"state" => "claimed"} = event_state(event)
    {event, job}
  end

  # Uncertain acknowledgement

  # Runs the generated worker from the real queue and parks it after its recovery commits.
  defp commit_recovery(input, opts \\ []) do
    {event, inserted} = enqueue(input)
    owner = self()

    handle(fn ->
      after_commit("recovery_required", fn ->
        send(owner, {:recovered, self()})
        receive do: (:acknowledge -> :ok)
      end)

      {:error, {:permanent, "ERR_VALIDATION"}}
    end)

    assert configured_reader() == (&OutboxEvent.read_evidence/2)
    observe_ack()
    halt_worker(:never)
    start_oban([queues: [integrations: 1]] ++ opts)
    assert_receive {:started, worker, execution}, 3_000
    assert_receive {:dispatched, ^worker, _}, 3_000
    assert_receive {:recovered, ^worker}, 3_000

    assert %{state: "executing", errors: [], attempt: 1} = job = stored(inserted)
    recovered = assert_recovery(event, job, "ERR_VALIDATION", "validation", false)
    %{event: event, job: job, worker: worker, execution: execution, recovered: recovered}
  end

  defp resume(run, :executor), do: send(run.worker, :acknowledge)
  defp resume(run, :detached), do: Process.exit(run.worker, :kill)

  # Exactly one acknowledgement ends the run, and nothing dispatches again.
  defp assert_ack(run, route, outcome, timeout) do
    assert_receive {:ack, acknowledger, :retry, ^outcome}, timeout
    assert acknowledger == run.worker == (route == :executor)
    refute_receive {:dispatched, _, _}, 100
    :ok = stop_supervised(Oban)
    refute_received {:ack, _, _, _}
    refute_received {:dispatched, _, _}
  end

  defp assert_one_discard(run, job) do
    assert %{state: "discarded", attempt: 1, max_attempts: 7, errors: [error]} = job
    assert_error(error, run.event, "ERR_VALIDATION", "validation", false)
    assert_same_execution(run, job)
  end

  defp assert_unconfirmed(run) do
    job = stored(run.job)
    # No partial error, fallback state or delivery retry was stored.
    assert job == run.job
    assert_same_execution(run, job)
  end

  defp assert_same_execution(run, job) do
    assert token(job) == token(run.execution)
    assert assert_recovery(run.event, job, "ERR_VALIDATION", "validation", false) == run.recovered
    assert {cursor(run.event), effects(run.event)} == {0, 0}
  end

  defp assert_shared_bound(run, started) do
    deadline = :atomics.get(run.execution.meta.ack_deadline, 1)
    assert (deadline - started) in 30_000..31_000
    assert (System.monotonic_time(:millisecond) - deadline) in 0..1_500
  end

  defp configured_reader,
    do: Application.fetch_env!(:ticketing, SanitizingObanEngine)[Oban].read_evidence

  defp lose_ack_reply do
    Application.put_env(:ticketing, LossyRepo, %{owner: self(), lost: :atomics.new(1, [])})
  end

  # Zero is open, a positive value is the admitted worker and a negative one its closer.
  defp admission(job), do: :atomics.get(job.meta.ack_deadline, 2)

  # The producer itself terminates the task, which then exits with :shutdown.
  defp producer_stop(job),
    do: :ok = Oban.Notifier.notify(Oban, :signal, %{action: "pkill", job_id: job.id})

  # Reports each started execution and halts it at the given point.
  defp halt_worker(point) do
    id = {__MODULE__, make_ref()}
    started = [:oban, :job, :start]
    events = [started, [:ticketing, :repo, :query]]
    :ok = :telemetry.attach_many(id, events, &__MODULE__.reach/4, {self(), point})
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def reach([:oban, :job, :start], _, %{job: job}, {owner, point}) do
    send(owner, {:started, self(), job})
    Process.put({__MODULE__, :halt}, {owner, job})
    if point == :before_perform, do: halt()
  end

  # The first governed read follows admission and precedes the claim.
  def reach([_, :repo, :query], _, %{query: query}, {_owner, :before_claim}) do
    if Process.get({__MODULE__, :halt}) && query =~ ~s("outbox_events"), do: halt()
  end

  def reach(_, _, _, _), do: :ok

  def halt do
    {owner, job} = Process.get({__MODULE__, :halt})
    send(owner, {:halted, self(), job})
    Process.sleep(:infinity)
  end

  # Fails the discard before commit. The sequence counts writes that rolled back.
  defp fail_discard(org, mode) do
    name = "discard_fault_" <> String.replace(org, "-", "")

    on_exit(fn ->
      owner_ddl([
        "DROP TRIGGER IF EXISTS #{name} ON oban_jobs",
        "DROP FUNCTION IF EXISTS #{name}()",
        "DROP SEQUENCE IF EXISTS #{name}_attempts"
      ])
    end)

    owner_ddl([
      "CREATE SEQUENCE #{name}_attempts",
      ~s(GRANT USAGE, SELECT ON SEQUENCE #{name}_attempts TO "#{Repo.config()[:username]}"),
      """
      CREATE FUNCTION #{name}() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        attempt bigint := nextval('#{name}_attempts');
      BEGIN
        IF attempt = 1 OR '#{mode}' = 'sustained' THEN
          RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'private-conflict-marker';
        END IF;
        RETURN NEW;
      END $$
      """,
      """
      CREATE TRIGGER #{name} AFTER UPDATE OF state ON oban_jobs
      FOR EACH ROW WHEN (NEW.args->>'tenant' = '#{org}' AND NEW.state = 'discarded')
      EXECUTE FUNCTION #{name}()
      """
    ])

    name <> "_attempts"
  end

  defp discard_attempts(sequence) do
    %{rows: [[count]]} =
      Repo.query!("SELECT CASE WHEN is_called THEN last_value ELSE 0 END FROM #{sequence}")

    count
  end

  defp abnormal_end(:effect, reason), do: fn -> Process.exit(self(), reason) end

  defp abnormal_end(point, reason) do
    {state, result} =
      case point do
        :recovery -> {"recovery_required", {:error, {:permanent, "ERR_VALIDATION"}}}
        :delivery -> {"delivered", :ok}
        :release -> {"pending", {:error, :retryable}}
      end

    fn ->
      after_commit(state, fn -> Process.exit(self(), reason) end)
      result
    end
  end

  # Runs once after the rolled-back delivery, before the recovery transaction.
  defp before_recovery(run) do
    id = {__MODULE__, make_ref()}
    event = [:ticketing, :repo, :query]
    :ok = :telemetry.attach(id, event, &__MODULE__.run_after_rollback/4, {self(), id, run})
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def run_after_rollback(_, _, %{query: "rollback"}, {worker, id, run}) when worker == self() do
    :telemetry.detach(id)
    run.()
    send(worker, :before_recovery)
  end

  def run_after_rollback(_, _, _, _), do: :ok

  # Runs once in this worker when the commit that follows the given transition returns.
  defp after_commit(state, run) do
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        [:ticketing, :repo, :query],
        &__MODULE__.run_after_commit/4,
        {self(), id, state, run}
      )
  end

  def run_after_commit(_, _, %{query: query} = metadata, {worker, id, state, run})
      when worker == self() do
    cond do
      String.starts_with?(query, ~s(UPDATE "outbox_events")) and
          transition?(query, metadata.params, state) ->
        Process.put(:transitioned, true)

      query == "commit" and Process.get(:transitioned) ->
        :telemetry.detach(id)
        run.()

      true ->
        :ok
    end
  end

  def run_after_commit(_, _, _, _), do: :ok

  defp transition?(query, params, state), do: query =~ "'#{state}'" or state in params

  defp failed(job),
    do: %{job | unsaved_error: %{kind: :error, reason: :fixture, stacktrace: []}}

  defp shutdown(job) do
    error = Oban.PerformError.exception({job.worker, {:cancel, :shutdown}})
    %{job | unsaved_error: %{kind: :error, reason: error, stacktrace: []}}
  end

  # The acknowledgement deadline is fixed by its first writer.
  defp expire_in(job, milliseconds) do
    deadline = System.monotonic_time(:millisecond) + milliseconds
    :ok = :atomics.put(job.meta.ack_deadline, 1, deadline)
  end

  defp token(job), do: job.meta["execution_token"]

  # Fixture state

  defp seed(_event, _job, :never_claimed, _token), do: :ok

  defp seed(event, job, history, token) do
    lease = if history == :live_lease, do: 100, else: -1

    in_org(event.org_id, fn ->
      Repo.query!(
        """
        UPDATE outbox_events
        SET state = 'claimed', claim_generation = 1, attempt_count = 1, claim_job_id = $1,
            claim_job_attempt = $2, claim_execution_token = $3,
            claimed_at_utc = now() AT TIME ZONE 'UTC' - interval '20 seconds',
            lease_expires_at_utc = now() AT TIME ZONE 'UTC' + $4 * interval '1 second'
        """,
        [job.id, job.attempt, Ecto.UUID.dump!(token), lease]
      )

      if history == :released do
        Repo.query!("""
        UPDATE outbox_events
        SET state = 'pending', lease_expires_at_utc = NULL,
            retry_released_at_utc = now() AT TIME ZONE 'UTC',
            retry_not_before_utc = now() AT TIME ZONE 'UTC'
        """)
      end
    end)
  end

  defp seed_effect(event) do
    in_org(event.org_id, fn ->
      Repo.query!(
        "INSERT INTO delivery_recovery_test_effects (org_id, event_id) VALUES ($1, $2)",
        Enum.map([event.org_id, event.outbox_event_id], &Ecto.UUID.dump!/1)
      )
    end)
  end

  defp recover_fixture(event, source, retryable) do
    custody = %{
      "version" => 1,
      "org_id" => event.org_id,
      "outbox_event_id" => event.outbox_event_id,
      "cycle" => 1,
      "source" => source,
      "status" => "pending"
    }

    Repo.query!(
      """
      UPDATE outbox_events
      SET state = 'recovery_required', recovery_required_at_utc = now() AT TIME ZONE 'UTC',
          last_error_code = 'ERR_VALIDATION', last_error_category = 'validation',
          last_error_retryable = $1, blocked_head_alert_custody = $2
      """,
      [retryable, custody]
    )
  end

  defp expire_lease(org) do
    in_org(org, fn ->
      Repo.query!("""
      UPDATE outbox_events SET lease_expires_at_utc = now() AT TIME ZONE 'UTC' - interval '1 second'
      """)
    end)
  end

  # Models a server backend that still holds the stream after its client is gone.
  defp hold_stream(event) do
    owner = self()

    holder =
      spawn_link(fn ->
        hold = fn ->
          Repo.query!("SELECT 1 FROM outbox_stream_cursors FOR UPDATE")
          Repo.query!("SELECT 1 FROM outbox_events FOR UPDATE")
          send(owner, :stream_held)

          receive do
            {:commit, finish} -> finish.()
          end
        end

        # The hold can outlast the default 15-second checkout.
        in_org(event.org_id, hold, timeout: :infinity)
      end)

    assert_receive :stream_held, 2_000
    holder
  end

  defp locked_state(event) do
    in_org(event.org_id, fn ->
      %{rows: [[sequence]]} =
        Repo.query!("SELECT last_delivered_sequence FROM outbox_stream_cursors FOR UPDATE")

      %{rows: [[state]]} = Repo.query!("SELECT state FROM outbox_events FOR UPDATE")
      {state, sequence}
    end)
  end

  defp fail_transition(org, state) do
    event_trigger(org, "BEFORE UPDATE", state, "", """
    RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'private-conflict-marker';
    """)
  end

  # A deferred trigger runs inside COMMIT while both row locks are still held.
  defp stall_commit(org) do
    event_trigger(org, "AFTER UPDATE", "delivered", "DEFERRABLE INITIALLY DEFERRED", """
    PERFORM pg_sleep(2.4);
    """)
  end

  defp event_trigger(org, timing, state, deferral, body) do
    name = "recovery_fault_" <> String.replace(org, "-", "")
    constraint = if deferral == "", do: "", else: "CONSTRAINT"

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
        #{body}
        RETURN NEW;
      END $$
      """,
      """
      CREATE #{constraint} TRIGGER #{name} #{timing} ON outbox_events #{deferral}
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

    :ok
  end

  # Authorization

  defp evidence_reads do
    [
      {OutboxEvent, :read_acknowledgement_evidence},
      {OutboxStreamCursor, :lock_acknowledgement_evidence}
    ]
  end

  defp read(resource, action, tenant, context) do
    resource
    |> Ash.Query.for_read(action, %{},
      tenant: tenant,
      actor: nil,
      authorize?: true,
      context: context
    )
    |> Ash.read_one()
  end

  defp transact_read(resource, action, tenant) do
    with {:ok, result} <-
           Ash.transact(resource, fn -> read(resource, action, tenant, %{}) end, tenant: tenant),
         do: result
  end

  defp update(event, action, arguments, context) do
    Ash.update(event, arguments,
      action: action,
      tenant: event.org_id,
      actor: nil,
      authorize?: true,
      context: context
    )
  rescue
    error -> {:error, error}
  end

  defp recovery_arguments(job),
    do: %{generation: 1, token: token(job), code: "ERR_VALIDATION"}

  defp read_evidence(reader) do
    capabilities = Application.fetch_env!(:ticketing, SanitizingObanEngine)

    Application.put_env(
      :ticketing,
      SanitizingObanEngine,
      put_in(capabilities, [Oban, :read_evidence], reader)
    )
  end

  # Observation

  defp observe_ack, do: observe([[:ticketing, :outbox, :queue_acknowledgement]])

  defp observe_lock_hold,
    do: observe([[:ticketing, :outbox, :lock_hold], [:ticketing, :outbox, :lock_hold_alert]])

  defp observe(events) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach_many(id, events, &__MODULE__.forward/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  def forward([_, _, :queue_acknowledgement], _, %{action: action, outcome: outcome}, owner),
    do: send(owner, {:ack, self(), action, outcome})

  def forward([_, _, name], measurements, metadata, owner),
    do: send(owner, {name, measurements, metadata})

  defp stored(job), do: Repo.get!(Job, job.id)

  defp event_state(event) do
    in_org(event.org_id, fn ->
      case Repo.query!("SELECT to_jsonb(outbox_events) FROM outbox_events").rows do
        [[row]] -> row
        [] -> nil
      end
    end)
  end

  defp cursor(event),
    do: scalar(event, "SELECT last_delivered_sequence FROM outbox_stream_cursors")

  defp effects(event), do: scalar(event, "SELECT count(*) FROM delivery_recovery_test_effects")

  defp scalar(event, sql) do
    in_org(event.org_id, fn ->
      %{rows: [[value]]} = Repo.query!(sql)
      value
    end)
  end

  defp seconds(state, first, last) do
    NaiveDateTime.diff(
      NaiveDateTime.from_iso8601!(state[last]),
      NaiveDateTime.from_iso8601!(state[first])
    )
  end

  defp assert_error(error, event, code, category, retryable) do
    assert Enum.sort(Map.keys(error)) == @error_fields
    assert error["code"] == code
    assert error["category"] == category
    assert error["retryable"] == retryable
    assert error["request_id"] == event.request_id
    assert error["occurred_at"] =~ ~r/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z\z/
  end

  defp assert_recovery(event, job, code, category, retryable) do
    state = event_state(event)
    assert state["state"] == "recovery_required"
    assert state["claim_generation"] == 1
    assert state["claim_execution_token"] == token(job)
    assert state["last_error_code"] == code
    assert state["last_error_category"] == category
    assert state["last_error_retryable"] == retryable
    assert state["recovery_required_at_utc"] == state["last_error_at_utc"]
    assert is_binary(state["recovery_required_at_utc"])

    assert state["blocked_head_alert_custody"] == %{
             "version" => 1,
             "org_id" => event.org_id,
             "outbox_event_id" => event.outbox_event_id,
             "cycle" => 1,
             "source" => "owning_worker",
             "status" => "pending"
           }

    state
  end

  defp assert_unrecovered(event, state) do
    row = event_state(event)
    assert row["state"] == state
    assert row["recovery_required_at_utc"] == nil
    assert row["blocked_head_alert_custody"] == nil
  end

  defp assert_cleared_context do
    assert %{rows: [[nil, 0, true, false, false]]} =
             Repo.query!("""
             SELECT NULLIF(current_setting('app.current_org_id', true), ''),
                    (SELECT count(*) FROM outbox_events), relforcerowsecurity,
                    rolbypassrls, rolsuper
             FROM pg_class CROSS JOIN pg_roles
             WHERE pg_class.oid = 'public.outbox_events'::regclass AND rolname = current_user
             """)
  end

  defp in_org(org, fun, opts \\ []) do
    assert {:ok, result} =
             Repo.transaction(
               fn ->
                 TenantContext.put_current_org!(org)
                 fun.()
               end,
               opts
             )

    result
  end

  defp cleanup(org) do
    in_org(org, fn ->
      Repo.delete_all(from job in Job, where: fragment("?->>'tenant' = ?", job.args, ^org))

      for table <- ~w(delivery_recovery_test_effects outbox_events outbox_dedupe_keys
                      outbox_stream_cursors),
          do: Repo.query!("DELETE FROM #{table}")
    end)
  end
end

defmodule Ticketing.Outbox.OutboxEvent do
  @moduledoc """
  The immutable event envelope and mutable delivery evidence for one tenant event.
  """

  use Ash.Resource,
    domain: Ticketing.Outbox,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  import Ash.Expr, only: [expr: 1]

  require Ash.Query
  require Logger

  alias Ash.Error.Unknown
  alias Ash.Error.Unknown.UnknownError
  alias AshOban.Errors.{CancelJob, SnoozeJob}

  alias Ticketing.Outbox.{
    DeliveryBackoff,
    DeliveryEntry,
    OutboxStreamCursor,
    SanitizingObanEngine
  }

  postgres do
    repo Ticketing.Repo
    table "outbox_events"

    migration_defaults created_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")",
                       updated_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")"

    migration_types claim_generation: :bigint, claim_job_id: :bigint, ordering_sequence: :bigint

    custom_indexes do
      index [:org_id, :state, :lease_expires_at_utc]
      index [:org_id, :state, :pending_head_deadline_at_utc]
    end

    check_constraints do
      check_constraint :outbox_event_id, "outbox_events_id_v7",
        check: "uuid_extract_version(outbox_event_id) IS NOT DISTINCT FROM 7"

      check_constraint :cloud_event_id, "outbox_events_cloud_event_id_v7",
        check: "uuid_extract_version(cloud_event_id) IS NOT DISTINCT FROM 7"

      check_constraint :state, "outbox_events_state_valid",
        check: "state IN ('pending', 'claimed', 'delivered', 'recovery_required')"

      check_constraint :claim_generation, "outbox_events_claim_generation_nonnegative",
        check: "claim_generation >= 0"

      check_constraint :attempt_count, "outbox_events_attempt_count_nonnegative",
        check: "attempt_count >= 0"

      check_constraint :ordering_sequence, "outbox_events_ordering_sequence_positive",
        check: "ordering_sequence >= 1"

      check_constraint :dedupe_window_seconds, "outbox_events_dedupe_window_positive",
        check: "dedupe_window_seconds >= 1"

      check_constraint :dedupe_key_sha256, "outbox_events_dedupe_digest_format",
        check: "dedupe_key_sha256 ~ '^[0-9a-f]{64}$'"

      check_constraint :ordering_key_sha256, "outbox_events_ordering_digest_format",
        check: "ordering_key_sha256 ~ '^[0-9a-f]{64}$'"

      check_constraint :registry_version_sha, "outbox_events_registry_digest_format",
        check: "registry_version_sha ~ '^[0-9a-f]{64}$'"

      check_constraint :retention_deadline_at_utc,
                       "outbox_events_retention_deadline_after_event_time",
                       check: "retention_deadline_at_utc > event_time_utc"
    end

    custom_statements do
      statement :tenant_rls do
        code? true

        up ~S'''
        execute("ALTER TABLE outbox_events ENABLE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_events FORCE ROW LEVEL SECURITY")
        execute("""
        CREATE POLICY tenant_context_isolation ON outbox_events
        FOR ALL
        USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        """)
        '''

        down """
        execute("DROP POLICY IF EXISTS tenant_context_isolation ON outbox_events")
        execute("ALTER TABLE outbox_events NO FORCE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_events DISABLE ROW LEVEL SECURITY")
        """
      end
    end
  end

  oban do
    list_tenants []

    triggers do
      trigger :deliver_event do
        action :deliver_event
        read_action :read_for_delivery_recovery
        worker_read_action :read_for_delivery_recovery
        on_error :reject_delivery_recovery
        scheduler_cron false
        worker_module_name Ticketing.Outbox.Jobs.DeliverEventWorker
        scheduler_module_name Ticketing.Outbox.Jobs.DeliverEventScheduler
        use_tenant_from_record? false
        queue :integrations
        max_attempts 7
        # Leave one second for timer dispatch within the approved 50-second phase.
        timeout 49_000
        actor_persister :none
        on_error_fails_job? true
        trigger_once? false
        shared_context [:job]
        backoff fn %Oban.Job{attempt: attempt} -> DeliveryBackoff.delay(attempt) end
      end
    end
  end

  @envelope_fields ~w(
    outbox_event_id cloud_event_id specversion source event_type event_time_utc
    datacontenttype topic registry_version_sha trace_id request_id data
    dedupe_key_sha256 dedupe_window_seconds dedupe_active_until_utc
    ordering_key_sha256 ordering_sequence retention_deadline_at_utc
  )a

  @delivery_fields [
    :request_id,
    :state,
    :ordering_key_sha256,
    :ordering_sequence,
    :claim_generation,
    :source,
    :event_type
  ]

  @evidence_fields [
    :request_id,
    :state,
    :ordering_key_sha256,
    :ordering_sequence,
    :claim_execution_token,
    :claimed_at_utc,
    :lease_expires_at_utc,
    :retry_released_at_utc,
    :retry_not_before_utc,
    :last_error_code,
    :last_error_retryable,
    :blocked_head_alert_custody,
    :recovery_required_at_utc
  ]

  # Alert custody records which governed path committed the disposition.
  @owning_worker "owning_worker"
  @periodic_reconciler "periodic_reconciler"

  # LOCKS-1 row_lock_for_update design budget.
  @lock_hold_limit 2_000

  actions do
    action :deliver_event do
      description "Admit a tenant-bound delivery job and claim its pending stream head."
      public? false
      run &__MODULE__.deliver/2
    end

    read :read_for_claim do
      description "Read one event within a tenant-bound delivery transaction."
      public? false
    end

    update :claim_pending do
      description "Bind a pending event to one fetched execution and its original lease."
      public? false
      accept []
      action_select @delivery_fields
      atomic_upgrade_with :read_for_claim
      require_atomic? true

      argument :generation, :integer, allow_nil?: false
      argument :token, :uuid, allow_nil?: false
      argument :job_id, :integer, allow_nil?: false
      argument :job_attempt, :integer, allow_nil?: false
      argument :job_attempted_at, :utc_datetime_usec, allow_nil?: false

      change filter(
               expr(
                 state == "pending" and is_nil(lease_expires_at_utc) and
                   claim_generation == ^arg(:generation) and
                   (is_nil(claim_execution_token) or claim_execution_token != ^arg(:token)) and
                   (is_nil(claim_job_id) or claim_job_id == ^arg(:job_id))
               )
             )

      change atomic_update(:state, expr("claimed"))
      change atomic_update(:claim_generation, expr(claim_generation + 1))
      change atomic_update(:attempt_count, expr(attempt_count + 1))
      change atomic_update(:claim_execution_token, expr(^arg(:token)))
      change atomic_update(:claim_job_id, expr(^arg(:job_id)))
      change atomic_update(:claim_job_attempt, expr(^arg(:job_attempt)))
      change atomic_update(:claim_job_attempted_at_utc, expr(^arg(:job_attempted_at)))

      change atomic_update(
               :claimed_at_utc,
               expr(fragment("(statement_timestamp() AT TIME ZONE 'UTC')"))
             )

      change atomic_update(
               :lease_expires_at_utc,
               expr(
                 fragment("((statement_timestamp() + interval '120 seconds') AT TIME ZONE 'UTC')")
               )
             )
    end

    update :deliver_claim do
      description "Record delivery under the original live execution and generation."
      public? false
      accept []
      action_select [:outbox_event_id, :org_id]
      atomic_upgrade_with :read_for_claim
      require_atomic? true

      argument :generation, :integer, allow_nil?: false
      argument :token, :uuid, allow_nil?: false

      change filter(
               expr(
                 state == "claimed" and claim_generation == ^arg(:generation) and
                   claim_execution_token == ^arg(:token) and
                   lease_expires_at_utc > fragment("(clock_timestamp() AT TIME ZONE 'UTC')")
               )
             )

      change atomic_update(:state, expr("delivered"))

      change atomic_update(
               :delivered_at_utc,
               expr(fragment("(clock_timestamp() AT TIME ZONE 'UTC')"))
             )
    end

    update :release_claim do
      description "Release the original live claim for ordinary retry of the same job."
      public? false
      accept []
      action_select [:outbox_event_id, :org_id]
      atomic_upgrade_with :read_for_claim
      require_atomic? true

      argument :generation, :integer, allow_nil?: false
      argument :token, :uuid, allow_nil?: false
      argument :retry_delay, :integer, allow_nil?: false, constraints: [min: 1]

      change filter(
               expr(
                 state == "claimed" and claim_generation == ^arg(:generation) and
                   claim_execution_token == ^arg(:token) and claim_job_attempt < 7 and
                   lease_expires_at_utc > fragment("(clock_timestamp() AT TIME ZONE 'UTC')")
               )
             )

      change atomic_update(:state, expr("pending"))
      change atomic_update(:lease_expires_at_utc, expr(nil))

      change atomic_update(
               :retry_released_at_utc,
               expr(fragment("(statement_timestamp() AT TIME ZONE 'UTC')"))
             )

      change atomic_update(
               :retry_not_before_utc,
               expr(
                 datetime_add(
                   fragment("(statement_timestamp() AT TIME ZONE 'UTC')"),
                   ^arg(:retry_delay),
                   :second
                 )
               )
             )

      change atomic_update(:last_error_code, expr("ERR_UNAVAILABLE"))
      change atomic_update(:last_error_category, expr("unavailable"))
      change atomic_update(:last_error_retryable, expr(true))

      change atomic_update(
               :last_error_at_utc,
               expr(fragment("(statement_timestamp() AT TIME ZONE 'UTC')"))
             )
    end

    update :recover_claim do
      description "Commit a permanent handler failure and its blocked-head alert intent."
      public? false
      accept []
      action_select [:outbox_event_id, :org_id]
      # The shared recovery change verifies the live execution before the fenced write.
      require_atomic? false

      argument :generation, :integer, allow_nil?: false
      argument :token, :uuid, allow_nil?: false
      argument :code, :string, allow_nil?: false

      change fn changeset, _context ->
        fence = Map.take(changeset.arguments, [:generation, :token])
        recover(changeset, fence, %{code: changeset.arguments[:code], retryable: false})
      end
    end

    read :read_acknowledgement_evidence do
      description "Read the event of the engine's verified acknowledgement callback."
      public? false
      transaction? true
      prepare &__MODULE__.prepare_evidence/2
    end

    read :read_for_delivery_recovery do
      description "Read the referenced event on primary for a validated delivery execution."
      public? false
      transaction? true
      prepare &DeliveryEntry.prepare/2
      pagination keyset?: true, required?: false
    end

    update :reject_delivery_recovery do
      description "Commit final recovery for the owning live execution and reject any other."
      public? false
      accept []
      require_atomic? false
      atomic_upgrade? false
      change &DeliveryEntry.reject_recovery/2
    end

    create :persist_pending do
      description "Persist the immutable envelope in the governed enqueue transaction."
      public? false
      accept []
      action_select @envelope_fields
      argument :envelope, :map, allow_nil?: false

      change fn changeset, _context ->
        envelope = Ash.Changeset.get_argument(changeset, :envelope)
        Ash.Changeset.force_change_attributes(changeset, Map.take(envelope, @envelope_fields))
      end
    end
  end

  policies do
    policy action([
             :deliver_event,
             :read_for_delivery_recovery,
             :read_for_claim,
             :claim_pending,
             :deliver_claim,
             :release_claim,
             :recover_claim
           ]) do
      authorize_if AshOban.Checks.AshObanInteraction
    end

    policy action(:reject_delivery_recovery) do
      forbid_unless AshOban.Checks.AshObanInteraction
      # Only the fenced recovery change sets this, after verifying the execution.
      authorize_if context_equals([:private, :verified_recovery?], true)
    end

    policy action(:read_acknowledgement_evidence) do
      access_type :strict

      authorize_if matches(
                     "the engine verified this acknowledgement",
                     &SanitizingObanEngine.verified_evidence?/2
                   )
    end

    policy action(:persist_pending) do
      forbid_unless context_equals([:private, :outbox_interaction?], true)

      authorize_if matches(
                     "actor belongs to the outbox tenant",
                     &Ticketing.Outbox.tenant_actor?/2
                   )
    end
  end

  multitenancy do
    strategy :attribute
    attribute :org_id
    global? false
  end

  attributes do
    attribute :org_id, :uuid_v7 do
      allow_nil? false
      writable? false
      primary_key? true
    end

    attribute :outbox_event_id, :uuid_v7 do
      allow_nil? false
      writable? false
      primary_key? true
    end

    attribute :cloud_event_id, :uuid_v7 do
      allow_nil? false
      writable? false
    end

    attribute :specversion, :string do
      allow_nil? false
      writable? false
    end

    attribute :source, :string do
      allow_nil? false
      writable? false
    end

    attribute :event_type, :string do
      allow_nil? false
      writable? false
    end

    attribute :event_time_utc, :utc_datetime_usec do
      allow_nil? false
      writable? false
    end

    attribute :datacontenttype, :string do
      allow_nil? false
      writable? false
    end

    attribute :topic, :string do
      allow_nil? false
      writable? false
    end

    attribute :registry_version_sha, :string do
      allow_nil? false
      writable? false
      constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
    end

    attribute :trace_id, :string do
      allow_nil? false
      writable? false
    end

    attribute :request_id, :string do
      allow_nil? false
      writable? false
    end

    attribute :data, :map do
      select_by_default? false
      allow_nil? false
      writable? false
    end

    attribute :dedupe_key_sha256, :string do
      allow_nil? false
      writable? false
      constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
    end

    attribute :dedupe_window_seconds, :integer do
      allow_nil? false
      writable? false
      constraints min: 1
    end

    attribute :dedupe_active_until_utc, :utc_datetime_usec do
      allow_nil? false
      writable? false
    end

    attribute :ordering_key_sha256, :string do
      allow_nil? false
      writable? false
      constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
    end

    attribute :ordering_sequence, :integer do
      allow_nil? false
      writable? false
      constraints min: 1
    end

    attribute :retention_deadline_at_utc, :utc_datetime_usec do
      allow_nil? false
      writable? false
    end

    attribute :state, :string do
      allow_nil? false
      default "pending"
      constraints match: ~r/\A(?:pending|claimed|delivered|recovery_required)\z/
    end

    attribute :claim_generation, :integer do
      allow_nil? false
      default 0
      constraints min: 0
    end

    # The token and generation fence claim ownership. The job tuple is diagnostic.
    attribute :claim_execution_token, :uuid

    attribute :claim_job_id, :integer

    attribute :claim_job_attempt, :integer

    attribute :claim_job_attempted_at_utc, :utc_datetime_usec

    attribute :claimed_at_utc, :utc_datetime_usec

    attribute :lease_expires_at_utc, :utc_datetime_usec

    attribute :attempt_count, :integer do
      allow_nil? false
      default 0
      constraints min: 0
    end

    attribute :delivered_at_utc, :utc_datetime_usec

    attribute :recovery_required_at_utc, :utc_datetime_usec

    attribute :pending_head_deadline_at_utc, :utc_datetime_usec do
      writable? false
    end

    attribute :retry_released_at_utc, :utc_datetime_usec

    attribute :retry_not_before_utc, :utc_datetime_usec

    attribute :blocked_head_alert_custody, :map

    attribute :last_error_code, :string

    attribute :last_error_category, :string

    attribute :last_error_at_utc, :utc_datetime_usec

    attribute :last_error_retryable, :boolean

    attribute :created_at_utc, :utc_datetime_usec do
      allow_nil? false
      writable? false
      generated? true
    end

    attribute :updated_at_utc, :utc_datetime_usec do
      allow_nil? false
      writable? false
      generated? true
    end
  end

  @doc false
  def claim_execution(%Oban.Job{
        meta: %{"execution_token" => token},
        id: id,
        attempt: attempt,
        attempted_at: %DateTime{} = attempted_at
      })
      when is_binary(token) and is_integer(id) and id > 0 and is_integer(attempt) and attempt > 0 do
    case Ash.Type.cast_input(:uuid, token) do
      {:ok, ^token} ->
        {:ok, %{token: token, job_id: id, job_attempt: attempt, job_attempted_at: attempted_at}}

      _invalid ->
        :error
    end
  end

  def claim_execution(_job), do: :error

  @doc false
  def deliver(
        %{context: %{private: %{ash_oban?: true}, ash_oban: %{job: job}} = context},
        %{actor: nil, tenant: org}
      ) do
    with {:ok, execution} <- claim_execution(job),
         {:ok, %{org_id: ^org} = refs} <- SanitizingObanEngine.delivery_identity(job),
         :ok <- admit_execution(job) do
      context = put_in(context, [:private, :outbox_interaction?], true)
      opts = [tenant: org, actor: nil, authorize?: true, context: context]

      claim_and_deliver(refs, execution, opts)
    else
      # This process does not own the fetch. It performs no governed work, and the
      # engine refuses its acknowledgement while the owner is alive.
      :not_admitted -> {:error, SnoozeJob.exception(snooze_for: 30)}
      _invalid -> {:error, CancelJob.exception(reason: :invalid_delivery_identity)}
    end
  rescue
    error ->
      if function_exported?(Mix, :env, 0) and Mix.env() == :test and
           System.get_env("CI") == "true" do
        IO.puts(:stderr, "TICK-144 deliver exception")
      end

      delivery_error(error, "ERR_INTERNAL")
  end

  def deliver(_input, _context),
    do: {:error, CancelJob.exception(reason: :invalid_delivery_identity)}

  defp admit_execution(job) do
    with :error <- SanitizingObanEngine.admit_delivery(job), do: :not_admitted
  end

  defp claim_and_deliver(refs, execution, opts) do
    case Ash.transact(
           __MODULE__,
           fn -> claim_head(refs, execution, opts) end,
           Keyword.take(opts, [:tenant])
         )
         |> tap(fn
           {:ok, _} ->
             if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                  System.get_env("CI") == "true" do
               IO.puts(:stderr, "TICK-144 transaction ok")
             end

           _ ->
             :ok
         end) do
      {:ok, {:ok, :delivered}} ->
        :ok

      {:ok, {:ok, :recovery_required}} ->
        suppress_execution()

      {:ok, {:ok, :snooze}} ->
        {:error, SnoozeJob.exception(snooze_for: 30)}

      {:ok, {:ok, %__MODULE__{} = claimed}} ->
        if function_exported?(Mix, :env, 0) and Mix.env() == :test and
             System.get_env("CI") == "true" do
          IO.puts(:stderr, "TICK-144 dispatch entered")
        end

        finish_delivery(claimed, execution, opts)
        |> tap(fn
          {:error, _} ->
            if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                 System.get_env("CI") == "true" do
              IO.puts(:stderr, "TICK-144 dispatch error")
            end

          _ ->
            if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                 System.get_env("CI") == "true" do
              IO.puts(:stderr, "TICK-144 dispatch returned")
            end
        end)

      {:error, error} ->
        if function_exported?(Mix, :env, 0) and Mix.env() == :test and
             System.get_env("CI") == "true" do
          IO.puts(:stderr, "TICK-144 transaction")
        end

        delivery_error(error, "ERR_INTERNAL")
    end
  end

  # This counts the accepted cost of false-positive recovery. It does not show that
  # the handler would have succeeded. The counter carries no labels.
  defp suppress_execution do
    :telemetry.execute(
      [:ticketing, :outbox, :outbox_scheduled_execution_suppressed_total],
      %{count: 1},
      %{}
    )
  end

  defp claim_head(refs, execution, opts) do
    with {:ok, %__MODULE__{request_id: request_id} = event} when request_id == refs.request_id <-
           read_delivery_entry(opts)
           |> tap(fn
             {:error, _} ->
               if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                    System.get_env("CI") == "true" do
                 IO.puts(:stderr, "TICK-144 event read")
               end

             {:ok, %__MODULE__{}} ->
               if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                    System.get_env("CI") == "true" do
                 IO.puts(:stderr, "TICK-144 event read ok")
               end

             _ ->
               :ok
           end),
         {:ok, %OutboxStreamCursor{} = cursor} <-
           OutboxStreamCursor
           |> Ash.Query.filter(ordering_key_sha256 == ^event.ordering_key_sha256)
           |> Ash.Query.for_read(:read_for_outbox, %{}, opts)
           |> Ash.read_one()
           |> tap(fn
             {:error, _} ->
               if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                    System.get_env("CI") == "true" do
                 IO.puts(:stderr, "TICK-144 cursor read")
               end

             {:ok, %OutboxStreamCursor{}} ->
               if function_exported?(Mix, :env, 0) and Mix.env() == :test and
                    System.get_env("CI") == "true" do
                 IO.puts(:stderr, "TICK-144 cursor read ok")
               end

             _ ->
               :ok
           end) do
      admit_head(event, cursor, execution, opts)
    else
      {:error, _} = error -> error
      _invalid -> {:error, :invalid_delivery_identity}
    end
  end

  defp read_delivery_entry(opts) do
    __MODULE__
    |> Ash.Query.for_read(:read_for_delivery_recovery, %{}, opts)
    |> Ash.Query.select(@delivery_fields)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp read_claim_event(refs, opts) do
    __MODULE__
    |> Ash.Query.filter(outbox_event_id == ^refs.event_id)
    |> Ash.Query.for_read(:read_for_claim, %{}, opts)
    |> Ash.Query.select(@delivery_fields)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp admit_head(%{state: "delivered"}, _cursor, _execution, _opts), do: {:ok, :delivered}

  defp admit_head(%{state: "recovery_required"}, _cursor, _execution, _opts),
    do: {:ok, :recovery_required}

  defp admit_head(%{ordering_sequence: sequence}, cursor, _execution, _opts)
       when sequence > cursor.last_delivered_sequence + 1,
       do: {:ok, :snooze}

  defp admit_head(%{state: "claimed"}, _cursor, _execution, _opts), do: {:ok, :snooze}

  defp admit_head(%{state: "pending"} = event, cursor, execution, opts)
       when event.ordering_sequence == cursor.last_delivered_sequence + 1 do
    arguments = Map.put(execution, :generation, event.claim_generation)

    Ash.update(event, arguments, Keyword.put(opts, :action, :claim_pending))
    |> tap(fn
      {:error, _} ->
        if function_exported?(Mix, :env, 0) and Mix.env() == :test and
             System.get_env("CI") == "true" do
          IO.puts(:stderr, "TICK-144 claim write")
        end

      {:ok, %__MODULE__{}} ->
        if function_exported?(Mix, :env, 0) and Mix.env() == :test and
             System.get_env("CI") == "true" do
          IO.puts(:stderr, "TICK-144 claim write ok")
        end

      _ ->
        :ok
    end)
  end

  defp admit_head(_event, _cursor, _execution, _opts), do: {:error, :stale_delivery}

  defp finish_delivery(claimed, execution, opts) do
    fence = %{token: execution.token, generation: claimed.claim_generation}

    observer = observe_lock_hold()

    result =
      Ash.transact(
        __MODULE__,
        fn ->
          with {:ok, _result} <-
                 Ticketing.Repo.query("SET LOCAL transaction_timeout = '1500ms'", [], log: false),
               {:ok, %OutboxStreamCursor{} = cursor} <- lock_cursor(claimed, opts),
               _acquired = send(observer, {:acquired, System.monotonic_time()}),
               {:ok, %__MODULE__{} = event} <- lock_live_claim(claimed, fence, opts),
               true <- event.ordering_sequence == cursor.last_delivered_sequence + 1,
               :ok <- dispatch_test_handler(event, opts),
               {:ok, _delivered} <-
                 Ash.update(event, fence, Keyword.put(opts, :action, :deliver_claim)),
               {:ok, _advanced} <-
                 Ash.update(
                   cursor,
                   %{sequence: event.ordering_sequence},
                   Keyword.put(opts, :action, :acknowledge_delivery)
                 ) do
            {:ok, :delivered}
          else
            {:error, :handler_retry} -> {:error, UnknownError.exception(error: :handler_retry)}
            {:error, {:permanent, _} = error} -> {:error, UnknownError.exception(error: error)}
            {:error, _} = error -> error
            _failure -> {:error, :delivery_rejected}
          end
        end,
        Keyword.take(opts, [:tenant])
      )

    send(observer, {:finished, hold_outcome(result), System.monotonic_time()})

    case result do
      {:ok, {:ok, :delivered}} ->
        :ok

      {:error, %UnknownError{error: {:permanent, code}}} ->
        recover_delivery(claimed, code, fence, opts)

      {:error, %UnknownError{error: :handler_retry}} ->
        retry_delivery(claimed, execution, fence, opts)

      {:error, error} ->
        delivery_error(error, "ERR_UNAVAILABLE")
    end
  end

  defp lock_cursor(event, opts) do
    OutboxStreamCursor
    |> Ash.Query.filter(ordering_key_sha256 == ^event.ordering_key_sha256)
    |> Ash.Query.for_read(:read_for_outbox, %{}, opts)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp lock_live_claim(claimed, fence, opts) do
    with {:ok, %__MODULE__{} = locked} <-
           read_claim_event(%{event_id: claimed.outbox_event_id}, opts),
         {:ok, %__MODULE__{} = live} <-
           __MODULE__
           |> Ash.Query.filter(
             outbox_event_id == ^locked.outbox_event_id and state == "claimed" and
               claim_execution_token == ^fence.token and claim_generation == ^fence.generation and
               lease_expires_at_utc > fragment("(clock_timestamp() AT TIME ZONE 'UTC')")
           )
           |> Ash.Query.for_read(:read_for_claim, %{}, opts)
           |> Ash.Query.select(@delivery_fields)
           |> Ash.read_one() do
      {:ok, live}
    else
      {:error, _} = error -> error
      _failure -> {:error, :stale_delivery}
    end
  end

  defp retry_delivery(claimed, %{job_attempt: attempt}, fence, opts) when attempt in 1..6 do
    arguments = Map.put(fence, :retry_delay, (DeliveryBackoff.base(attempt) * 11) |> div(10))

    result =
      Ash.transact(
        __MODULE__,
        fn ->
          Ash.update(claimed, arguments, Keyword.put(opts, :action, :release_claim))
        end,
        Keyword.take(opts, [:tenant])
      )

    case result do
      {:error, error} -> delivery_error(error, "ERR_UNAVAILABLE")
      {:ok, _} -> {:error, delivery_failure("ERR_UNAVAILABLE")}
    end
  end

  # The last attempt keeps its lease for the generated final-error recovery.
  defp retry_delivery(_claimed, _execution, _fence, _opts),
    do: {:error, delivery_failure("ERR_UNAVAILABLE")}

  defp recover_delivery(claimed, code, fence, opts) do
    arguments = Map.put(fence, :code, code)

    case Ash.update(claimed, arguments, Keyword.put(opts, :action, :recover_claim)) do
      {:ok, _recovered} -> {:error, delivery_failure(code)}
      {:error, error} -> delivery_error(error, "ERR_UNAVAILABLE")
    end
  end

  @doc false
  # Every owning-worker recovery uses this fence. State, evidence and alert intent
  # change in one statement. No match leaves the row unchanged and returns stale.
  def recover(changeset, %{token: token, generation: generation}, %{code: code} = error) do
    {:ok, category} = SanitizingObanEngine.error_category(code)

    changeset
    |> Ash.Changeset.filter(
      expr(
        state == "claimed" and claim_generation == ^generation and
          claim_execution_token == ^token and
          lease_expires_at_utc > fragment("(clock_timestamp() AT TIME ZONE 'UTC')")
      )
    )
    |> Ash.Changeset.atomic_update(
      state: expr("recovery_required"),
      recovery_required_at_utc: expr(fragment("(statement_timestamp() AT TIME ZONE 'UTC')")),
      last_error_at_utc: expr(fragment("(statement_timestamp() AT TIME ZONE 'UTC')"))
    )
    |> Ash.Changeset.force_change_attributes(%{
      last_error_code: code,
      last_error_category: category,
      last_error_retryable: error.retryable,
      blocked_head_alert_custody: alert_intent(changeset.data, @owning_worker)
    })
  end

  # Tenant, event and delivery cycle key the intent. T0-02A has one cycle per event.
  defp alert_intent(event, source) do
    %{
      "version" => 1,
      "org_id" => event.org_id,
      "outbox_event_id" => event.outbox_event_id,
      "cycle" => 1,
      "source" => source,
      "status" => "pending"
    }
  end

  @doc false
  def prepare_evidence(query, _context) do
    # The policy rejects a caller without a verified callback before any query.
    case SanitizingObanEngine.evidence_identity() do
      %{event_id: event_id} -> Ash.Query.filter(query, outbox_event_id == ^event_id)
      nil -> Ash.Query.filter(query, false)
    end
  end

  @doc """
  Classifies the committed outcome of one acknowledged execution for the queue engine.

  The engine calls this with an identity it has verified. The locking reread takes the
  stream cursor before the event and waits for any transaction that holds them. It
  returns after releasing both locks. Anything it cannot establish is `:unknown`.
  """
  def read_evidence(%{org_id: org} = identity, timeout) do
    opts = [tenant: org, actor: nil, authorize?: true]

    # An enclosing transaction could hold an older view of either row.
    if identity == SanitizingObanEngine.evidence_identity() and timeout > 0 and
         not Ash.DataLayer.in_transaction?(__MODULE__) do
      __MODULE__
      |> Ash.transact(fn -> lock_evidence(opts, timeout) end, tenant: org)
      |> classify_locked(identity)
    else
      :unknown
    end
  rescue
    _unverified -> :unknown
  end

  defp classify_locked({:ok, {:ok, event, cursor}}, identity),
    do: classify_evidence(event, cursor, identity)

  defp classify_locked(_unverified, _identity), do: :unknown

  defp lock_evidence(opts, timeout) do
    data_layer = %{data_layer: %{timeout: timeout}}

    with {:ok, %OutboxStreamCursor{} = cursor} <-
           OutboxStreamCursor
           |> Ash.Query.for_read(:lock_acknowledgement_evidence, %{}, opts)
           |> Ash.Query.set_context(data_layer)
           |> Ash.read_one(),
         {:ok, %__MODULE__{} = event} <-
           __MODULE__
           |> Ash.Query.for_read(:read_acknowledgement_evidence, %{}, opts)
           |> Ash.Query.set_context(data_layer)
           |> Ash.Query.select(@evidence_fields)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(),
         true <- event.ordering_key_sha256 == cursor.ordering_key_sha256 do
      {:ok, event, cursor}
    else
      _unverified -> {:error, :unverified_evidence}
    end
  end

  defp classify_evidence(%{request_id: stored}, _cursor, %{request_id: expected})
       when stored != expected,
       do: :unknown

  # The engine confirmed that the queue row still carries this token. A later claim
  # needs a later fetch, so a different claim token means this execution committed none.
  defp classify_evidence(%{claim_execution_token: claim}, _cursor, %{execution_token: token} = id)
       when claim != token,
       do: unclaimed_evidence(id)

  # A claim cannot exist for an execution whose admission closed before entry.
  defp classify_evidence(_event, _cursor, %{phase: :closed}), do: :unknown

  defp classify_evidence(%{state: "recovery_required"} = event, _cursor, _identity),
    do: recovery_evidence(event)

  defp classify_evidence(%{state: "delivered"} = event, cursor, _identity) do
    if cursor.last_delivered_sequence >= event.ordering_sequence, do: retryable(), else: :unknown
  end

  defp classify_evidence(%{state: "pending"} = event, _cursor, _identity) do
    if released?(event), do: retryable(), else: :unknown
  end

  # The locking read followed the end of the only worker that could write. Delivery,
  # release and recovery each change this state, so its claim proves they aborted.
  defp classify_evidence(%{state: "claimed"}, _cursor, _identity), do: retryable()

  defp unclaimed_evidence(%{phase: :closed, branch: :cancel}), do: :unknown
  defp unclaimed_evidence(%{phase: phase}) when phase in [:closed, :entered], do: retryable()
  defp unclaimed_evidence(_identity), do: :unknown

  defp recovery_evidence(%{blocked_head_alert_custody: custody} = event) do
    cond do
      custody == alert_intent(event, @owning_worker) and event.last_error_retryable == false ->
        {:ok, :committed_recovery, %{code: event.last_error_code, retryable: false}}

      custody == alert_intent(event, @owning_worker) and event.last_error_retryable ->
        {:ok, :ordinary, %{code: event.last_error_code, retryable: true}}

      # Periodic disposition classifies nothing for the worker. The retained lease and
      # release timing must separately prove how the original execution ended.
      custody == alert_intent(event, @periodic_reconciler) and
          (released_before_disposition?(event) or unresolved_at_disposition?(event)) ->
        retryable()

      true ->
        :unknown
    end
  end

  # A committed release clears the lease and stamps its timing after the claim.
  defp released?(event) do
    is_nil(event.lease_expires_at_utc) and not is_nil(event.retry_not_before_utc) and
      released_since_claim?(event)
  end

  defp released_since_claim?(%{retry_released_at_utc: nil}), do: false

  defp released_since_claim?(event),
    do: DateTime.compare(event.retry_released_at_utc, event.claimed_at_utc) != :lt

  defp released_before_disposition?(event) do
    released?(event) and
      DateTime.compare(event.retry_released_at_utc, event.recovery_required_at_utc) != :gt
  end

  # Disposition of a claimed head keeps the original lease, which must have expired.
  # Release timing from an earlier claim can remain on the row.
  defp unresolved_at_disposition?(%{lease_expires_at_utc: nil}), do: false

  defp unresolved_at_disposition?(event) do
    not released_since_claim?(event) and
      DateTime.compare(event.lease_expires_at_utc, event.recovery_required_at_utc) != :gt
  end

  defp retryable, do: {:ok, :ordinary, %{code: "ERR_UNAVAILABLE", retryable: true}}

  # The observer outlives the worker. It reports a duration only for a confirmed end.
  # It is unsupervised because it holds no state worth restarting and always ends
  # with the worker or its report.
  defp observe_lock_hold do
    worker = self()

    spawn(fn ->
      monitor = Process.monitor(worker)

      receive do
        {:acquired, started} -> await_lock_release(monitor, started, @lock_hold_limit)
        {:finished, _outcome, _finished} -> :ok
        {:DOWN, ^monitor, _, _, _} -> :ok
      end
    end)
  end

  defp await_lock_release(monitor, started, limit) do
    receive do
      {:finished, :unconfirmed, _finished} -> lock_hold(:unconfirmed, %{count: 1})
      {:finished, outcome, finished} -> confirmed_lock_hold(outcome, finished - started, limit)
      {:DOWN, ^monitor, _, _, _} -> lock_hold(:unconfirmed, %{count: 1})
    after
      limit ->
        lock_hold_alert(:in_progress)
        await_lock_release(monitor, started, :infinity)
    end
  end

  defp confirmed_lock_hold(outcome, native, limit) do
    duration = System.convert_time_unit(native, :native, :millisecond)
    # A finite limit means the in-progress alert has not fired.
    if limit != :infinity and duration > @lock_hold_limit, do: lock_hold_alert(outcome)
    lock_hold(outcome, %{count: 1, duration_ms: duration})
  end

  defp lock_hold(outcome, measurements),
    do: :telemetry.execute([:ticketing, :outbox, :lock_hold], measurements, %{outcome: outcome})

  defp lock_hold_alert(outcome) do
    Logger.warning("Outbox delivery lock hold exceeded #{@lock_hold_limit} ms")
    :telemetry.execute([:ticketing, :outbox, :lock_hold_alert], %{count: 1}, %{outcome: outcome})
  end

  # Only a commit reply or this module's own rollback confirms the transaction end.
  defp hold_outcome({:ok, _}), do: :committed

  defp hold_outcome({:error, %UnknownError{error: reason}})
       when reason == :handler_retry or (is_tuple(reason) and elem(reason, 0) == :permanent),
       do: :aborted

  defp hold_outcome(_uncertain), do: :unconfirmed

  # The fixture module is loaded by ExUnit after application compilation.
  if Mix.env() == :test do
    @handlers [
      {{"ticketing.event.published.v1", "/test/outbox/delivery-claim"},
       Ticketing.Outbox.DeliveryClaimTest.Handler},
      {{"ticketing.event.published.v1", "/test/outbox/delivery-recovery"},
       Ticketing.Outbox.DeliveryRecoveryTest.Handler}
    ]
  else
    @handlers []
  end

  defp dispatch_test_handler(event, opts) do
    case List.keyfind(@handlers, {event.event_type, event.source}, 0) do
      {_key, module} ->
        deliver = Function.capture(module, :deliver, 2)

        case deliver.(event, opts) do
          :ok -> :ok
          {:error, :retryable} -> {:error, :handler_retry}
          {:error, {:permanent, code}} -> permanent_failure(code)
          {:error, %Ash.Error.Unknown{}} = error -> error
          _rejected -> {:error, :invalid_handler_result}
        end

      nil ->
        # JIP §15: a missing handler is a permanent configuration failure.
        {:error, {:permanent, "ERR_UNAVAILABLE"}}
    end
  end

  defp permanent_failure(code) do
    case SanitizingObanEngine.error_category(code) do
      {:ok, _category} -> {:error, {:permanent, code}}
      :error -> {:error, :invalid_handler_result}
    end
  end

  defp delivery_error(error, fallback) do
    if concurrency_conflict?(error) do
      {:error,
       delivery_failure(%{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"})}
    else
      {:error, delivery_failure(fallback)}
    end
  end

  defp concurrency_conflict?(%Postgrex.Error{postgres: %{pg_code: code}}),
    do: code in ["40P01", "40001"]

  # AshPostgres can wrap Postgrex errors as formatted Splode errors. Match only
  # the driver header, never the database message or the SQL text.
  defp concurrency_conflict?(%UnknownError{error: message}) when is_binary(message),
    do: Regex.match?(~r/\A\*\* \(Postgrex\.Error\) \S+ (40P01|40001) \([a-z_]+\)/, message)

  defp concurrency_conflict?(%{errors: errors}) when is_list(errors),
    do: Enum.any?(errors, &concurrency_conflict?/1)

  defp concurrency_conflict?(_), do: false

  defp delivery_failure(code) do
    trace = %Splode.Stacktrace{stacktrace: []}
    error = UnknownError.exception(error: code, stacktrace: trace)
    Unknown.exception(errors: [error], stacktrace: trace)
  end

  identities do
    identity :unique_stream_sequence, [:org_id, :ordering_key_sha256, :ordering_sequence]
  end
end

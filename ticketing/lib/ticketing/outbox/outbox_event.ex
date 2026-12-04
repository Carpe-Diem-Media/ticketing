defmodule Ticketing.Outbox.OutboxEvent do
  @moduledoc """
  The immutable event envelope and mutable delivery evidence for one tenant event.
  """

  use Ash.Resource,
    domain: Ticketing.Outbox,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias Ticketing.Outbox.{DeliveryBackoff, DeliveryEntry}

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

  actions do
    action :deliver_event do
      description "Validate a generated delivery job and read its referenced event in one tenant."
      public? false
      run &DeliveryEntry.run/2
    end

    read :read_for_delivery_recovery do
      description "Read the referenced event on primary for a validated delivery execution."
      public? false
      transaction? true
      prepare &DeliveryEntry.prepare/2
      pagination keyset?: true, required?: false
    end

    update :reject_delivery_recovery do
      description "Reject recovery until the owning-worker transition is implemented."
      public? false
      accept []
      require_atomic? false
      atomic_upgrade? false
      transaction? false
      change &DeliveryEntry.reject_recovery/2
    end

    create :persist_pending do
      description "Persist the immutable envelope in the governed enqueue transaction."
      public? false
      accept []
      argument :envelope, :map, allow_nil?: false

      change fn changeset, _context ->
        envelope = Ash.Changeset.get_argument(changeset, :envelope)
        Ash.Changeset.force_change_attributes(changeset, Map.take(envelope, @envelope_fields))
      end
    end
  end

  policies do
    policy action([:deliver_event, :read_for_delivery_recovery]) do
      authorize_if AshOban.Checks.AshObanInteraction
    end

    policy action(:reject_delivery_recovery) do
      forbid_if always()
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

  identities do
    identity :unique_stream_sequence, [:org_id, :ordering_key_sha256, :ordering_sequence]
  end
end

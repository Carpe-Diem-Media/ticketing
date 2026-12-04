defmodule Ticketing.Outbox.OutboxDedupeKey do
  @moduledoc """
  A tenant reservation for one event-type and dedupe digest pair.
  """

  use Ash.Resource,
    domain: Ticketing.Outbox,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    repo Ticketing.Repo
    table "outbox_dedupe_keys"

    migration_defaults created_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")",
                       updated_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")"

    custom_indexes do
      index [:org_id, :active_until_utc]
    end

    check_constraints do
      check_constraint :dedupe_key_sha256, "outbox_dedupe_keys_digest_format",
        check: "dedupe_key_sha256 ~ '^[0-9a-f]{64}$'"

      check_constraint :reserved_outbox_event_id, "outbox_dedupe_keys_event_id_v7",
        check: "uuid_extract_version(reserved_outbox_event_id) IS NOT DISTINCT FROM 7"
    end

    custom_statements do
      statement :tenant_rls do
        code? true

        up ~S'''
        execute("ALTER TABLE outbox_dedupe_keys ENABLE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_dedupe_keys FORCE ROW LEVEL SECURITY")
        execute("""
        CREATE POLICY tenant_context_isolation ON outbox_dedupe_keys
        FOR ALL
        USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        """)
        '''

        down """
        execute("DROP POLICY IF EXISTS tenant_context_isolation ON outbox_dedupe_keys")
        execute("ALTER TABLE outbox_dedupe_keys NO FORCE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_dedupe_keys DISABLE ROW LEVEL SECURITY")
        """
      end
    end
  end

  actions do
    create :reserve do
      description "Reserve a dedupe key or replace its expired reservation."
      public? false
      accept [:reserved_outbox_event_id]
      argument :event_type, :string, allow_nil?: false
      argument :window_seconds, :integer, allow_nil?: false, constraints: [min: 1]

      argument :dedupe_key_sha256, :string do
        allow_nil? false
        constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
      end

      upsert? true
      upsert_fields [:reserved_outbox_event_id]

      # The incoming row's generated timestamp is PostgreSQL transaction time.
      upsert_condition expr(active_until_utc <= upsert_conflict(:created_at_utc))

      change set_attribute(:event_type, arg(:event_type))
      change set_attribute(:dedupe_key_sha256, arg(:dedupe_key_sha256))

      # Ash's now() is a BEAM timestamp in AshSql. Use the same database clock
      # as the incoming row's created_at_utc default.
      change atomic_set(
               :active_until_utc,
               expr(
                 datetime_add(
                   fragment("(transaction_timestamp() AT TIME ZONE 'UTC')"),
                   ^arg(:window_seconds),
                   :second
                 )
               )
             )

      change atomic_update(:active_until_utc, expr(upsert_conflict(:active_until_utc)))
    end

    read :read_for_outbox do
      description "Inspect reservations within the private tenant context."
      public? false
      transaction? true
    end
  end

  policies do
    policy action([:reserve, :read_for_outbox]) do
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

    attribute :event_type, :string do
      allow_nil? false
      writable? false
      primary_key? true
    end

    attribute :dedupe_key_sha256, :string do
      allow_nil? false
      writable? false
      primary_key? true
      constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
    end

    attribute :active_until_utc, :utc_datetime_usec do
      allow_nil? false
    end

    attribute :reserved_outbox_event_id, :uuid_v7 do
      allow_nil? false
    end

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
end

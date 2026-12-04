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

  # Governed actions are added with their concurrency and authorization rules.
  actions do
    defaults []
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

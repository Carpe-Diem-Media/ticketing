defmodule Ticketing.Outbox.OutboxStreamCursor do
  @moduledoc """
  The durable sequence allocation and delivery cursor for one tenant stream.
  """

  use Ash.Resource,
    domain: Ticketing.Outbox,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query

  alias Ticketing.Outbox.{OutboxEvent, SanitizingObanEngine}

  postgres do
    repo Ticketing.Repo
    table "outbox_stream_cursors"

    migration_defaults created_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")",
                       updated_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")"

    migration_types last_enqueued_sequence: :bigint, last_delivered_sequence: :bigint

    check_constraints do
      check_constraint :ordering_key_sha256, "outbox_stream_cursors_digest_format",
        check: "ordering_key_sha256 ~ '^[0-9a-f]{64}$'"

      check_constraint :last_enqueued_sequence, "outbox_stream_cursors_enqueued_positive",
        check: "last_enqueued_sequence >= 1"

      check_constraint :last_delivered_sequence, "outbox_stream_cursors_delivered_range",
        check: "last_delivered_sequence BETWEEN 0 AND last_enqueued_sequence"
    end

    custom_statements do
      statement :tenant_rls do
        code? true

        up ~S'''
        execute("ALTER TABLE outbox_stream_cursors ENABLE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_stream_cursors FORCE ROW LEVEL SECURITY")
        execute("""
        CREATE POLICY tenant_context_isolation ON outbox_stream_cursors
        FOR ALL
        USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        """)
        '''

        down """
        execute("DROP POLICY IF EXISTS tenant_context_isolation ON outbox_stream_cursors")
        execute("ALTER TABLE outbox_stream_cursors NO FORCE ROW LEVEL SECURITY")
        execute("ALTER TABLE outbox_stream_cursors DISABLE ROW LEVEL SECURITY")
        """
      end
    end
  end

  actions do
    create :allocate_sequence do
      description "Allocate the next sequence for a tenant stream."
      public? false
      accept []

      argument :ordering_key_sha256, :string do
        allow_nil? false
        constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
      end

      upsert? true
      upsert_fields []

      change set_attribute(:ordering_key_sha256, arg(:ordering_key_sha256))
      change set_attribute(:last_enqueued_sequence, 1)
      change atomic_update(:last_enqueued_sequence, expr(last_enqueued_sequence + 1))
    end

    update :acknowledge_delivery do
      description "Advance delivery by one allocated sequence using compare-and-swap."
      public? false
      accept []
      require_atomic? true
      atomic_upgrade_with :read_for_outbox

      argument :sequence, :integer do
        allow_nil? false
        constraints min: 1
      end

      change filter(
               expr(
                 last_delivered_sequence == ^arg(:sequence) - 1 and
                   last_enqueued_sequence >= ^arg(:sequence)
               )
             )

      change atomic_update(:last_delivered_sequence, expr(^arg(:sequence)))
    end

    read :read_for_outbox do
      description "Read cursors within the private tenant context."
      public? false
      transaction? true
    end

    read :lock_acknowledgement_evidence do
      description "Lock the stream of the engine's verified acknowledgement callback."
      public? false
      transaction? true
      prepare build(lock: :for_update)
      prepare before_action(&__MODULE__.scope_evidence/2)
    end
  end

  policies do
    policy action(:lock_acknowledgement_evidence) do
      access_type :strict

      authorize_if matches(
                     "the engine verified this acknowledgement",
                     &SanitizingObanEngine.verified_evidence?/2
                   )
    end

    policy action(:allocate_sequence) do
      forbid_unless context_equals([:private, :outbox_interaction?], true)

      authorize_if matches(
                     "actor belongs to the outbox tenant",
                     &Ticketing.Outbox.tenant_actor?/2
                   )
    end

    policy action([:acknowledge_delivery, :read_for_outbox]) do
      forbid_unless context_equals([:private, :outbox_interaction?], true)

      authorize_if AshOban.Checks.AshObanInteraction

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

  @doc false
  # The verified event selects the stream. The caller cannot name one.
  def scope_evidence(query, _context) do
    event =
      OutboxEvent
      |> Ash.Query.for_read(:read_acknowledgement_evidence, %{},
        tenant: query.tenant,
        actor: nil,
        authorize?: true
      )
      |> Ash.Query.select([:ordering_key_sha256])
      |> Ash.read_one()

    case event do
      {:ok, %OutboxEvent{ordering_key_sha256: key}} ->
        Ash.Query.filter(query, ordering_key_sha256 == ^key)

      _missing ->
        Ash.Query.filter(query, false)
    end
  end

  attributes do
    attribute :org_id, :uuid_v7 do
      allow_nil? false
      writable? false
      primary_key? true
    end

    attribute :ordering_key_sha256, :string do
      allow_nil? false
      writable? false
      primary_key? true
      constraints min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/
    end

    attribute :last_enqueued_sequence, :integer do
      allow_nil? false
      constraints min: 1
    end

    attribute :last_delivered_sequence, :integer do
      allow_nil? false
      default 0
      constraints min: 0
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

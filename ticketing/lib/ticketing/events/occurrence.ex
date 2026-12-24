defmodule Ticketing.Events.Occurrence do
  @moduledoc """
  One scheduled run of an Event, with its own capacity, venue and admission window.

  T0 creates root Occurrences only. The database keeps the parent and supersession
  columns null.
  """

  use Ash.Resource,
    domain: Ticketing.Events,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Ash.Error.Changes.InvalidAttribute
  alias Ticketing.Events.Actions.CreateOccurrence

  @kinds ["main", "session", "workshop", "addon", "vip_area", "other"]
  @inventory_modes ["ga_capacity", "seated", "table_seated", "standing_zone", "mixed"]
  @reentry_policies ["none", "allowed", "scan_out_required"]
  @scan_authorities ["edge", "online"]
  @stale_behaviors ["deny", "warn", "accept_provisional"]
  @statuses [
    "scheduled",
    "sales_open",
    "sales_closed",
    "postponed",
    "rescheduled",
    "cancel_pending",
    "cancelled",
    "completed"
  ]

  # EVT-2 contract pattern. The two anchors also reject a trailing newline.
  @timezone ~r/\A[A-Za-z_]+\/[A-Za-z_]+(?:\/[A-Za-z_]+)?\z/

  @input [
    :event_id,
    :occurrence_kind,
    :timezone,
    :starts_at_utc,
    :ends_at_utc,
    :check_in_open_at_utc,
    :check_in_close_at_utc,
    :check_out_open_at_utc,
    :check_out_close_at_utc,
    :reentry_policy,
    :scan_preferred_authority,
    :scan_max_offline_age_seconds,
    :scan_duplicate_grace_seconds,
    :scan_stale_behavior,
    :sales_open_at_utc,
    :sales_close_at_utc,
    :capacity_max,
    :inventory_mode,
    :workshops_require_primary_access,
    :standalone_allowed,
    :venue,
    :depth_level
  ]

  in_list = fn values -> Enum.map_join(values, ", ", &"'#{&1}'") end

  postgres do
    repo Ticketing.Repo
    table "occurrences"

    migration_types depth_level: :integer,
                    scan_max_offline_age_seconds: :integer,
                    scan_duplicate_grace_seconds: :integer,
                    capacity_max: :integer,
                    version: :integer,
                    lock_version: :integer

    migration_defaults created_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")",
                       updated_at_utc: "fragment(\"(now() AT TIME ZONE 'utc')\")"

    references do
      reference :event,
        name: "occurrences_event_fkey",
        match_with: [org_id: :org_id],
        on_delete: :nothing,
        on_update: :nothing
    end

    custom_indexes do
      index [:org_id, :event_id], all_tenants?: true, name: "occurrences_org_id_event_id_index"
    end

    check_constraints do
      check_constraint :depth_level, "occurrences_root_shape_valid",
        check:
          "depth_level = 0 AND num_nonnulls(parent_occurrence_id, cached_parent_status, parent_state_fingerprint, parent_sovereignty_verified_at_utc, supersedes_occurrence_id, superseded_by_occurrence_id) = 0"

      check_constraint :occurrence_kind, "occurrences_kind_valid",
        check: "occurrence_kind IN (#{in_list.(@kinds)})"

      check_constraint :timezone, "occurrences_timezone_valid",
        check: "timezone ~ '^[A-Za-z_]+/[A-Za-z_]+(/[A-Za-z_]+)?$'"

      check_constraint :check_in_open_at_utc, "occurrences_check_in_window_valid",
        check: "check_in_open_at_utc <= check_in_close_at_utc"

      check_constraint :reentry_policy, "occurrences_reentry_policy_valid",
        check: "reentry_policy IN (#{in_list.(@reentry_policies)})"

      check_constraint :check_out_open_at_utc, "occurrences_check_out_window_valid",
        check:
          "CASE WHEN reentry_policy = 'scan_out_required' THEN num_nulls(check_out_open_at_utc, check_out_close_at_utc) = 0 AND check_out_open_at_utc <= check_out_close_at_utc ELSE num_nonnulls(check_out_open_at_utc, check_out_close_at_utc) = 0 END"

      check_constraint :scan_preferred_authority, "occurrences_scan_preferred_authority_valid",
        check: "scan_preferred_authority IN (#{in_list.(@scan_authorities)})"

      check_constraint :scan_max_offline_age_seconds, "occurrences_scan_max_offline_age_valid",
        check: "scan_max_offline_age_seconds BETWEEN 0 AND 604800"

      check_constraint :scan_duplicate_grace_seconds, "occurrences_scan_duplicate_grace_valid",
        check: "scan_duplicate_grace_seconds BETWEEN 0 AND 300"

      check_constraint :scan_stale_behavior, "occurrences_scan_stale_behavior_valid",
        check: "scan_stale_behavior IN (#{in_list.(@stale_behaviors)})"

      check_constraint :capacity_max, "occurrences_capacity_max_valid",
        check: "capacity_max BETWEEN 1 AND 200000"

      check_constraint :inventory_mode, "occurrences_inventory_mode_valid",
        check: "inventory_mode IN (#{in_list.(@inventory_modes)})"

      check_constraint :status, "occurrences_status_valid",
        check: "status IN (#{in_list.(@statuses)})"

      check_constraint :venue, "occurrences_venue_valid", check: "jsonb_typeof(venue) = 'object'"

      check_constraint :version, "occurrences_versions_valid",
        check: "version >= 1 AND lock_version >= 1"
    end

    custom_statements do
      statement :tenant_rls do
        code? true

        up ~S'''
        execute("ALTER TABLE occurrences ENABLE ROW LEVEL SECURITY")
        execute("ALTER TABLE occurrences FORCE ROW LEVEL SECURITY")
        execute("""
        CREATE POLICY tenant_context_isolation ON occurrences
        FOR ALL
        USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        """)
        '''

        down """
        execute("DROP POLICY IF EXISTS tenant_context_isolation ON occurrences")
        execute("ALTER TABLE occurrences NO FORCE ROW LEVEL SECURITY")
        execute("ALTER TABLE occurrences DISABLE ROW LEVEL SECURITY")
        """
      end
    end
  end

  actions do
    defaults []

    create :create do
      public? false
      transaction? true
      accept @input

      validate one_of(:occurrence_kind, @kinds)
      validate one_of(:inventory_mode, @inventory_modes)
      validate one_of(:reentry_policy, @reentry_policies)
      validate one_of(:scan_preferred_authority, @scan_authorities)
      validate one_of(:scan_stale_behavior, @stale_behaviors)
      validate attribute_equals(:depth_level, 0)

      # EVT-2 forbids every primary-access bypass until a later contract adds the flow.
      validate attribute_equals(:workshops_require_primary_access, true)
      validate attribute_equals(:standalone_allowed, false)

      validate present([:check_out_open_at_utc, :check_out_close_at_utc]) do
        where attribute_equals(:reentry_policy, "scan_out_required")
      end

      validate compare(:check_out_open_at_utc, less_than_or_equal_to: :check_out_close_at_utc) do
        where present([:check_out_open_at_utc, :check_out_close_at_utc])
      end

      validate &__MODULE__.validate_storable/2

      change fn changeset, _context ->
        Ash.Changeset.force_change_attribute(changeset, :occurrence_id, Ash.UUIDv7.generate())
      end
    end

    read :read_for_occurrence_create do
      public? false
      argument :event_id, :uuid_v7, allow_nil?: false

      prepare build(select: [:org_id, :occurrence_id])
      filter expr(event_id == ^arg(:event_id))
    end
  end

  policies do
    policy action([:create, :read_for_occurrence_create]) do
      access_type :strict

      authorize_if matches(
                     "the domain authorized this Occurrence create",
                     &CreateOccurrence.authorized?/2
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
      primary_key? true
      allow_nil? false
      public? true
      writable? false
    end

    attribute :occurrence_id, :uuid_v7 do
      primary_key? true
      allow_nil? false
      public? true
      writable? false
    end

    attribute :event_id, :uuid_v7, allow_nil?: false, public?: true
    attribute :parent_occurrence_id, :uuid_v7, public?: true, writable?: false

    attribute :depth_level, :integer, allow_nil?: false, public?: true

    attribute :occurrence_kind, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    attribute :timezone, :string do
      allow_nil? false
      public? true
      constraints trim?: false, match: @timezone
    end

    attribute :starts_at_utc, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :ends_at_utc, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :check_in_open_at_utc, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :check_in_close_at_utc, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :check_out_open_at_utc, :utc_datetime_usec, public?: true
    attribute :check_out_close_at_utc, :utc_datetime_usec, public?: true

    attribute :reentry_policy, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    attribute :scan_preferred_authority, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    attribute :scan_max_offline_age_seconds, :integer do
      allow_nil? false
      public? true
      constraints min: 0, max: 604_800
    end

    attribute :scan_duplicate_grace_seconds, :integer do
      allow_nil? false
      public? true
      constraints min: 0, max: 300
    end

    attribute :scan_stale_behavior, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    attribute :sales_open_at_utc, :utc_datetime_usec, public?: true
    attribute :sales_close_at_utc, :utc_datetime_usec, public?: true

    attribute :capacity_max, :integer do
      allow_nil? false
      public? true
      constraints min: 1, max: 200_000
    end

    attribute :inventory_mode, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    attribute :workshops_require_primary_access, :boolean, allow_nil?: false, public?: true
    attribute :standalone_allowed, :boolean, allow_nil?: false, public?: true
    attribute :venue, :map, allow_nil?: false, public?: true

    attribute :status, :string do
      allow_nil? false
      public? true
      writable? false
      default "scheduled"
    end

    attribute :cached_parent_status, :string, public?: true, writable?: false
    attribute :parent_state_fingerprint, :string, public?: true, writable?: false

    attribute :parent_sovereignty_verified_at_utc, :utc_datetime_usec,
      public?: true,
      writable?: false

    attribute :supersedes_occurrence_id, :uuid_v7, public?: true, writable?: false
    attribute :superseded_by_occurrence_id, :uuid_v7, public?: true, writable?: false

    attribute :created_at_utc, :utc_datetime_usec do
      allow_nil? false
      public? true
      writable? false
      generated? true
    end

    attribute :updated_at_utc, :utc_datetime_usec do
      allow_nil? false
      public? true
      writable? false
      generated? true
    end

    attribute :version, :integer do
      allow_nil? false
      public? true
      writable? false
      default 1
    end

    attribute :lock_version, :integer do
      allow_nil? false
      public? true
      writable? false
      default 1
    end
  end

  relationships do
    belongs_to :event, Ticketing.Events.Event do
      source_attribute :event_id
      destination_attribute :event_id
      define_attribute? false
      allow_nil? false
    end
  end

  @doc false
  # Rejects input that PostgreSQL or the event payload cannot represent, so a caller
  # mistake never reaches the insert as a database error.
  def validate_storable(changeset, _context) do
    invalid =
      Enum.find(changeset.attributes, fn
        {:venue, venue} -> not json_object?(venue)
        {_name, %DateTime{year: year}} -> year not in 0..9999
        {_name, _value} -> false
      end)

    case invalid do
      nil -> :ok
      {name, _value} -> {:error, InvalidAttribute.exception(field: name, message: "is invalid")}
    end
  end

  defp json_object?(value), do: is_map(value) and not is_struct(value) and json?(value)

  defp json?(value) when is_number(value) or is_boolean(value) or is_nil(value), do: true
  defp json?(value) when is_binary(value), do: String.valid?(value) and value =~ ~r/\A[^\0]*\z/

  defp json?(value) when is_list(value),
    do: not List.improper?(value) and Enum.all?(value, &json?/1)

  defp json?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and json?(key) and json?(item) end)
  end

  defp json?(_value), do: false
end

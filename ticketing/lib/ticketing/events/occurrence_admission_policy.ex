defmodule Ticketing.Events.OccurrenceAdmissionPolicy.Seconds do
  @moduledoc false

  use Ash.Type

  # EVT-2 imposes no signed integer width. Use exact PostgreSQL numeric storage
  # and preserve integer values at the Ash boundary.
  @impl true
  def storage_type(_constraints), do: :decimal

  @impl true
  def cast_input(nil, _constraints), do: {:ok, nil}
  def cast_input(value, _constraints) when is_integer(value) and value >= 0, do: {:ok, value}
  def cast_input(_value, _constraints), do: :error

  @impl true
  def cast_stored(nil, _constraints), do: {:ok, nil}

  def cast_stored(%Decimal{} = value, constraints) do
    if Decimal.integer?(value),
      do: cast_input(Decimal.to_integer(value), constraints),
      else: :error
  end

  @impl true
  def dump_to_native(nil, _constraints), do: {:ok, nil}

  def dump_to_native(value, _constraints) when is_integer(value) and value >= 0 do
    {:ok, Decimal.new(value)}
  end

  def dump_to_native(_value, _constraints), do: :error
end

defmodule Ticketing.Events.OccurrenceAdmissionPolicy do
  @moduledoc "The organization's current limits for configuring future Occurrence check-in windows."

  use Ash.Resource,
    domain: Ticketing.Events,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Ticketing.Events.Actions.{CreateOccurrence, SetOccurrenceAdmissionPolicy}
  alias Ticketing.Events.OccurrenceAdmissionPolicy.Seconds

  postgres do
    repo Ticketing.Repo
    table "occurrence_admission_policies"

    check_constraints do
      check_constraint :max_check_in_early_seconds,
                       "occurrence_admission_policies_early_seconds_valid",
                       check:
                         "max_check_in_early_seconds >= 0 AND max_check_in_early_seconds < 'Infinity'::numeric AND scale(max_check_in_early_seconds) = 0"

      check_constraint :max_check_in_late_seconds,
                       "occurrence_admission_policies_late_seconds_valid",
                       check:
                         "max_check_in_late_seconds >= 0 AND max_check_in_late_seconds < 'Infinity'::numeric AND scale(max_check_in_late_seconds) = 0"
    end

    custom_statements do
      statement :tenant_rls do
        code? true

        up ~S'''
        execute("ALTER TABLE occurrence_admission_policies ENABLE ROW LEVEL SECURITY")
        execute("ALTER TABLE occurrence_admission_policies FORCE ROW LEVEL SECURITY")
        execute("""
        CREATE POLICY tenant_context_isolation ON occurrence_admission_policies
        FOR ALL
        USING (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        WITH CHECK (org_id = NULLIF(current_setting('app.current_org_id', true), '')::uuid)
        """)
        '''

        down """
        execute("DROP POLICY IF EXISTS tenant_context_isolation ON occurrence_admission_policies")
        execute("ALTER TABLE occurrence_admission_policies NO FORCE ROW LEVEL SECURITY")
        execute("ALTER TABLE occurrence_admission_policies DISABLE ROW LEVEL SECURITY")
        """
      end
    end
  end

  actions do
    defaults []

    create :set_occurrence_admission_policy do
      public? false
      transaction? true
      accept [:max_check_in_early_seconds, :max_check_in_late_seconds]
      upsert? true
      upsert_fields [:max_check_in_early_seconds, :max_check_in_late_seconds]
    end

    read :read_for_occurrence_create do
      public? false
      get? true
    end
  end

  policies do
    policy action(:set_occurrence_admission_policy) do
      authorize_if matches(
                     "the domain authorized this policy write",
                     &SetOccurrenceAdmissionPolicy.authorized_write?/2
                   )
    end

    policy action(:read_for_occurrence_create) do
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

    attribute :max_check_in_early_seconds, Seconds do
      allow_nil? false
      public? true
    end

    attribute :max_check_in_late_seconds, Seconds do
      allow_nil? false
      public? true
    end
  end
end

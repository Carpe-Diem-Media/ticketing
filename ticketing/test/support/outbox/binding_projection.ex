defmodule Ticketing.Outbox.BindingProjection do
  @moduledoc false

  # A read-only test projection exercises Ash's storage casts and reload without
  # adding a production read action ahead of the governed worker actions.
  use Ash.Resource,
    domain: Ticketing.Outbox.BindingProjection.Domain,
    data_layer: AshPostgres.DataLayer

  postgres do
    repo Ticketing.Repo
    table "outbox_events"
    migrate? false
  end

  actions do
    read :read do
      primary? true
      transaction? true
    end
  end

  multitenancy do
    strategy :attribute
    attribute :org_id
  end

  attributes do
    attribute :org_id, :uuid_v7, primary_key?: true, allow_nil?: false
    attribute :outbox_event_id, :uuid_v7, primary_key?: true, allow_nil?: false
    attribute :claim_generation, :integer
    attribute :claim_execution_token, :uuid
    attribute :claim_job_id, :integer
    attribute :claim_job_attempt, :integer
    attribute :claim_job_attempted_at_utc, :utc_datetime_usec
    attribute :last_error_retryable, :boolean
  end
end

defmodule Ticketing.Outbox.BindingProjection.Domain do
  @moduledoc false

  use Ash.Domain, otp_app: :ticketing, validate_config_inclusion?: false

  resources do
    resource Ticketing.Outbox.BindingProjection
  end
end

defmodule Ticketing.Outbox.GeneratedEnqueueFixture do
  @moduledoc false

  use Ash.Resource,
    domain: Ticketing.Outbox.GeneratedEnqueueFixture.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshOban]

  oban do
    triggers do
      trigger :probe do
        action :probe
        scheduler_cron false
        worker_module_name Ticketing.Outbox.GeneratedEnqueueFixture.Worker
        scheduler_module_name Ticketing.Outbox.GeneratedEnqueueFixture.Scheduler
        queue :integrations
        actor_persister :none
        on_error_fails_job? true
        trigger_once? false
      end
    end
  end

  actions do
    defaults [:read]

    action :probe do
      run fn _, _ -> :ok end
    end
  end

  attributes do
    uuid_primary_key :id
  end

  def trigger, do: AshOban.Info.oban_trigger(__MODULE__, :probe)
end

defmodule Ticketing.Outbox.GeneratedEnqueueFixture.Domain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Ticketing.Outbox.GeneratedEnqueueFixture
  end
end

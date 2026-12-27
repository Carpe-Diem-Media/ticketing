defmodule Ticketing.Outbox.AshObanCapabilityTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias __MODULE__.{Named, Unnamed}
  alias Ticketing.Outbox.Jobs.DeliverEventWorker
  alias Ticketing.Outbox.OutboxEvent

  defmodule FixtureDomain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  test "OBQC1-ASH-CAP-002 checks the loaded package and compiled entity profile" do
    assert Ticketing.QueueBuildProfile.verify()
    assert Code.ensure_loaded?(AshOban)
    assert function_exported?(AshOban, :build_trigger, 3)
    assert function_exported?(AshOban, :run_trigger, 3)
    assert AshOban.Verifiers.VerifyModuleNames in AshOban.verifiers()

    warnings = capture_io(:stderr, fn -> compile_fixture(Named, true) end)
    refute warnings =~ "AshOban.Verifiers.VerifyModuleNames"
    refute warnings =~ "do not have a configured"

    assert [%AshOban.Trigger{} = trigger] = AshOban.Info.oban_triggers(Named)
    assert [%AshOban.Schedule{} = schedule] = AshOban.Info.oban_scheduled_actions(Named)
    assert trigger.worker == Named.Worker
    assert trigger.scheduler_module_name == Named.Scheduler
    assert trigger.scheduler_cron == false
    refute Code.ensure_loaded?(Named.Scheduler)
    assert trigger.actor_persister == :none
    assert trigger.on_error_fails_job?
    refute trigger.trigger_once?
    assert schedule.worker_module_name == Named.ScheduledWorker
    assert function_exported?(Named.ScheduledWorker, :perform, 1)
    assert AshOban.Info.oban_list_tenants!(Named) == []
    worker = trigger.worker
    assert worker.backoff(%Oban.Job{attempt: 6}) == 3_600

    tenant = Ecto.UUID.generate()
    record = struct!(Named, id: Ecto.UUID.generate())
    job = AshOban.build_trigger(record, :capability, tenant: tenant)
    assert Ecto.Changeset.get_change(job, :args).tenant == tenant
  end

  test "qualification rejects missing and mismatched builds" do
    profile = Ticketing.QueueBuildProfile.profile()
    drift = put_in(profile, ["oban", "sources", "lib/oban/engines/basic.ex"], "unreviewed")
    refute Ticketing.QueueBuildProfile.verify(drift)
    refute Ticketing.QueueBuildProfile.verify(Map.delete(profile, "oban"))
    refute Ticketing.QueueBuildProfile.verify(put_in(profile, ["ash_oban", "version"], "unknown"))
  end

  test "the only registered AshOban resource has a direct tenant trigger and no fan-out" do
    resources =
      :ticketing
      |> Application.fetch_env!(:ash_domains)
      |> Enum.flat_map(&Ash.Domain.Info.resources/1)
      |> Enum.filter(&(AshOban in Spark.extensions(&1)))

    assert [OutboxEvent] = resources
    assert [trigger] = AshOban.Info.oban_triggers(OutboxEvent)
    assert trigger.worker == DeliverEventWorker
    assert trigger.scheduler_cron == false
    refute Code.ensure_loaded?(trigger.scheduler_module_name)
    assert AshOban.Info.oban_scheduled_actions(OutboxEvent) == []
    assert AshOban.Info.oban_list_tenants!(OutboxEvent) == []
  end

  test "OBQC1-ASH-CAP-002 detects the real verifier warning for an unnamed worker" do
    warning = capture_io(:stderr, fn -> compile_fixture(Unnamed, false) end)

    assert warning =~ "triggers do not have a configured worker_module_name"
    assert warning =~ inspect(Unnamed) <> ".capability"
  end

  defp compile_fixture(module, named?) do
    worker = Module.concat(module, Worker)
    scheduler = Module.concat(module, Scheduler)
    scheduled_worker = Module.concat(module, ScheduledWorker)

    name_worker =
      if named?, do: quote(do: worker_module_name(unquote(worker))), else: nil

    Code.compile_quoted(
      quote do
        defmodule unquote(module) do
          use Ash.Resource,
            domain: FixtureDomain,
            data_layer: Ash.DataLayer.Ets,
            extensions: [AshOban]

          attributes do
            uuid_primary_key :id
          end

          actions do
            defaults [:read]

            action :probe do
              run fn _, _ -> :ok end
            end
          end

          oban do
            list_tenants []

            triggers do
              trigger :capability do
                action :probe
                queue :integrations
                scheduler_cron false
                scheduler_module_name unquote(scheduler)
                unquote(name_worker)
                actor_persister :none
                on_error_fails_job? true
                trigger_once? false
                shared_context [:job]

                backoff fn %Oban.Job{attempt: attempt} ->
                  Enum.fetch!([15, 30, 60, 300, 900, 3_600], attempt - 1)
                end
              end
            end

            scheduled_actions do
              schedule :scheduled_capability, "* * * * *" do
                action :probe
                queue :integrations
                worker_module_name unquote(scheduled_worker)
              end
            end
          end
        end
      end
    )
  end
end

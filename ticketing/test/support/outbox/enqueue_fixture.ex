defmodule Ticketing.Outbox.EnqueueFixture do
  @moduledoc false

  alias Oban.Engines.Basic
  alias Ticketing.Outbox.{EventDescriptor, OutboxEvent}

  @collision_candidates 65_536

  defmodule LockKeyProbe do
    @moduledoc false

    def transaction(run, _opts), do: {:ok, run.()}

    def query("SELECT pg_try_advisory_xact_lock($1)", [key], _opts),
      do: throw({__MODULE__, key})
  end

  def input do
    org = Ash.UUIDv7.generate()

    contents =
      File.read!(
        Application.app_dir(:ticketing, "priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json")
      )

    registry = Jason.decode!(contents)
    type = "ticketing.event.published.v1"
    entry = registry["event_types"][type]

    {:ok, descriptor} =
      EventDescriptor.register(
        %{
          event_type: type,
          registry_source: entry["schema_governance"]["source"],
          topic: entry["topic"],
          required_data_keys: entry["required_data_keys"],
          dedupe_key_fields: entry["idempotency"]["dedupe_key"],
          dedupe_window_seconds: entry["idempotency"]["dedupe_window_days"] * 86_400,
          ordering_key_fields: entry["ordering"]["key"] || entry["ordering"]["ordering_key"],
          ordering_mode: :monotonic
        },
        registry
      )

    context = %{
      "org_id" => org,
      "trace_id" => Ash.UUIDv7.generate(),
      "request_id" => Ash.UUIDv7.generate(),
      "registry_version_sha" => :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower),
      "source" => "/test/outbox",
      "event_time_utc" => DateTime.utc_now()
    }

    payload = Map.new(descriptor.required_data_keys, &{&1, "fixture"})

    %{org: org, descriptor: descriptor, context: context, payload: payload}
  end

  def basic_collision(conf, winner_org, loser_org, unique) do
    probe = %{conf | repo: LockKeyProbe, get_dynamic_repo: nil}

    winner_keys =
      Map.new(1..@collision_candidates, fn candidate ->
        key_for(probe, winner_org, candidate, unique)
      end)

    # Basic hashes compiled Ecto DynamicExpr structs, which include their source
    # path and closures. Use the loaded Basic and stop at its actual SQL argument.
    Enum.find_value((@collision_candidates + 1)..(2 * @collision_candidates), fn candidate ->
      {key, loser_event} = key_for(probe, loser_org, candidate, unique)

      case Map.fetch(winner_keys, key) do
        {:ok, winner_event} -> {key, winner_event, loser_event}
        :error -> nil
      end
    end)
  end

  defp key_for(conf, org, candidate, unique) do
    event_id = Ash.UUIDv7.encode(<<0x01962A76C000::48, 7::4, 0::12, 2::2, candidate::62>>)
    record = %OutboxEvent{org_id: org, outbox_event_id: event_id}
    payload = %{version: 1, args: %{org_id: org, outbox_event_id: event_id}}

    changeset =
      AshOban.build_trigger(record, :deliver_event,
        tenant: org,
        action_arguments: %{ticketing_payload: payload},
        unique: unique
      )

    try do
      Basic.insert_job(conf, changeset, [])
      raise "Basic did not issue its uniqueness advisory-lock query"
    catch
      {LockKeyProbe, key} -> {key, event_id}
    end
  end
end

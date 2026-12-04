defmodule Ticketing.Outbox.EnqueueFixture do
  @moduledoc false

  alias Ticketing.Outbox.EventDescriptor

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
end

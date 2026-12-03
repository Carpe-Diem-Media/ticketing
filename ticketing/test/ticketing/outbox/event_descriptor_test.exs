defmodule Ticketing.Outbox.EventDescriptorTest do
  use ExUnit.Case, async: true

  alias Ticketing.Outbox.EventDescriptor

  @published_type "ticketing.event.published.v1"
  @archived_type "ticketing.event.archived.v1"
  @evt1_path Path.expand(
               "../../../../authority/contracts/EVT-1/extracted/EVT-1_Contract_v3.0.0.json",
               __DIR__
             )
  @evt1 @evt1_path |> File.read!() |> Jason.decode!()
  @registry @evt1
  @registry_sha @evt1_path
                |> File.read!()
                |> then(&:crypto.hash(:sha256, &1))
                |> Base.encode16(case: :lower)
  @context %{
    "org_id" => "org_00000000000000000000000001",
    "trace_id" => "trace-0001",
    "request_id" => "request-0001",
    "registry_version_sha" => @registry_sha
  }

  test "registers a static descriptor only when it matches EVT-1" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

    assert descriptor.event_type == @published_type
    assert descriptor.registry_source == "derived_from_ash_resource"
    assert descriptor.topic == "ticketing.event"
    assert descriptor.dedupe_window_seconds == 45 * 24 * 60 * 60
    assert descriptor.ordering_mode == :monotonic
  end

  test "rejects unknown event types with the canonical EVT error" do
    invalid = Map.put(descriptor(@published_type), :event_type, "ticketing.unknown.v1")

    assert {:error, :EVT_INVALID_TYPE} = EventDescriptor.register(invalid, @registry)
  end

  test "rejects identity fields repeated in context and payload" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

    payload = %{"event_id" => "event-0001", "version" => 3}
    context_with_identity_override = Map.put(@context, "event_id", "context-event-9999")

    assert {:error, :ERR_VALIDATION} =
             EventDescriptor.digests(descriptor, context_with_identity_override, payload)
  end

  test "rejects an uninstalled event type added by a fabricated registry" do
    event_type = "ticketing.forged.v1"
    descriptor = Map.put(descriptor(@published_type), :event_type, event_type)
    copied_entry = @registry["event_types"][@published_type]

    fabricated_registry = %{
      "event_types" => %{event_type => copied_entry},
      "event_envelope" => %{"extensions" => %{"required" => [], "field_rules" => %{}}}
    }

    assert {:error, :EVT_INVALID_TYPE} =
             EventDescriptor.register(descriptor, fabricated_registry)
  end

  test "rejects a directly constructed descriptor for an uninstalled type" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)
    forged_descriptor = %{descriptor | event_type: "ticketing.forged.v1"}
    payload = %{"event_id" => "event-0001", "version" => 3}

    assert {:error, :EVT_INVALID_TYPE} =
             EventDescriptor.digests(forged_descriptor, @context, payload)
  end

  test "rejects registry facts that differ from EVT-1" do
    descriptor = descriptor(@published_type)

    invalid_descriptors = [
      Map.put(descriptor, :registry_source, "explicit_json_schema"),
      Map.put(descriptor, :topic, "ticketing.other"),
      Map.update!(descriptor, :required_data_keys, &Enum.drop(&1, -1)),
      Map.update!(descriptor, :dedupe_key_fields, &Enum.reverse/1),
      Map.update!(descriptor, :dedupe_window_seconds, &(&1 + 1)),
      Map.update!(descriptor, :ordering_key_fields, &Enum.reverse/1)
    ]

    assert Enum.all?(invalid_descriptors, fn invalid ->
             EventDescriptor.register(invalid, @registry) == {:error, :EVT_INVALID_TYPE}
           end)
  end

  test "rejects a floating-point dedupe window during registration and revalidation" do
    invalid = Map.put(descriptor(@published_type), :dedupe_window_seconds, 3_888_000.0)
    assert {:error, :EVT_INVALID_TYPE} = EventDescriptor.register(invalid, @registry)
    assert {:ok, registered} = EventDescriptor.register(descriptor(@published_type), @registry)

    assert {:error, :EVT_INVALID_TYPE} =
             EventDescriptor.digests(
               %{registered | dedupe_window_seconds: 3_888_000.0},
               @context,
               %{"event_id" => "event-1", "version" => 3}
             )
  end

  test "rejects an unsupported ordering mode during registration" do
    invalid = Map.put(descriptor(@published_type), :ordering_mode, :lexicographic)

    assert {:error, :EVT_INVALID_TYPE} = EventDescriptor.register(invalid, @registry)
  end

  test "does not accept extra static fields such as production handlers" do
    invalid = Map.put(descriptor(@published_type), :handler, fn _event -> :ok end)

    assert {:error, :EVT_INVALID_TYPE} = EventDescriptor.register(invalid, @registry)
  end

  test "requires each runtime context identifier to meet the registry rule" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)
    payload = %{"event_id" => "event-0001", "version" => 1}

    for field <- ["org_id", "trace_id", "request_id"], value <- [nil, "", 42] do
      assert {:error, :EVT_CONTEXT_MISSING} =
               EventDescriptor.digests(descriptor, Map.put(@context, field, value), payload)
    end
  end

  test "requires the governing registry hash for new events" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)
    payload = %{"event_id" => "event-0001", "version" => 1}
    assert {:ok, _} = EventDescriptor.digests(descriptor, @context, payload)

    for hash <- [
          String.duplicate("a", 64),
          String.duplicate("0", 64),
          String.upcase(@registry_sha)
        ] do
      assert {:error, :EVT_CONTEXT_MISSING} =
               EventDescriptor.digests(
                 descriptor,
                 Map.put(@context, "registry_version_sha", hash),
                 payload
               )
    end
  end

  test "requires canonical envelope context and all required payload fields" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)
    payload = %{"event_id" => "event-0001", "version" => 1}

    assert {:error, :EVT_CONTEXT_MISSING} =
             EventDescriptor.digests(descriptor, Map.delete(@context, "trace_id"), payload)

    invalid_registry_sha =
      Map.put(@context, "registry_version_sha", String.duplicate("a", 64) <> "\n")

    assert {:error, :EVT_CONTEXT_MISSING} =
             EventDescriptor.digests(descriptor, invalid_registry_sha, payload)

    assert {:error, :ERR_VALIDATION} =
             EventDescriptor.digests(descriptor, @context, %{"event_id" => "event-0001"})
  end

  for {label, payload} <- [
        {"nil", nil},
        {"array", []},
        {"missing fields", %{}},
        {"unsupported value", %{"event_id" => "event-1", "version" => 9_007_199_254_740_993}}
      ] do
    test "missing required context takes precedence over #{label} payload" do
      assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

      assert {:error, :EVT_CONTEXT_MISSING} =
               EventDescriptor.digests(descriptor, %{}, unquote(Macro.escape(payload)))
    end
  end

  test "binds dedupe digests to the event type and shares ordering streams across types" do
    assert {:ok, published} = EventDescriptor.register(descriptor(@published_type), @registry)
    assert {:ok, archived} = EventDescriptor.register(descriptor(@archived_type), @registry)

    published_payload = %{"event_id" => "event-0001", "version" => 3}

    archived_payload = %{
      "event_id" => "event-0001",
      "archived_at_utc" => "2026-11-17T00:00:00Z",
      "version" => 3
    }

    assert {:ok, published_hashes} =
             EventDescriptor.digests(published, @context, published_payload)

    assert {:ok, archived_hashes} = EventDescriptor.digests(archived, @context, archived_payload)

    assert published_hashes.dedupe_key_sha256 ==
             "e5295f8338a829f60514a4faf1f144de02af721e72f731caeb9ce82457b87f95"

    assert published_hashes.ordering_key_sha256 ==
             "8bb940f8b835fc1034c8888c7305bf0b49dcdd9f83ba8bacfce3e07042bd25bc"

    refute published_hashes.dedupe_key_sha256 == archived_hashes.dedupe_key_sha256
    assert published_hashes.ordering_key_sha256 == archived_hashes.ordering_key_sha256

    reordered_context = Map.new(Enum.reverse(Map.to_list(@context)))
    reordered_payload = Map.new(Enum.reverse(Map.to_list(published_payload)))

    assert {:ok, ^published_hashes} =
             EventDescriptor.digests(published, reordered_context, reordered_payload)
  end

  test "rejects duplicate aliases and cross-map aliases in identity fields" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)
    payload = %{"event_id" => "event-1", "version" => 3}

    context_duplicate =
      @context |> Map.put("event_id", "event-1") |> Map.put(:event_id, "event-1")

    payload_duplicate = Map.put(payload, :event_id, "event-1")
    context_atom = Map.put(@context, :event_id, "event-1")

    for {context, data} <- [
          {context_duplicate, payload},
          {@context, payload_duplicate},
          {context_atom, payload}
        ] do
      assert {:error, :ERR_VALIDATION} = EventDescriptor.digests(descriptor, context, data)
    end
  end

  test "rejects lossy integers in digest payloads" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

    assert {:error, :ERR_VALIDATION} =
             EventDescriptor.digests(descriptor, @context, %{
               "event_id" => "event-1",
               "version" => 9_007_199_254_740_993
             })
  end

  test "rejects non-object context before checking payload" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

    for context <- [~D[2026-12-03], [], nil],
        payload <- [%{"event_id" => "event-1", "version" => 1}, nil] do
      assert {:error, :EVT_CONTEXT_MISSING} =
               EventDescriptor.digests(descriptor, context, payload)
    end
  end

  test "rejects non-object payloads with validation error" do
    assert {:ok, descriptor} = EventDescriptor.register(descriptor(@published_type), @registry)

    for payload <- [[], "payload", nil, 1] do
      assert {:error, :ERR_VALIDATION} = EventDescriptor.digests(descriptor, @context, payload)
    end
  end

  test "priv registry matches the authoritative artifact" do
    priv = Application.app_dir(:ticketing, "priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json")

    assert :crypto.hash(:sha256, File.read!(priv)) ==
             :crypto.hash(:sha256, File.read!(@evt1_path))
  end

  test "rejects non-JSON data and structs" do
    assert {:ok, archived} = EventDescriptor.register(descriptor(@archived_type), @registry)

    payload = %{
      "event_id" => "event-0001",
      "version" => 3,
      "archived_at_utc" => {:unsupported, 0}
    }

    assert {:error, :ERR_VALIDATION} = EventDescriptor.digests(archived, @context, ~D[2026-12-03])
    assert {:error, :ERR_VALIDATION} = EventDescriptor.digests(archived, @context, payload)
  end

  test "fails closed when the installed artifact is missing or altered" do
    root = Path.join(System.tmp_dir!(), "tick71-registry-#{System.unique_integer([:positive])}")
    source_path = Path.join(root, "ticketing/lib/ticketing/outbox/event_descriptor.ex")

    artifact_path =
      Path.join(root, "authority/contracts/EVT-1/extracted/EVT-1_Contract_v3.0.0.json")

    on_exit(fn -> File.rm_rf!(root) end)
    source = File.read!(Path.expand("../../../lib/ticketing/outbox/event_descriptor.ex", __DIR__))

    source =
      String.replace(
        source,
        "defmodule Ticketing.Outbox.EventDescriptor do",
        "defmodule Ticketing.Outbox.IsolatedDescriptor do",
        global: false
      )

    source =
      String.replace(
        source,
        "Application.app_dir(:ticketing, \"priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json\")",
        inspect(artifact_path)
      )

    [{isolated, _}] = Code.compile_string(source, source_path)

    assert {:error, :ERR_INTERNAL} =
             isolated.register(descriptor(@published_type), @registry)

    File.mkdir_p!(Path.dirname(artifact_path))
    File.write!(artifact_path, Jason.encode!(@registry))

    assert {:error, :ERR_INTERNAL} =
             isolated.register(descriptor(@published_type), @registry)
  end

  defp descriptor(event_type) do
    entry = @registry["event_types"][event_type]
    ordering = entry["ordering"]

    %{
      event_type: event_type,
      registry_source: entry["schema_governance"]["source"],
      topic: entry["topic"],
      required_data_keys: entry["required_data_keys"],
      dedupe_key_fields: entry["idempotency"]["dedupe_key"],
      dedupe_window_seconds: entry["idempotency"]["dedupe_window_days"] * 24 * 60 * 60,
      ordering_key_fields: ordering["ordering_key"] || ordering["key"],
      ordering_mode: :monotonic
    }
  end
end

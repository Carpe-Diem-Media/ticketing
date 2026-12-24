defmodule Ticketing.Events.OccurrenceCreatedDescriptor do
  @moduledoc """
  Describes `ticketing.occurrence.created.v1` to the outbox.

  The descriptor registers only while the installed EVT-1 entry, its drift hash and the
  public Occurrence attributes still agree.
  """

  alias Ash.Resource.Info
  alias Ticketing.Events.Occurrence
  alias Ticketing.Outbox.EventDescriptor

  @event_type "ticketing.occurrence.created.v1"
  @registry_source "derived_from_ash_resource"
  @resource_ref "EVT-2:Occurrence"
  @data_fields [:occurrence_id, :event_id, :starts_at_utc, :timezone, :version]
  @data_keys Enum.map(@data_fields, &Atom.to_string/1)
  @drift_hash "sha256:77fd63443cf8c0f2df6ddd1f22e2404d2ebfdde18e6783c7e317b15a46e2ca5d"
  @registry_sha256 "8c49bdee785f70cd26cece299f7251a854eaa7c2de4ca34fe2904a48024db0bf"

  @descriptor %{
    event_type: @event_type,
    registry_source: @registry_source,
    topic: "ticketing.occurrence",
    required_data_keys: @data_keys,
    dedupe_key_fields: ["org_id", "occurrence_id", "version"],
    dedupe_window_seconds: 45 * 86_400,
    ordering_key_fields: ["org_id", "event_id"],
    ordering_mode: :monotonic
  }

  @spec register() :: {:ok, EventDescriptor.t()} | {:error, :EVT_INVALID_TYPE | :ERR_INTERNAL}
  def register do
    path = Application.app_dir(:ticketing, "priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json")

    with {:ok, contents} <- File.read(path),
         {:ok, registry} <- Jason.decode(contents),
         {:ok, descriptor} <- EventDescriptor.register(@descriptor, registry) do
      if current?(registry), do: {:ok, descriptor}, else: {:error, :EVT_INVALID_TYPE}
    else
      {:error, code} when code in [:EVT_INVALID_TYPE, :ERR_INTERNAL] -> {:error, code}
      _unreadable -> {:error, :ERR_INTERNAL}
    end
  end

  @doc "Builds the event data from the persisted Occurrence."
  def data(%Occurrence{} = occurrence) do
    %{
      "occurrence_id" => occurrence.occurrence_id,
      "event_id" => occurrence.event_id,
      "starts_at_utc" => DateTime.to_iso8601(occurrence.starts_at_utc),
      "timezone" => occurrence.timezone,
      "version" => occurrence.version
    }
  end

  @doc "Builds the envelope context from the persisted Occurrence and the caller's correlation."
  def context(%Occurrence{} = occurrence, request_id, trace_id) do
    %{
      "org_id" => occurrence.org_id,
      "trace_id" => trace_id,
      "request_id" => request_id,
      "registry_version_sha" => @registry_sha256,
      "source" => "urn:ticketing:evt-2",
      "event_time_utc" => occurrence.created_at_utc
    }
  end

  defp current?(registry) do
    keys = @data_keys |> Enum.sort() |> Enum.join(",")
    basis = Enum.join([@event_type, @registry_source, @resource_ref, keys], "|")

    governance = %{
      "ash_resource_ref" => @resource_ref,
      "drift_check_hash" => @drift_hash,
      "source" => @registry_source
    }

    registered = get_in(registry, ["event_types", @event_type, "schema_governance"])

    Map.take(registered, Map.keys(governance)) == governance and
      drift_hash(basis) == @drift_hash and
      Enum.all?(@data_fields, &Info.public_attribute(Occurrence, &1))
  end

  defp drift_hash(basis) do
    "sha256:" <> (:crypto.hash(:sha256, basis) |> Base.encode16(case: :lower))
  end
end

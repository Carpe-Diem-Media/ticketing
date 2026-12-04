defmodule Ticketing.Outbox.DeliveryClaimTest do
  use ExUnit.Case, async: false

  alias Ticketing.Outbox
  alias Ticketing.Outbox.OutboxStreamCursor
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @digest String.duplicate("a", 64)
  @private %{private: %{outbox_interaction?: true}}
  @worker %{private: %{outbox_interaction?: true, ash_oban?: true}}

  setup tags do
    Ticketing.DataCase.setup_sandbox(tags)
    :ok
  end

  test "worker may acknowledge the next sequence with its tenant" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, {:ok, %{last_delivered_sequence: 1}}} =
             in_org(org, fn -> acknowledge(cursor, org, @worker) end)
  end

  test "nil actor without AshOban context cannot acknowledge" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:error, %Ash.Error.Forbidden{}} =
             in_org(org, fn -> acknowledge(cursor, org, @private) end)
  end

  test "AshOban context alone cannot acknowledge without the private outbox context" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:error, %Ash.Error.Forbidden{}} =
             in_org(org, fn -> acknowledge(cursor, org, %{private: %{ash_oban?: true}}) end)
  end

  test "a tenant actor retains the existing acknowledgement path" do
    org = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, :ok} =
             in_org(org, fn ->
               Outbox.acknowledge_delivery(cursor, 1, tenant: org, actor: %{org_id: org})
             end)
  end

  test "worker context cannot acknowledge a different tenant's cursor" do
    org = Ash.UUIDv7.generate()
    other = Ash.UUIDv7.generate()
    cursor = cursor!(org)

    assert {:ok, {:error, %Ash.Error.Invalid{}}} =
             in_org(org, fn -> acknowledge(cursor, other, @worker) end)

    assert {:ok, [stored]} =
             OutboxStreamCursor
             |> Ash.Query.for_read(:read_for_outbox, %{},
               tenant: org,
               actor: %{org_id: org},
               context: @private
             )
             |> Ash.read()

    assert stored.last_delivered_sequence == 0
  end

  test "allocation still requires a tenant actor" do
    org = Ash.UUIDv7.generate()

    assert {:ok, {:error, %Ash.Error.Forbidden{}}} =
             in_org(org, fn ->
               Ash.create(OutboxStreamCursor, %{ordering_key_sha256: @digest},
                 action: :allocate_sequence,
                 tenant: org,
                 actor: nil,
                 context: @worker
               )
             end)
  end

  defp acknowledge(cursor, tenant, context) do
    cursor
    |> Ash.Changeset.for_update(:acknowledge_delivery, %{sequence: 1},
      tenant: tenant,
      actor: nil,
      context: context
    )
    |> Ash.update()
  end

  defp cursor!(org) do
    assert {:ok, {:ok, cursor}} =
             in_org(org, fn ->
               Outbox.allocate_sequence(@digest, tenant: org, actor: %{org_id: org})
             end)

    cursor
  end

  defp in_org(org, fun) do
    Repo.transaction(fn ->
      TenantContext.put_current_org!(org)
      fun.()
    end)
  end
end

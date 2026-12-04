defmodule Ticketing.Outbox.ReservationAndCursorTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{EventDescriptor, OutboxDedupeKey, OutboxStreamCursor}
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @event_type "ticketing.event.published.v1"
  @digest String.duplicate("a", 64)
  @other_digest String.duplicate("b", 64)
  @private_context %{private: %{outbox_interaction?: true}}

  setup tags do
    unless tags[:commits_fixture], do: Ticketing.DataCase.setup_sandbox(tags)
    :ok
  end

  test "reserves a new dedupe identity" do
    org = Ash.UUIDv7.generate()
    event = Ash.UUIDv7.generate()

    in_org(org, fn now ->
      expiry = DateTime.add(now, 60, :second)

      assert {:ok, %{org_id: ^org, active_until_utc: ^expiry, reserved_outbox_event_id: ^event}} =
               Outbox.reserve_dedupe(@event_type, @digest, 60, event, options(org))
    end)
  end

  test "a reservation at exact database expiry is replaceable, but one microsecond before is not" do
    org = Ash.UUIDv7.generate()

    in_org(org, fn now ->
      replacement = Ash.UUIDv7.generate()
      future = DateTime.add(now, 60, :second)
      just_active = DateTime.add(now, 1, :microsecond)
      opts = options(org)

      assert {:ok, _} =
               Outbox.reserve_dedupe(
                 @event_type,
                 @digest,
                 60,
                 Ash.UUIDv7.generate(),
                 opts
               )

      SQL.query!(Repo, "UPDATE outbox_dedupe_keys SET active_until_utc = $1", [
        DateTime.to_naive(just_active)
      ])

      assert {:error, :EVT_IDEMPOTENCY_REPLAY} =
               Outbox.reserve_dedupe(@event_type, @digest, 60, replacement, opts)

      SQL.query!(Repo, "UPDATE outbox_dedupe_keys SET active_until_utc = $1", [
        DateTime.to_naive(now)
      ])

      assert {:ok, %{active_until_utc: ^future, reserved_outbox_event_id: ^replacement}} =
               Outbox.reserve_dedupe(@event_type, @digest, 60, replacement, opts)
    end)
  end

  test "allocates the first sequence and advances a stream atomically" do
    org = Ash.UUIDv7.generate()

    in_org(org, fn _now ->
      opts = options(org)

      assert {:ok, %{last_enqueued_sequence: 1, last_delivered_sequence: 0}} =
               Outbox.allocate_sequence(@digest, opts)

      assert {:ok, %{last_enqueued_sequence: 2, last_delivered_sequence: 0}} =
               Outbox.allocate_sequence(@digest, opts)
    end)
  end

  test "acknowledges only the next allocated sequence" do
    org = Ash.UUIDv7.generate()

    in_org(org, fn _now ->
      opts = options(org)
      assert {:ok, cursor} = Outbox.allocate_sequence(@digest, opts)

      assert {:error, :LOCKS_OPTIMISTIC_CONFLICT} =
               Outbox.acknowledge_delivery(cursor, 2, opts)

      assert :ok = Outbox.acknowledge_delivery(cursor, 1, opts)
      assert [%{last_delivered_sequence: 1}] = read!(OutboxStreamCursor, org)

      assert {:error, :LOCKS_OPTIMISTIC_CONFLICT} =
               Outbox.acknowledge_delivery(cursor, 1, opts)
    end)
  end

  test "uses EVT-1 identity across payload changes and ordering across event types" do
    org = Ash.UUIDv7.generate()
    published = %{"event_id" => "event-0001", "version" => 3}
    changed = %{"event_id" => "event-0001", "version" => 3, "title" => "Changed"}
    archived_type = "ticketing.event.archived.v1"
    archived = Map.put(published, "archived_at_utc", "2026-11-17T00:00:00Z")

    published_keys = keys!(@event_type, published)
    changed_keys = keys!(@event_type, changed)
    archived_keys = keys!(archived_type, archived)
    assert changed_keys == published_keys
    assert archived_keys.ordering_key_sha256 == published_keys.ordering_key_sha256

    in_org(org, fn _now ->
      opts = options(org)
      assert {:ok, _} = reserve(@event_type, published_keys.dedupe_key_sha256, 60, opts)

      for keys <- [published_keys, changed_keys] do
        assert {:error, :EVT_IDEMPOTENCY_REPLAY} =
                 reserve(@event_type, keys.dedupe_key_sha256, 60, opts)
      end

      assert {:ok, _} = reserve(archived_type, archived_keys.dedupe_key_sha256, 60, opts)
      # The event type remains part of the database key even when a digest is shared.
      assert {:ok, _} = reserve(archived_type, published_keys.dedupe_key_sha256, 60, opts)

      assert {:ok, %{last_enqueued_sequence: 1}} =
               Outbox.allocate_sequence(published_keys.ordering_key_sha256, opts)

      assert {:ok, %{last_enqueued_sequence: 2}} =
               Outbox.allocate_sequence(archived_keys.ordering_key_sha256, opts)
    end)
  end

  @tag :commits_fixture
  test "only one reservation wins on separate backends for absent and expired keys" do
    org = committed_org!()

    for phase <- [:absent, :expired] do
      results =
        race(org, fn _now ->
          reserve(@event_type, @digest, 60, options(org))
        end)

      assert [{:ok, winner}] = Enum.filter(results, &match?({:ok, _}, &1))
      assert Enum.count(results, &(&1 == {:error, :EVT_IDEMPOTENCY_REPLAY})) == 1

      unboxed(fn ->
        in_org(org, fn now ->
          assert [stored] = read!(OutboxDedupeKey, org)
          assert stored.reserved_outbox_event_id == winner.reserved_outbox_event_id

          if phase == :absent do
            SQL.query!(Repo, "UPDATE outbox_dedupe_keys SET active_until_utc = $1", [
              now |> DateTime.add(-1, :microsecond) |> DateTime.to_naive()
            ])
          end
        end)
      end)
    end
  end

  @tag :commits_fixture
  test "concurrent stream allocations are distinct and only one acknowledgement wins" do
    org = committed_org!()
    opts = options(org)

    cursors =
      race(org, fn _now -> Outbox.allocate_sequence(@digest, opts) end)
      |> Enum.map(fn {:ok, cursor} -> cursor end)
      |> Enum.sort_by(& &1.last_enqueued_sequence)

    assert Enum.map(cursors, & &1.last_enqueued_sequence) == [1, 2]
    [first, _second] = cursors

    results = race(org, fn _now -> Outbox.acknowledge_delivery(first, 1, opts) end)

    assert Enum.count(results, &(&1 == :ok)) == 1
    assert Enum.count(results, &(&1 == {:error, :LOCKS_OPTIMISTIC_CONFLICT})) == 1

    unboxed(fn ->
      assert [%{last_delivered_sequence: 1, last_enqueued_sequence: 2}] =
               read!(OutboxStreamCursor, org)
    end)
  end

  @tag :commits_fixture
  test "a held stream row permits allocation in a different stream" do
    org = committed_org!()
    parent = self()

    holder =
      Task.async(fn ->
        unboxed(fn ->
          in_org(org, fn _now ->
            assert {:ok, %{last_enqueued_sequence: 1}} =
                     Outbox.allocate_sequence(@digest, options(org))

            send(parent, :stream_held)
            assert_receive :release, 5_000
          end)
        end)
      end)

    assert_receive :stream_held, 5_000

    try do
      assert {:ok, %{last_enqueued_sequence: 1}} =
               unboxed(fn -> Outbox.allocate_sequence(@other_digest, options(org)) end)
    after
      send(holder.pid, :release)
      Task.await(holder)
    end
  end

  @tag :commits_fixture
  test "tenants have independent keys and both Ash upserts obey FORCE RLS" do
    org = committed_org!()
    other_org = committed_org!()

    for tenant <- [org, other_org] do
      unboxed(fn ->
        in_org(tenant, fn now ->
          opts = options(tenant)
          assert {:ok, _} = reserve(@event_type, @digest, 60, opts)

          SQL.query!(Repo, "UPDATE outbox_dedupe_keys SET active_until_utc = $1", [
            now |> DateTime.add(-1, :second) |> DateTime.to_naive()
          ])

          assert {:ok, _} = reserve(@event_type, @digest, 60, opts)
          assert {:ok, %{last_enqueued_sequence: 1}} = Outbox.allocate_sequence(@digest, opts)
          assert {:ok, %{last_enqueued_sequence: 2}} = Outbox.allocate_sequence(@digest, opts)
        end)
      end)
    end

    unboxed(fn ->
      in_org(other_org, fn _now ->
        for resource <- [OutboxDedupeKey, OutboxStreamCursor] do
          assert [%{org_id: ^other_org}] = read!(resource, other_org)
          assert [] = read!(resource, org)
          assert {:error, %Ash.Error.Invalid{}} = read(resource, nil, %{org_id: org})
        end
      end)
    end)

    # Ash's actor and tenant agree. A different transaction-local org still
    # denies the proposed write at the PostgreSQL WITH CHECK policy.
    for operation <- [
          fn opts -> reserve(@event_type, @digest, 120, opts) end,
          fn opts -> Outbox.allocate_sequence(@digest, opts) end
        ] do
      assert {:error, error} =
               unboxed(fn ->
                 Repo.transaction(fn ->
                   TenantContext.put_current_org!(other_org)
                   operation.(options(org))
                 end)
               end)

      assert inspect(error) =~ "row-level security"

      assert {:error, %Ash.Error.Invalid{}} =
               unboxed(fn ->
                 operation.(actor: %{org_id: org})
               end)

      assert {:error, %Ash.Error.Forbidden{}} =
               unboxed(fn ->
                 operation.(
                   tenant: other_org,
                   actor: %{org_id: org}
                 )
               end)
    end

    assert [cursor] = unboxed(fn -> read!(OutboxStreamCursor, org) end)

    assert {:error, %Ash.Error.Invalid{}} =
             unboxed(fn -> Outbox.acknowledge_delivery(cursor, 1, actor: %{org_id: org}) end)

    unboxed(fn ->
      in_org(other_org, fn _now ->
        assert {:error, :LOCKS_OPTIMISTIC_CONFLICT} =
                 Outbox.acknowledge_delivery(cursor, 1, options(org))
      end)
    end)

    assert [%{last_enqueued_sequence: 2, last_delivered_sequence: 0}] =
             unboxed(fn -> read!(OutboxStreamCursor, org) end)

    assert :ok = unboxed(fn -> Outbox.acknowledge_delivery(cursor, 1, options(org)) end)
    assert [_] = unboxed(fn -> read!(OutboxDedupeKey, org) end)
  end

  test "a tenant actor cannot run the resource actions without the private outbox context" do
    org = Ash.UUIDv7.generate()

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.create(
               OutboxStreamCursor,
               %{ordering_key_sha256: @digest},
               action: :allocate_sequence,
               tenant: org,
               actor: %{org_id: org}
             )
  end

  defp keys!(type, payload) do
    path = Application.app_dir(:ticketing, "priv/authority/EVT-1/EVT-1_Contract_v3.0.0.json")
    contents = File.read!(path)
    registry = Jason.decode!(contents)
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
          ordering_key_fields: entry["ordering"]["ordering_key"] || entry["ordering"]["key"],
          ordering_mode: :monotonic
        },
        registry
      )

    context = %{
      "org_id" => "org_00000000000000000000000001",
      "trace_id" => "trace-0001",
      "request_id" => "request-0001",
      "registry_version_sha" => :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower)
    }

    {:ok, keys} = EventDescriptor.digests(descriptor, context, payload)
    keys
  end

  defp read!(resource, org) do
    assert {:ok, rows} = read(resource, org, %{org_id: org})
    rows
  end

  defp read(resource, tenant, actor) do
    resource
    |> Ash.Query.for_read(:read_for_outbox, %{}, context: @private_context)
    |> Ash.read(tenant: tenant, actor: actor, authorize?: true)
  end

  defp reserve(type, digest, window_seconds, opts) do
    Outbox.reserve_dedupe(type, digest, window_seconds, Ash.UUIDv7.generate(), opts)
  end

  defp race(org, fun) do
    parent = self()

    tasks =
      for _ <- 1..2 do
        Task.async(fn -> race_participant(parent, org, fun) end)
      end

    backends =
      for %{pid: pid} <- tasks do
        assert_receive {:ready, ^pid, backend}, 5_000
        backend
      end

    assert Enum.uniq(backends) == backends
    Enum.each(tasks, &send(&1.pid, :start))
    Task.await_many(tasks)
  end

  defp race_participant(parent, org, fun) do
    unboxed(fn ->
      in_org(org, fn now ->
        %{rows: [[backend]]} = SQL.query!(Repo, "SELECT pg_backend_pid()")
        send(parent, {:ready, self(), backend})
        assert_receive :start, 5_000
        fun.(now)
      end)
    end)
  end

  defp committed_org! do
    org = Ash.UUIDv7.generate()

    on_exit(fn ->
      unboxed(fn -> delete_fixtures(org) end)
    end)

    org
  end

  defp delete_fixtures(org) do
    in_org(org, fn _now ->
      SQL.query!(Repo, "DELETE FROM outbox_dedupe_keys")
      SQL.query!(Repo, "DELETE FROM outbox_stream_cursors")
    end)
  end

  defp in_org(org, fun) do
    assert {:ok, result} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(org)
               fun.(db_now())
             end)

    result
  end

  defp db_now do
    %{rows: [[now]]} = SQL.query!(Repo, "SELECT transaction_timestamp()")
    now
  end

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)
  defp options(org), do: [tenant: org, actor: %{org_id: org}]
end

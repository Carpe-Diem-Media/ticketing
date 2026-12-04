defmodule Ticketing.Outbox.ResourceSchemaTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ticketing.Outbox
  alias Ticketing.Outbox.{BindingProjection, OutboxDedupeKey, OutboxEvent, OutboxStreamCursor}
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @tables ~w(outbox_dedupe_keys outbox_events outbox_stream_cursors)
  @org_a "01962907-7c00-7000-8000-000000000001"
  @org_b "01962907-7c00-7000-8000-000000000002"
  @event "01962907-7c00-7000-8000-000000000003"
  @other_event "01962907-7c00-7000-8000-000000000004"
  @digest String.duplicate("a", 64)
  @event_time ~N[2026-12-04 08:12:34.123457]
  @retention_deadline ~N[2027-12-04 08:12:34.123457]
  @attempted_at ~U[2026-12-04 08:12:34.123457Z]
  @binding_fields ~w(claim_generation claim_execution_token claim_job_id claim_job_attempt claim_job_attempted_at_utc
                      last_error_retryable)a
  @envelope ~w(org_id outbox_event_id cloud_event_id specversion source event_type event_time_utc
               datacontenttype topic registry_version_sha trace_id request_id data dedupe_key_sha256
               dedupe_window_seconds dedupe_active_until_utc ordering_key_sha256 ordering_sequence
               retention_deadline_at_utc)a

  setup tags do
    unless tags[:commits_fixture], do: Ticketing.DataCase.setup_sandbox(tags)
    :ok
  end

  test "the Outbox domain registers the required tenant AshPostgres resources" do
    resources = Ash.Domain.Info.resources(Outbox)

    for {resource, primary_key} <- [
          {OutboxEvent, [:org_id, :outbox_event_id]},
          {OutboxDedupeKey, [:org_id, :event_type, :dedupe_key_sha256]},
          {OutboxStreamCursor, [:org_id, :ordering_key_sha256]}
        ] do
      assert resource in resources
      assert Ash.Resource.Info.data_layer(resource) == AshPostgres.DataLayer
      assert Ash.Resource.Info.primary_key(resource) == primary_key
      assert Ash.Resource.Info.multitenancy_strategy(resource) == :attribute
      assert Ash.Resource.Info.multitenancy_attribute(resource) == :org_id
      refute Ash.Resource.Info.multitenancy_global?(resource)
    end

    assert [%{name: :persist_pending, type: :create, public?: false, accept: []}] =
             Enum.filter(Ash.Resource.Info.actions(OutboxEvent), &(&1.type == :create))

    for resource <- [OutboxEvent, OutboxDedupeKey, OutboxStreamCursor],
        action <- Ash.Resource.Info.actions(resource) do
      refute action.public?
    end

    for field <- @envelope do
      assert %{writable?: false} = Ash.Resource.Info.attribute(OutboxEvent, field)
    end

    assert %{type: Ash.Type.UUIDv7} = Ash.Resource.Info.attribute(OutboxEvent, :outbox_event_id)
    assert %{type: Ash.Type.UUIDv7} = Ash.Resource.Info.attribute(OutboxEvent, :cloud_event_id)

    assert %{type: Ash.Type.UtcDatetimeUsec, allow_nil?: false} =
             Ash.Resource.Info.attribute(OutboxEvent, :retention_deadline_at_utc)

    for field <- @binding_fields do
      assert Ash.Resource.Info.attribute(OutboxEvent, field).type ==
               Ash.Resource.Info.attribute(BindingProjection, field).type
    end
  end

  test "all three tables force RLS for the constrained runtime role" do
    assert %{rows: rows} =
             query!(
               """
               SELECT relname, relrowsecurity, relforcerowsecurity, rolname,
                      rolsuper, rolbypassrls, relowner = pg_roles.oid,
                      current_setting('server_version')
                 FROM pg_class
                 JOIN pg_namespace ON pg_namespace.oid = relnamespace
                 JOIN pg_roles ON rolname = current_user
                WHERE nspname = 'public' AND relname = ANY($1::text[])
                ORDER BY relname
               """,
               [@tables]
             )

    assert Enum.map(rows, &hd/1) == @tables
    runtime_role = Repo.config()[:username]

    for [_, enabled, forced, role, superuser, bypass, owner, version] <- rows do
      assert {enabled, forced, role, superuser, bypass, owner} ==
               {true, true, runtime_role, false, false, false}

      assert version =~ ~r/^18\.(6|7)(?:\s|$)/
      if System.get_env("CI") == "true", do: assert(version =~ ~r/^18\.7(?:\s|$)/)
    end
  end

  test "missing tenant context hides all rows and denies inserts" do
    in_transaction(fn ->
      set_tenant!(@org_a)
      insert_outbox!(@org_a)

      # Switch back to an unset context on this sandbox connection after fixture setup.
      query!("SELECT set_config('app.current_org_id', '', true)")
      assert_hidden!()
      assert_inserts_denied!(@org_a)
    end)
  end

  test "same-tenant reads and writes work and cross-tenant access hides row existence" do
    in_transaction(fn ->
      set_tenant!(@org_a)
      insert_outbox!(@org_a)

      for table <- @tables do
        assert %{rows: [[1]]} = query!("SELECT count(*) FROM #{table}")
      end

      set_tenant!(@org_b)
      assert_hidden!()
      assert_inserts_denied!(@org_a)

      for table <- @tables do
        assert %{num_rows: 0} =
                 query!("UPDATE #{table} SET updated_at_utc = updated_at_utc")

        assert %{num_rows: 0} = query!("DELETE FROM #{table}")
      end

      # Every identity can be reused under a different org.
      insert_outbox!(@org_b)
      set_tenant!(@org_a)

      for table <- @tables do
        assert %{rows: [[1]]} = query!("SELECT count(*) FROM #{table}")
      end
    end)
  end

  test "org-first keys, ordering uniqueness and schema checks apply in PostgreSQL" do
    in_transaction(fn ->
      set_tenant!(@org_a)
      insert_outbox!(@org_a)

      assert %{rows: keys} =
               query!(
                 """
                 SELECT tab.relname, i.indisprimary,
                        array_agg(att.attname::text ORDER BY key.ordinality)
                   FROM pg_index AS i
                   JOIN pg_class AS tab ON tab.oid = i.indrelid
                   JOIN pg_namespace AS ns ON ns.oid = tab.relnamespace
                   CROSS JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS key(attnum, ordinality)
                   JOIN pg_attribute AS att ON att.attrelid = tab.oid AND att.attnum = key.attnum
                  WHERE i.indisunique AND ns.nspname = 'public' AND tab.relname = ANY($1::text[])
                  GROUP BY tab.relname, i.indexrelid, i.indisprimary
                 """,
                 [@tables]
               )

      assert Enum.sort(keys) ==
               Enum.sort([
                 ["outbox_dedupe_keys", true, ~w(org_id event_type dedupe_key_sha256)],
                 ["outbox_events", true, ~w(org_id outbox_event_id)],
                 ["outbox_events", false, ~w(org_id ordering_key_sha256 ordering_sequence)],
                 ["outbox_stream_cursors", true, ~w(org_id ordering_key_sha256)]
               ])

      assert_db_error(
        :unique_violation,
        event_insert(),
        event_insert_params(@org_a, @other_event)
      )

      for statement <- [
            "UPDATE outbox_dedupe_keys SET dedupe_key_sha256 = repeat('A', 64)",
            "UPDATE outbox_stream_cursors SET ordering_key_sha256 = 'short'",
            "UPDATE outbox_stream_cursors SET last_enqueued_sequence = 0",
            "UPDATE outbox_stream_cursors SET last_delivered_sequence = -1",
            "UPDATE outbox_stream_cursors SET last_delivered_sequence = last_enqueued_sequence + 1",
            "UPDATE outbox_events SET ordering_sequence = 0",
            "UPDATE outbox_events SET claim_generation = -1",
            "UPDATE outbox_events SET attempt_count = -1",
            "UPDATE outbox_events SET state = 'unknown'",
            "UPDATE outbox_events SET cloud_event_id = gen_random_uuid()"
          ] do
        assert_db_error(:check_violation, statement)
      end

      for table <- @tables do
        assert %{rows: [[true]]} =
                 query!("""
                 SELECT created_at_utc = (transaction_timestamp() AT TIME ZONE 'utc')
                        AND updated_at_utc = created_at_utc FROM #{table}
                 """)
      end
    end)
  end

  test "purging an event preserves the stream's sequence" do
    in_transaction(fn ->
      set_tenant!(@org_a)
      insert_outbox!(@org_a)
      assert %{num_rows: 1} = query!("DELETE FROM outbox_events")

      assert {:ok, %{last_enqueued_sequence: 2}} =
               Outbox.allocate_sequence(@digest, tenant: @org_a, actor: %{org_id: @org_a})
    end)
  end

  test "the required retention deadline round-trips and must follow event time" do
    in_transaction(fn ->
      set_tenant!(@org_a)
      insert_outbox!(@org_a)

      assert %{rows: [[@retention_deadline]]} =
               query!("SELECT retention_deadline_at_utc FROM outbox_events")

      for deadline <- [@event_time, NaiveDateTime.add(@event_time, -1, :microsecond)] do
        assert_db_error(
          :check_violation,
          "UPDATE outbox_events SET retention_deadline_at_utc = $1",
          [deadline]
        )
      end

      assert_db_error(
        :not_null_violation,
        "UPDATE outbox_events SET retention_deadline_at_utc = DEFAULT"
      )
    end)
  end

  @tag :commits_fixture
  test "claim binding and its error classification survive reload, refetch and reader restart" do
    org_id = Ash.UUIDv7.generate()
    event_id = Ash.UUIDv7.generate()
    key = [org_id: org_id, outbox_event_id: event_id]

    on_exit(fn ->
      with_runtime_connection(fn ->
        in_transaction(fn ->
          set_tenant!(org_id)

          query!(
            "DELETE FROM outbox_events WHERE org_id = $1 AND outbox_event_id = $2",
            [uuid!(org_id), uuid!(event_id)]
          )
        end)
      end)
    end)

    with_runtime_connection(fn ->
      in_transaction(fn ->
        set_tenant!(org_id)
        query!(event_insert(), event_insert_params(org_id, event_id))
      end)

      assert Ash.get!(BindingProjection, key, tenant: org_id).claim_execution_token == nil
    end)

    for {retryable, generation} <- [{true, 1}, {false, 2}] do
      token = Ash.UUIDv7.generate()

      with_runtime_connection(fn ->
        in_transaction(fn ->
          set_tenant!(org_id)

          query!(
            """
            UPDATE outbox_events
               SET state = 'claimed', claim_generation = $1, claim_execution_token = $2,
                   claim_job_id = 4294967296, claim_job_attempt = 3,
                   claim_job_attempted_at_utc = $3, last_error_retryable = $4
             WHERE org_id = $5 AND outbox_event_id = $6
            """,
            [
              generation,
              uuid!(token),
              DateTime.to_naive(@attempted_at),
              retryable,
              uuid!(org_id),
              uuid!(event_id)
            ]
          )
        end)
      end)

      expected = %{
        claim_generation: generation,
        claim_execution_token: token,
        claim_job_id: 4_294_967_296,
        claim_job_attempt: 3,
        claim_job_attempted_at_utc: @attempted_at,
        last_error_retryable: retryable
      }

      with_runtime_connection(fn ->
        row = Ash.get!(BindingProjection, key, tenant: org_id)
        assert Map.take(row, @binding_fields) == expected
        assert row |> Ash.reload!(tenant: org_id) |> Map.take(@binding_fields) == expected
        assert {:ok, nil} = Ash.get(BindingProjection, key, tenant: @org_b, error?: false)
        assert {:error, %Ash.Error.Invalid{}} = Ash.get(BindingProjection, key)
      end)

      for _ <- 1..2 do
        reader =
          Task.async(fn ->
            with_runtime_connection(fn -> Ash.get!(BindingProjection, key, tenant: org_id) end)
          end)

        assert reader |> Task.await() |> Map.take(@binding_fields) == expected
      end
    end
  end

  defp with_runtime_connection(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp assert_hidden! do
    assert %{rows: [[0]]} =
             query!("SELECT count(*) FROM outbox_events WHERE outbox_event_id = $1", [
               uuid!(@event)
             ])

    assert %{rows: [[0]]} =
             query!("SELECT count(*) FROM outbox_events WHERE outbox_event_id = $1", [
               uuid!(@other_event)
             ])

    for table <- @tables do
      assert %{rows: [[0]]} = query!("SELECT count(*) FROM #{table}")
    end
  end

  defp assert_inserts_denied!(org_id) do
    for {statement, params} <- outbox_inserts(org_id) do
      assert_db_error(:insufficient_privilege, statement, params)
    end
  end

  defp assert_db_error(code, statement, params \\ []) do
    assert {:error, %Postgrex.Error{postgres: %{code: ^code}}} =
             SQL.query(Repo, statement, params, mode: :savepoint)
  end

  defp insert_outbox!(org_id) do
    for {statement, params} <- outbox_inserts(org_id) do
      assert %{num_rows: 1} = query!(statement, params)
    end
  end

  defp outbox_inserts(org_id) do
    [
      {"""
       INSERT INTO outbox_dedupe_keys
         (org_id, event_type, dedupe_key_sha256, active_until_utc, reserved_outbox_event_id)
       VALUES ($1, 'ticketing.fixture.v1', $3, (now() AT TIME ZONE 'utc') + interval '1 hour', $2)
       """, [uuid!(org_id), uuid!(@event), @digest]},
      {"""
       INSERT INTO outbox_stream_cursors
         (org_id, ordering_key_sha256, last_enqueued_sequence, last_delivered_sequence)
       VALUES ($1, $2, 1, 0)
       """, [uuid!(org_id), @digest]},
      {event_insert(), event_insert_params(org_id, @event)}
    ]
  end

  defp event_insert do
    """
    INSERT INTO outbox_events
      (org_id, outbox_event_id, cloud_event_id, specversion, source, event_type, event_time_utc,
       datacontenttype, topic, registry_version_sha, trace_id, request_id, data, dedupe_key_sha256,
       dedupe_window_seconds, dedupe_active_until_utc, ordering_key_sha256, ordering_sequence,
       retention_deadline_at_utc)
    VALUES
      ($1, $2, $2, '1.0', 'urn:ticketing:test', 'ticketing.fixture.v1', $4,
       'application/json', 'ticketing.fixture.v1', $3, repeat('1', 32), 'test-request', '{}', $3,
       3600, (now() AT TIME ZONE 'utc') + interval '1 hour', $3, 1, $5)
    """
  end

  defp event_insert_params(org_id, event_id) do
    [uuid!(org_id), uuid!(event_id), @digest, @event_time, @retention_deadline]
  end

  defp in_transaction(fun) do
    {:ok, result} = Repo.transaction(fun)
    result
  end

  defp set_tenant!(org_id), do: TenantContext.put_current_org!(org_id)
  defp query!(statement, params \\ []), do: SQL.query!(Repo, statement, params)
  defp uuid!(id), do: Ecto.UUID.dump!(id)
end

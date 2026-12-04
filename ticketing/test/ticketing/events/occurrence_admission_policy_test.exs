defmodule Ticketing.Events.OccurrenceAdmissionPolicyTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Migrator
  alias Ticketing.Events
  alias Ticketing.Events.OccurrenceAdmissionPolicy
  alias Ticketing.Identity.Actor
  alias Ticketing.Identity.OwnerFixtures
  alias Ticketing.MigrationRepo
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo
  alias Ticketing.TenantContextTestRepo

  @runtime_one Ticketing.OccurrenceAdmissionPolicyTest.RepoOne
  @runtime_two Ticketing.OccurrenceAdmissionPolicyTest.RepoTwo

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    :ok
  end

  for role <- ["org_owner", "org_admin"] do
    test "#{role} inserts zero and atomically returns identical and changed policy pairs" do
      fixture = seed_identity!(role: unquote(role))

      assert_pair(fixture, 0, 0)
      assert_pair(fixture, 0, 0)
      assert_pair(fixture, 1_000, 2_000)
      assert_pair(fixture, 1_000, 2_000)
      assert_pair(fixture, 9_223_372_036_854_775_808, 0)
    end
  end

  test "invalid values leave an absent or configured policy intact" do
    fixture = seed_identity!()

    for field <- [:max_check_in_early_seconds, :max_check_in_late_seconds],
        invalid <- [-1, 1.0, 0.5, "1", nil, Decimal.new(1), :missing] do
      assert {:error, %{code: "ERR_VALIDATION", subcode: "EVT_ADMISSION_POLICY_INVALID"}} =
               set_policy(fixture, 10, 20, %{field => invalid})
    end

    assert [] == stored_pairs(Repo, fixture.org_id)
    assert_pair(fixture, 10, 20)

    assert {:error, %{code: "ERR_VALIDATION", subcode: "EVT_ADMISSION_POLICY_INVALID"}} =
             set_policy(fixture, -1, 30)

    assert [{fixture.org_id, 10, 20}] == stored_pairs(Repo, fixture.org_id)
  end

  test "unproven organization and inactive membership return the same hidden error" do
    fixture = seed_identity!()
    foreign = seed_identity!(membership_status: "inactive")
    org_id = foreign.org_id

    assert {:error, %{code: "ERR_NOT_FOUND", subcode: nil}} = set_policy(foreign, 10, 20)

    assert {:error, %{code: "ERR_NOT_FOUND", subcode: nil}} =
             set_policy(fixture, 10, 20, %{org_id: org_id})

    assert [] == stored_pairs(Repo, fixture.org_id)
    assert [] == stored_pairs(Repo, org_id)
  end

  test "missing authentication and invalid persisted Sessions expose only canonical errors" do
    fixture = seed_identity!()

    assert {:error, %{code: "ERR_UNAUTHENTICATED", subcode: nil}} =
             set_policy(%{fixture | actor: nil}, 10, 20)

    for denied <- [
          %{fixture | actor: Actor.authenticated(fixture.actor.user_id)},
          %{
            fixture
            | actor: Actor.authenticated_session(fixture.actor.user_id, Ash.UUIDv7.generate())
          },
          seed_identity!(session_status: "inactive"),
          seed_identity!(session_revoked_at_utc: DateTime.utc_now()),
          seed_identity!(user_status: "disabled")
        ] do
      assert {:error, %{code: "ERR_UNAUTHENTICATED", subcode: "IAM_SESSION_EXPIRED"}} =
               set_policy(denied, 10, 20)

      assert [] == stored_pairs(Repo, denied.org_id)
    end
  end

  test "inactive, incapable and caller-forged roles cannot set a policy" do
    inactive = seed_identity!(role_status: "inactive")
    incapable = seed_identity!(role: "box_office")
    organizer = seed_identity!()

    for {fixture, overrides} <- [
          {inactive, %{}},
          {incapable, %{}},
          {incapable, %{active_role: "org_admin"}},
          {organizer, %{active_scope: "platform"}},
          {organizer, %{active_scope: nil}},
          {organizer, %{active_role: " org_admin"}}
        ] do
      assert {:error, %{code: "ERR_FORBIDDEN", subcode: nil}} =
               set_policy(fixture, 10, 20, overrides)

      assert [] == stored_pairs(Repo, fixture.org_id)
    end

    forged_actor =
      Map.merge(incapable.actor, %{
        role: "org_admin",
        capability: "evt.occurrence.admission_policy.manage",
        org_id: incapable.org_id
      })

    assert {:error, %{code: "ERR_FORBIDDEN", subcode: nil}} =
             set_policy(%{incapable | actor: forged_actor}, 10, 20, %{active_role: "org_admin"})

    assert [] == stored_pairs(Repo, incapable.org_id)
  end

  test "malformed role selectors are forbidden without writing a policy" do
    fixture = seed_identity!()

    for role <- [" ", "\t\n", "", nil, 123] do
      assert {:error, %{code: "ERR_FORBIDDEN", subcode: nil}} =
               set_policy(fixture, 10, 20, %{active_role: role})

      assert [] == stored_pairs(Repo, fixture.org_id)
    end
  end

  test "only the domain entry point can invoke the policy setter, even with a real organizer actor" do
    fixture = seed_identity!()
    actor = fixture.actor
    org_id = fixture.org_id

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.create(
               OccurrenceAdmissionPolicy,
               %{max_check_in_early_seconds: 10, max_check_in_late_seconds: 20},
               action: :set_occurrence_admission_policy,
               actor: actor,
               tenant: org_id,
               authorize?: true,
               context: %{private: %{verified_organizer: actor, policy_invocation: make_ref()}}
             )

    assert [] == stored_pairs(Repo, org_id)
  end

  test "concurrent upserts return each caller's committed pair and leave one whole pair" do
    fixture = seed_identity!()
    org_id = fixture.org_id
    start_runtime_repo!(@runtime_one)
    start_runtime_repo!(@runtime_two)
    barrier = attach_barrier("identity_org_role_assignments")

    contenders =
      for {repo, early, late} <- [{@runtime_one, 10, 20}, {@runtime_two, 30, 40}] do
        Task.async(fn ->
          Repo.put_dynamic_repo(repo)
          Process.put(barrier, true)
          set_policy(fixture, early, late)
        end)
      end

    assert_receive {^barrier, first, first_backend}, 5_000
    assert_receive {^barrier, second, second_backend}, 5_000
    assert first != second
    assert is_integer(first_backend) and is_integer(second_backend)
    assert first_backend != second_backend
    send(first, barrier)
    send(second, barrier)

    assert {:ok,
            %{org_id: ^org_id, max_check_in_early_seconds: 10, max_check_in_late_seconds: 20}} =
             Task.await(Enum.at(contenders, 0))

    assert {:ok,
            %{org_id: ^org_id, max_check_in_early_seconds: 30, max_check_in_late_seconds: 40}} =
             Task.await(Enum.at(contenders, 1))

    assert stored_pairs(Repo, org_id) in [[{org_id, 10, 20}], [{org_id, 30, 40}]]
  end

  test "RLS constrains reads and writes and clears the tenant on a reused backend" do
    first = seed_identity!()
    second = seed_identity!()
    start_runtime_repo!(@runtime_one)
    Repo.put_dynamic_repo(@runtime_one)

    assert %{rows: [[backend, true, true, true]]} =
             Repo.query!(
               """
               SELECT pg_backend_pid(),
                      NOT role.rolsuper AND NOT role.rolbypassrls AND role.oid <> rel.relowner,
                      rel.relrowsecurity, rel.relforcerowsecurity
               FROM pg_roles role, pg_class rel
               WHERE role.rolname = current_user
                 AND rel.oid = 'occurrence_admission_policies'::regclass
               """,
               []
             )

    assert_pair(first, 10, 20)
    assert_pair(second, 30, 40)

    assert {:error, %{code: "ERR_NOT_FOUND"}} = set_policy(first, 0, 0, %{org_id: second.org_id})

    assert %{rows: [[^backend, nil, 0]]} =
             Repo.query!(
               """
               SELECT pg_backend_pid(), NULLIF(current_setting('app.current_org_id', true), ''),
                      count(*) FROM occurrence_admission_policies
               """,
               []
             )

    assert {:ok, :checked} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(first.org_id)

               assert %{rows: [[^backend, 1]]} =
                        Repo.query!(
                          "SELECT pg_backend_pid(), count(*) FROM occurrence_admission_policies",
                          []
                        )

               assert %{num_rows: 0} =
                        Repo.query!(
                          "UPDATE occurrence_admission_policies SET max_check_in_early_seconds = 0 WHERE org_id = $1",
                          [Ecto.UUID.dump!(second.org_id)]
                        )

               :checked
             end)

    assert {:error, %Postgrex.Error{postgres: %{code: :insufficient_privilege}}} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(first.org_id)

               insert = """
               INSERT INTO occurrence_admission_policies
                 (org_id, max_check_in_early_seconds, max_check_in_late_seconds)
               VALUES ($1, 1, 2)
               """

               assert {:error, error} =
                        Repo.query(insert, [Ecto.UUID.dump!(Ash.UUIDv7.generate())])

               Repo.rollback(error)
             end)

    for values <- ["-1, 2", "1, -2", "1.5, 2", "1, 2.5"] do
      assert {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} =
               Repo.transaction(fn ->
                 TenantContext.put_current_org!(first.org_id)

                 assert {:error, error} =
                          Repo.query(
                            """
                            UPDATE occurrence_admission_policies
                            SET (max_check_in_early_seconds, max_check_in_late_seconds) = (#{values})
                            """,
                            []
                          )

                 Repo.rollback(error)
               end)
    end

    assert [{second.org_id, 30, 40}] == stored_pairs(Repo, second.org_id)
  end

  test "Session that expires while the setter transaction waits cannot write a policy" do
    fixture = seed_identity!()
    start_runtime_repo!(@runtime_one)
    barrier = attach_barrier("identity_users")

    setter =
      Task.async(fn ->
        Repo.put_dynamic_repo(@runtime_one)
        Process.put(barrier, true)
        set_policy(fixture, 10, 20)
      end)

    assert_receive {^barrier, setter_pid, backend}, 5_000
    assert setter_pid == setter.pid
    assert is_integer(backend)

    # The setter holds its transaction after the user read and before Session liveness.
    # Use the owner connection to set the deadline against the database clock.
    expires_at =
      owner_transaction!(fn repo ->
        set_tenant!(repo, fixture.org_id)

        %{rows: [[expires_at]]} =
          SQL.query!(
            repo,
            """
            UPDATE identity_sessions
            SET expires_at_utc = clock_timestamp() AT TIME ZONE 'utc' + interval '200 milliseconds'
            WHERE id = $1
            RETURNING expires_at_utc AT TIME ZONE 'utc'
            """,
            [Ecto.UUID.dump!(fixture.actor.session_id)]
          )

        expires_at
      end)

    Repo.query!(
      """
      SELECT pg_sleep(GREATEST(EXTRACT(EPOCH FROM ($1::timestamptz - clock_timestamp())), 0))
      """,
      [expires_at]
    )

    assert %{rows: [[true]]} =
             Repo.query!("SELECT clock_timestamp() >= $1::timestamptz", [expires_at])

    send(setter_pid, barrier)

    assert {:error, %{code: "ERR_UNAUTHENTICATED", subcode: "IAM_SESSION_EXPIRED"}} =
             Task.await(setter)

    assert [] == stored_pairs(Repo, fixture.org_id)
  end

  test "a serialization conflict preserves the concurrent committed pair" do
    fixture = seed_identity!()
    assert_pair(fixture, 10, 20)
    start_runtime_repo!(@runtime_one)
    barrier = attach_barrier("identity_org_role_assignments")

    setter =
      Task.async(fn ->
        Repo.put_dynamic_repo(@runtime_one)
        Repo.query!("SET default_transaction_isolation TO 'repeatable read'")
        Process.put(barrier, true)
        set_policy(fixture, 30, 40)
      end)

    assert_receive {^barrier, setter_pid, _backend}, 5_000
    assert setter_pid == setter.pid
    assert_pair(fixture, 50, 60)
    send(setter_pid, barrier)

    assert {:error, %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}} =
             Task.await(setter)

    assert [{fixture.org_id, 50, 60}] == stored_pairs(Repo, fixture.org_id)
  end

  test "a lock timeout leaves the previous pair intact" do
    fixture = seed_identity!()
    assert_pair(fixture, 10, 20)
    start_runtime_repo!(@runtime_one)

    assert {:ok, :checked} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(fixture.org_id)

               assert %{num_rows: 1} =
                        Repo.query!("SELECT org_id FROM occurrence_admission_policies FOR UPDATE")

               setter =
                 Task.async(fn ->
                   Repo.put_dynamic_repo(@runtime_one)
                   Repo.query!("SET lock_timeout TO '200ms'")
                   set_policy(fixture, 30, 40)
                 end)

               assert {:error, %{code: "ERR_TIMEOUT", subcode: nil}} = Task.await(setter)
               :checked
             end)

    assert [{fixture.org_id, 10, 20}] == stored_pairs(Repo, fixture.org_id)
  end

  test "database write failures expose only canonical codes" do
    fixture = seed_identity!()
    assert_pair(fixture, 10, 20)

    for {sqlstate, expected} <- [
          {"40P01", %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}},
          {"40001", %{code: "ERR_CONFLICT", subcode: "LOCKS_DEADLOCK_OR_SERIALIZATION"}},
          {"57014", %{code: "ERR_INTERNAL", subcode: nil}}
        ] do
      with_write_error_trigger(fixture.org_id, sqlstate, fn ->
        assert {:error, ^expected} = set_policy(fixture, 30, 40)
      end)

      assert [{fixture.org_id, 10, 20}] == stored_pairs(Repo, fixture.org_id)
    end
  end

  test "transaction commit errors preserve typed timeout classification without exposing text" do
    fixture = seed_identity!()
    assert_pair(fixture, 10, 20)

    for {sqlstate, expected} <- [
          {"25P04", %{code: "ERR_TIMEOUT", subcode: nil}},
          {"57014", %{code: "ERR_INTERNAL", subcode: nil}}
        ] do
      with_write_error_trigger(
        fixture.org_id,
        sqlstate,
        fn ->
          assert {:error, ^expected} = set_policy(fixture, 30, 40)
        end,
        deferred: true
      )

      assert [{fixture.org_id, 10, 20}] == stored_pairs(Repo, fixture.org_id)
    end
  end

  test "an unconfirmed statement cancellation leaves the previous pair intact" do
    fixture = seed_identity!()
    assert_pair(fixture, 10, 20)
    start_runtime_repo!(@runtime_one)

    assert {:ok, :checked} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(fixture.org_id)

               assert %{num_rows: 1} =
                        Repo.query!("SELECT org_id FROM occurrence_admission_policies FOR UPDATE")

               setter =
                 Task.async(fn ->
                   Repo.put_dynamic_repo(@runtime_one)
                   Repo.query!("SET statement_timeout TO '200ms'")
                   set_policy(fixture, 30, 40)
                 end)

               assert {:error, %{code: "ERR_INTERNAL", subcode: nil}} = Task.await(setter)
               :checked
             end)

    assert [{fixture.org_id, 10, 20}] == stored_pairs(Repo, fixture.org_id)
  end

  defp assert_pair(fixture, early, late) do
    org_id = fixture.org_id

    assert {:ok,
            %{
              org_id: ^org_id,
              max_check_in_early_seconds: ^early,
              max_check_in_late_seconds: ^late
            }} =
             set_policy(fixture, early, late)

    assert [{org_id, early, late}] == stored_pairs(Repo, org_id)
  end

  defp set_policy(fixture, early, late, overrides \\ %{}) do
    params =
      fixture
      |> policy_params(early, late)
      |> Map.merge(overrides)
      |> Map.reject(fn {_key, value} -> value == :missing end)

    Events.set_occurrence_admission_policy(params, actor: fixture.actor)
  end

  defp policy_params(fixture, early, late) do
    %{
      org_id: fixture.org_id,
      active_scope: "org",
      active_role: fixture.role,
      max_check_in_early_seconds: early,
      max_check_in_late_seconds: late,
      request_id: Ash.UUIDv7.generate(),
      trace_id: String.replace(Ash.UUIDv7.generate(), "-", "")
    }
  end

  defp seed_identity!(opts \\ []) do
    org_id = Ash.UUIDv7.generate()
    user_id = Ash.UUIDv7.generate()
    session_id = Ash.UUIDv7.generate()
    role = Keyword.get(opts, :role, "org_admin")

    on_exit(fn -> delete_fixture!(org_id, user_id) end)

    OwnerFixtures.insert_user!(%{id: user_id, status: Keyword.get(opts, :user_status, "active")})

    OwnerFixtures.insert_org_membership!(%{
      org_membership_id: Ash.UUIDv7.generate(),
      org_id: org_id,
      user_id: user_id,
      status: Keyword.get(opts, :membership_status, "active")
    })

    OwnerFixtures.insert_session!(%{
      id: session_id,
      org_id: org_id,
      user_id: user_id,
      status: Keyword.get(opts, :session_status, "active"),
      revoked_at_utc: opts[:session_revoked_at_utc]
    })

    OwnerFixtures.insert_org_role_assignment!(%{
      role_assignment_id: Ash.UUIDv7.generate(),
      org_id: org_id,
      user_id: user_id,
      role: role,
      status: Keyword.get(opts, :role_status, "active")
    })

    %{org_id: org_id, role: role, actor: Actor.authenticated_session(user_id, session_id)}
  end

  defp delete_fixture!(org_id, user_id) do
    owner_transaction!(fn repo ->
      set_tenant!(repo, org_id)
      org_uuid = Ecto.UUID.dump!(org_id)

      SQL.query!(repo, "DELETE FROM occurrence_admission_policies WHERE org_id = $1", [org_uuid])

      for table <- ~w(identity_org_role_assignments identity_sessions identity_org_memberships) do
        SQL.query!(repo, "DELETE FROM #{table} WHERE org_id = $1", [org_uuid])
      end

      SQL.query!(repo, "DELETE FROM identity_users WHERE id = $1", [Ecto.UUID.dump!(user_id)])
    end)
  end

  defp stored_pairs(repo, org_id) do
    {:ok, rows} =
      repo.transaction(fn ->
        set_tenant!(repo, org_id)

        repo.query!(
          """
          SELECT org_id, max_check_in_early_seconds::text, max_check_in_late_seconds::text
          FROM occurrence_admission_policies
          """,
          []
        ).rows
      end)

    Enum.map(rows, fn [org, early, late] ->
      {Ecto.UUID.load!(org), String.to_integer(early), String.to_integer(late)}
    end)
  end

  defp set_tenant!(Repo, org_id), do: TenantContext.put_current_org!(org_id)

  defp set_tenant!(repo, org_id) do
    SQL.query!(repo, "SELECT set_config('app.current_org_id', $1, true)", [org_id])
  end

  defp owner_transaction!(fun) do
    {:ok, {:ok, result}, _} =
      Migrator.with_repo(MigrationRepo, fn repo -> repo.transaction(fn -> fun.(repo) end) end)

    result
  end

  defp with_write_error_trigger(org_id, sqlstate, fun, opts \\ []) do
    suffix = String.replace(Ash.UUIDv7.generate(), "-", "")
    name = "policy_error_#{suffix}"

    cleanup = fn ->
      owner_transaction!(fn repo ->
        SQL.query!(repo, "DROP TRIGGER IF EXISTS #{name} ON occurrence_admission_policies", [])
        SQL.query!(repo, "DROP FUNCTION IF EXISTS #{name}()", [])
      end)
    end

    on_exit(cleanup)

    trigger_kind = if opts[:deferred], do: "CONSTRAINT TRIGGER", else: "TRIGGER"
    trigger_timing = if opts[:deferred], do: "AFTER", else: "BEFORE"
    deferral = if opts[:deferred], do: "DEFERRABLE INITIALLY DEFERRED", else: ""

    owner_transaction!(fn repo ->
      SQL.query!(
        repo,
        """
        CREATE FUNCTION #{name}() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          RAISE EXCEPTION USING ERRCODE = '#{sqlstate}', MESSAGE = 'erreur confidentielle';
        END $$
        """,
        []
      )

      SQL.query!(
        repo,
        """
        CREATE #{trigger_kind} #{name} #{trigger_timing} INSERT OR UPDATE ON occurrence_admission_policies
        #{deferral} FOR EACH ROW WHEN (NEW.org_id = '#{org_id}'::uuid) EXECUTE FUNCTION #{name}()
        """,
        []
      )
    end)

    try do
      fun.()
    after
      cleanup.()
    end
  end

  defp start_runtime_repo!(name) do
    config =
      Keyword.merge(Repo.config(), pool: DBConnection.ConnectionPool, pool_size: 1, name: name)

    start_supervised!({TenantContextTestRepo, config}, id: name)
  end

  defp attach_barrier(table) do
    barrier = make_ref()
    parent = self()

    :ok =
      :telemetry.attach(
        barrier,
        [:ticketing, :repo, :query],
        &__MODULE__.hold_query/4,
        {barrier, parent, table}
      )

    on_exit(fn -> :telemetry.detach(barrier) end)
    barrier
  end

  def hold_query(_event, _measurements, metadata, {barrier, parent, table}) do
    if Process.get(barrier) == true and String.contains?(metadata.query, table) do
      Process.delete(barrier)
      {:ok, %Postgrex.Result{connection_id: backend}} = metadata.result
      send(parent, {barrier, self(), backend})

      receive do
        ^barrier -> :ok
      after
        6_000 -> raise "policy test did not release the query barrier"
      end
    end
  end
end

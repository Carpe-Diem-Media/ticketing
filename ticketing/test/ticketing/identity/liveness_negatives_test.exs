defmodule Ticketing.Identity.LivenessNegativesTest do
  use Ticketing.DataCase, async: false

  alias Ecto.Adapters.SQL
  alias Ecto.Migrator
  alias Ticketing.Identity
  alias Ticketing.Identity.Actor
  alias Ticketing.Identity.OwnerFixtures
  alias Ticketing.MigrationRepo
  alias Ticketing.Platform.TenantContext

  @org_a "11111111-1111-4111-8111-111111111111"

  setup do
    :ok = OwnerFixtures.reset_identity_tables!()
    :ok
  end

  test "inactive, disabled, or deleted User fails liveness read" do
    for {attrs, label} <- [
          {%{status: "inactive"}, "inactive"},
          {%{disabled_at_utc: DateTime.utc_now()}, "disabled"},
          {%{deleted_at_utc: DateTime.utc_now()}, "deleted"}
        ] do
      user_id = Ecto.UUID.generate()
      OwnerFixtures.insert_user!(Map.put(attrs, :id, user_id))
      actor = Actor.authenticated(user_id)

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}} =
               Identity.read_user_for_liveness(user_id, actor: actor, authorize?: true),
             "expected liveness failure for #{label} user"
    end
  end

  test "revoked or inactive OrgMembership fails membership probe" do
    for {attrs, label} <- [
          {%{status: "inactive"}, "inactive"},
          {%{revoked_at_utc: DateTime.utc_now()}, "revoked"}
        ] do
      user_id = Ecto.UUID.generate()
      membership_id = Ecto.UUID.generate()
      OwnerFixtures.insert_user!(%{id: user_id})
      actor = Actor.authenticated(user_id)

      OwnerFixtures.insert_org_membership!(
        Map.merge(
          %{
            org_membership_id: membership_id,
            org_id: @org_a,
            user_id: user_id
          },
          attrs
        )
      )

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}} =
               Identity.probe_org_membership(user_id,
                 tenant: @org_a,
                 actor: actor,
                 authorize?: true
               ),
             "expected membership probe failure for #{label} membership"
    end
  end

  test "revoked, inactive, or expired Session fails liveness read" do
    user_id = Ecto.UUID.generate()
    OwnerFixtures.insert_user!(%{id: user_id})
    actor = Actor.authenticated(user_id)
    now = DateTime.utc_now()

    for {attrs, label} <- [
          {%{status: "inactive"}, "inactive"},
          {%{revoked_at_utc: now}, "revoked"},
          {%{expires_at_utc: DateTime.add(now, -60, :second)}, "expired"}
        ] do
      session_id = Ecto.UUID.generate()

      OwnerFixtures.insert_session!(
        Map.merge(
          %{
            id: session_id,
            org_id: @org_a,
            user_id: user_id
          },
          attrs
        )
      )

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}} =
               Identity.read_session_for_liveness(session_id,
                 tenant: @org_a,
                 actor: actor,
                 authorize?: true
               ),
             "expected session liveness failure for #{label} session"
    end
  end

  test "session expiring during a transaction fails the liveness read" do
    user_id = "a96a0000-0000-4000-8000-000000000001"
    session_id = "a96a0000-0000-4000-8000-000000000002"

    on_exit(fn ->
      {:ok, {:ok, _}, _} =
        Migrator.with_repo(MigrationRepo, fn repo ->
          repo.transaction(fn ->
            SQL.query!(repo, "SELECT set_config('app.current_org_id', $1, true)", [@org_a])

            SQL.query!(repo, "DELETE FROM identity_sessions WHERE id = $1::uuid", [
              Ecto.UUID.dump!(session_id)
            ])

            SQL.query!(repo, "DELETE FROM identity_users WHERE id = $1::uuid", [
              Ecto.UUID.dump!(user_id)
            ])
          end)
        end)
    end)

    OwnerFixtures.insert_user!(%{id: user_id})
    actor = Actor.authenticated(user_id)

    assert {:ok, :checked} =
             Repo.transaction(fn ->
               TenantContext.put_current_org!(@org_a)

               %{rows: [[expires_at]]} =
                 SQL.query!(
                   Repo,
                   "SELECT clock_timestamp() + interval '200 milliseconds'",
                   []
                 )

               OwnerFixtures.insert_session!(%{
                 id: session_id,
                 org_id: @org_a,
                 user_id: user_id,
                 expires_at_utc: expires_at
               })

               assert %{rows: [[true]]} =
                        SQL.query!(Repo, "SELECT now() < $1::timestamptz", [
                          expires_at
                        ])

               SQL.query!(
                 Repo,
                 "SELECT pg_sleep(GREATEST(EXTRACT(EPOCH FROM ($1::timestamptz - clock_timestamp())), 0) + 0.01)",
                 [expires_at]
               )

               assert %{rows: [[true]]} =
                        SQL.query!(
                          Repo,
                          "SELECT clock_timestamp() > $1::timestamptz",
                          [expires_at]
                        )

               assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}} =
                        Identity.read_session_for_liveness(session_id,
                          tenant: @org_a,
                          actor: actor,
                          authorize?: true
                        )

               :checked
             end)
  end

  test "revoked or inactive OrgRoleAssignment fails active role read" do
    for {attrs, label} <- [
          {%{status: "inactive"}, "inactive"},
          {%{revoked_at: DateTime.utc_now()}, "revoked"}
        ] do
      user_id = Ecto.UUID.generate()
      role_assignment_id = Ecto.UUID.generate()
      OwnerFixtures.insert_user!(%{id: user_id})
      actor = Actor.authenticated(user_id)

      OwnerFixtures.insert_org_role_assignment!(
        Map.merge(
          %{
            role_assignment_id: role_assignment_id,
            org_id: @org_a,
            user_id: user_id,
            role: "org_admin"
          },
          attrs
        )
      )

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}} =
               Identity.read_active_role_assignment(user_id, "org_admin",
                 tenant: @org_a,
                 actor: actor,
                 authorize?: true
               ),
             "expected role read failure for #{label} assignment"
    end
  end
end

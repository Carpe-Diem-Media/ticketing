defmodule Ticketing.Events.OccurrenceTest do
  use ExUnit.Case, async: false

  alias Ash.Resource.Info
  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Migrator
  alias Ticketing.Events
  alias Ticketing.Events.{Event, Occurrence, OccurrenceAdmissionPolicy}
  alias Ticketing.Identity.Actor
  alias Ticketing.Identity.OwnerFixtures
  alias Ticketing.MigrationRepo
  alias Ticketing.Platform.TenantContext
  alias Ticketing.Repo

  @starts ~U[2027-03-05 16:00:00.000001Z]
  @ends ~U[2027-03-05 20:00:00.000002Z]
  @early 7_200
  @late 1_800
  @not_found {:error, %{code: "ERR_NOT_FOUND", subcode: nil}}
  @forbidden {:error, %{code: "ERR_FORBIDDEN", subcode: nil}}
  @validation {:error, %{code: "ERR_VALIDATION", subcode: nil}}
  @internal {:error, %{code: "ERR_INTERNAL", subcode: nil}}
  @precondition {:error, %{code: "ERR_PRECONDITION", subcode: nil}}
  @session_expired {:error, %{code: "ERR_UNAUTHENTICATED", subcode: "IAM_SESSION_EXPIRED"}}
  @policy_missing {:error, %{code: "ERR_PRECONDITION", subcode: "EVT_ADMISSION_POLICY_MISSING"}}
  @out_of_policy {:error, %{code: "ERR_VALIDATION", subcode: "EVT_CHECK_IN_WINDOW_OUT_OF_POLICY"}}

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    config = Application.fetch_env!(:ticketing, Oban)
    start_supervised!({Oban, Keyword.merge(config, prefix: "public", peer: false, stager: false)})
    :ok
  end

  describe "creation" do
    test "creates a scheduled GA root Occurrence for a draft Event from governed sources" do
      for role <- ["org_owner", "org_admin"] do
        fixture = seed!(role: role)
        params = params(fixture)

        assert {:ok, %Occurrence{status: "scheduled", occurrence_id: id}} =
                 Events.create_occurrence(params, actor: fixture.actor)

        assert <<_::binary-size(14), "7", _::binary>> = id
        assert [stored] = occurrences(fixture.org_id)

        supplied =
          Map.new(
            ~w(org_id event_id occurrence_kind timezone starts_at_utc ends_at_utc
               check_in_open_at_utc check_in_close_at_utc reentry_policy scan_preferred_authority
               scan_max_offline_age_seconds scan_duplicate_grace_seconds scan_stale_behavior
               sales_open_at_utc sales_close_at_utc capacity_max inventory_mode
               workshops_require_primary_access standalone_allowed venue depth_level)a,
            &{Atom.to_string(&1), json(params[&1])}
          )

        derived = %{
          "occurrence_id" => id,
          "status" => "scheduled",
          "version" => 1,
          "lock_version" => 1,
          "parent_occurrence_id" => nil,
          "cached_parent_status" => nil,
          "parent_state_fingerprint" => nil,
          "parent_sovereignty_verified_at_utc" => nil,
          "supersedes_occurrence_id" => nil,
          "superseded_by_occurrence_id" => nil,
          "check_out_open_at_utc" => nil,
          "check_out_close_at_utc" => nil
        }

        {clock, stored} = Map.split(stored, ["created_at_utc", "updated_at_utc"])
        assert stored == Map.merge(supplied, derived)
        assert clock["created_at_utc"] == clock["updated_at_utc"]
        assert database_age_ms(clock["created_at_utc"]) in 0..60_000

        # The Event is only read and locked.
        assert %{"status" => "draft", "version" => 1, "lock_version" => 1} =
                 fixture.org_id |> event_rows() |> hd()
      end
    end

    test "two deliberate identical calls create two Occurrences" do
      fixture = seed!()
      params = params(fixture)

      assert {:ok, %{occurrence_id: first}} = create(fixture, params)
      assert {:ok, %{occurrence_id: second}} = create(fixture, params)
      assert first != second
      assert Enum.map(occurrences(fixture.org_id), & &1["occurrence_id"]) |> length() == 2
    end

    test "every kind and inventory mode is accepted with nullable sales windows" do
      fixture = seed!()

      for kind <- ~w(main session workshop addon vip_area other),
          mode <- ~w(ga_capacity seated table_seated standing_zone mixed) do
        overrides = %{
          occurrence_kind: kind,
          inventory_mode: mode,
          sales_open_at_utc: nil,
          sales_close_at_utc: nil
        }

        assert {:ok, %{occurrence_kind: ^kind, inventory_mode: ^mode}} =
                 create(fixture, overrides)
      end
    end
  end

  describe "admission window" do
    test "each bound accepts equality and rejects one microsecond beyond it" do
      fixture = seed!()
      open = DateTime.add(@starts, -@early, :second)
      close = DateTime.add(@ends, @late, :second)

      assert {:ok, %{check_in_open_at_utc: ^open, check_in_close_at_utc: ^close}} =
               create(fixture, %{check_in_open_at_utc: open, check_in_close_at_utc: close})

      assert {:ok, _} =
               create(fixture, %{check_in_open_at_utc: open, check_in_close_at_utc: open})

      before = effects(fixture.org_id)

      for {open, close} <- [
            {DateTime.add(open, -1, :microsecond), close},
            {open, DateTime.add(close, 1, :microsecond)},
            {close, DateTime.add(close, -1, :microsecond)}
          ] do
        assert create(fixture, %{check_in_open_at_utc: open, check_in_close_at_utc: close}) ==
                 @out_of_policy
      end

      assert effects(fixture.org_id) == before
    end

    test "zero limits and limits beyond the timestamp range stay exact" do
      fixture = seed!(early: 0, late: 0)
      window = %{check_in_open_at_utc: @starts, check_in_close_at_utc: @ends}
      assert {:ok, _} = create(fixture, window)

      early = DateTime.add(@starts, -1, :microsecond)
      assert create(fixture, %{window | check_in_open_at_utc: early}) == @out_of_policy

      set_policy!(fixture, 9_223_372_036_854_775_808, 9_223_372_036_854_775_808)

      assert {:ok, _} =
               create(fixture, %{
                 check_in_open_at_utc: ~U[0001-01-01 00:00:00.000000Z],
                 check_in_close_at_utc: ~U[9999-12-31 23:59:59.999999Z]
               })
    end

    test "a policy replacement during creation is not read twice and leaves stored windows alone" do
      fixture = seed!()
      [first, second] = start_repos!(2)
      barrier = attach_barrier("occurrence_admission_policies")
      creator = contender(first, fixture, barrier)
      assert_receive {^barrier, creator_pid, _backend}, 5_000

      # The creator holds the old pair. The replacement commits before the insert.
      on_repo(second, fn -> set_policy!(fixture, 0, 0) end)
      send(creator_pid, barrier)

      assert {:ok, %{check_in_open_at_utc: open}} = Task.await(creator)
      assert DateTime.compare(open, @starts) == :lt
      assert [%{"check_in_open_at_utc" => stored}] = occurrences(fixture.org_id)
      assert stored == json(open)
      assert create(fixture) == @out_of_policy
    end
  end

  describe "input" do
    test "re-entry decides the checkout window" do
      fixture = seed!()
      open = @starts
      close = @ends
      window = %{check_out_open_at_utc: open, check_out_close_at_utc: close}
      required = Map.put(window, :reentry_policy, "scan_out_required")

      assert {:ok, %{check_out_open_at_utc: ^open, check_out_close_at_utc: ^close}} =
               create(fixture, required)

      assert {:ok, _} = create(fixture, %{required | check_out_close_at_utc: open})

      for reentry <- ~w(none allowed) do
        assert {:ok, %{check_out_open_at_utc: nil, check_out_close_at_utc: nil}} =
                 create(fixture, Map.put(window, :reentry_policy, reentry))
      end

      before = effects(fixture.org_id)

      for invalid <- [
            %{check_out_open_at_utc: :missing},
            %{check_out_close_at_utc: nil},
            %{check_out_open_at_utc: DateTime.add(close, 1, :microsecond)}
          ] do
        assert create(fixture, Map.merge(required, invalid)) == @validation
      end

      assert effects(fixture.org_id) == before
    end

    test "primary access cannot be bypassed for any kind" do
      fixture = seed!()
      before = effects(fixture.org_id)

      for kind <- ~w(main session workshop addon vip_area other),
          {primary, standalone} <- [{false, false}, {true, true}, {false, true}] do
        assert create(fixture, %{
                 occurrence_kind: kind,
                 workshops_require_primary_access: primary,
                 standalone_allowed: standalone
               }) == @validation
      end

      assert effects(fixture.org_id) == before
    end

    test "missing required inputs are rejected without a write" do
      fixture = seed!()
      before = effects(fixture.org_id)

      for field <- Map.keys(params(fixture)) -- [:org_id, :active_role, :active_scope] do
        assert {field, create(fixture, %{field => :missing})} == {field, @validation}
      end

      assert effects(fixture.org_id) == before
    end

    test "invalid and out of scope inputs are rejected without a write" do
      fixture = seed!()
      before = effects(fixture.org_id)
      other_id = Ash.UUIDv7.generate()

      for {field, value} <- [
            {:event_id, "not-an-id"},
            {:occurrence_kind, "concert"},
            {:occurrence_kind, " main"},
            {:timezone, "UTC"},
            {:timezone, "Africa/Johannesburg\n"},
            {:timezone, " Africa/Johannesburg"},
            {:timezone, "Etc/GMT+2"},
            {:starts_at_utc, "tomorrow"},
            {:starts_at_utc, ~U[-0001-01-01 00:00:00.000000Z]},
            {:ends_at_utc, nil},
            {:check_in_open_at_utc, nil},
            {:check_in_close_at_utc, nil},
            {:capacity_max, 0},
            {:capacity_max, 200_001},
            {:capacity_max, 1.5},
            {:inventory_mode, "none"},
            {:venue, nil},
            {:venue, []},
            {:venue, @starts},
            {:venue, %{"pid" => self()}},
            {:venue, %{name: "Main hall"}},
            {:venue, %{"name" => "nul" <> <<0>>}},
            {:venue, %{"name" => <<255>>}},
            {:workshops_require_primary_access, nil},
            {:standalone_allowed, nil},
            {:sales_open_at_utc, "soon"},
            {:depth_level, 1},
            {:depth_level, -1},
            {:reentry_policy, "sometimes"},
            {:scan_preferred_authority, "cloud"},
            {:scan_max_offline_age_seconds, -1},
            {:scan_max_offline_age_seconds, 604_801},
            {:scan_duplicate_grace_seconds, -1},
            {:scan_duplicate_grace_seconds, 301},
            {:scan_stale_behavior, "ignore"},
            {:actor_id, other_id},
            {:actor_kind, "service"},
            {:request_id, "has space"},
            {:trace_id, String.duplicate("a", 129)},
            {:parent_occurrence_id, other_id},
            {:cached_parent_status, "scheduled"},
            {:supersedes_occurrence_id, other_id},
            {:superseded_by_occurrence_id, other_id},
            {:occurrence_id, other_id},
            {:status, "sales_open"},
            {:version, 2},
            {:max_check_in_early_seconds, 999_999},
            {:occurrence_admission_policy, %{}}
          ] do
        assert {field, value, create(fixture, %{field => value})} == {field, value, @validation}
      end

      assert effects(fixture.org_id) == before
    end
  end

  describe "concealment and authorization" do
    test "T23 a missing or foreign Event is hidden before the policy is reported" do
      configured = seed!()
      unconfigured = seed!(policy: false)
      foreign = seed!()

      for fixture <- [configured, unconfigured],
          event_id <- [Ash.UUIDv7.generate(), foreign.event_id] do
        before = effects(fixture.org_id)
        assert create(fixture, %{event_id: event_id}) == @not_found
        assert effects(fixture.org_id) == before
      end

      assert create(unconfigured) == @policy_missing
      assert occurrences(unconfigured.org_id) == []
      assert occurrences(foreign.org_id) == []
    end

    test "unproven tenants, sessions and roles cannot create" do
      fixture = seed!()
      foreign = seed!()
      id = fixture.actor.user_id

      for {actor, overrides, expected} <- [
            {nil, %{}, {:error, %{code: "ERR_UNAUTHENTICATED", subcode: nil}}},
            {fixture.actor, %{org_id: foreign.org_id}, @not_found},
            {fixture.actor, %{org_id: "guess"}, @not_found},
            {fixture.actor, %{org_id: nil}, @not_found},
            {Actor.authenticated(id), %{}, @session_expired},
            {Actor.authenticated_session(id, Ash.UUIDv7.generate()), %{}, @session_expired},
            {fixture.actor, %{active_role: "org_owner"}, @forbidden},
            {fixture.actor, %{active_role: nil}, @forbidden},
            {fixture.actor, %{active_scope: "platform"}, @forbidden}
          ] do
        assert create(%{fixture | actor: actor}, overrides) == expected
      end

      assert occurrences(fixture.org_id) == []
      assert occurrences(foreign.org_id) == []
    end

    test "revoked, inactive and incapable identities cannot create" do
      organizer = seed!()
      organizer_identity = identity_rows(organizer.org_id)

      for {table, set, expected} <- [
            {"identity_org_memberships", "status = 'inactive'", @not_found},
            {"identity_sessions", "status = 'inactive'", @session_expired},
            {"identity_sessions", "revoked_at_utc = now()", @session_expired},
            {"identity_org_role_assignments", "status = 'inactive'", @forbidden}
          ] do
        fixture = seed!()
        update_identity!(fixture, table, set)
        assert identity_rows(organizer.org_id) == organizer_identity
        assert {table, create(fixture)} == {table, expected}
        assert occurrences(fixture.org_id) == []
      end

      update_identity!(organizer, "identity_org_role_assignments", "role = 'box_office'")
      assert create(organizer, %{active_role: "box_office"}) == @forbidden
      forged = Map.merge(organizer.actor, %{role: "org_admin", org_id: organizer.org_id})
      assert create(%{organizer | actor: forged}) == @forbidden
      assert occurrences(organizer.org_id) == []
    end

    test "a Session that expires while the create waits cannot write" do
      fixture = seed!()
      [repo] = start_repos!(1)
      barrier = attach_barrier("identity_users")
      creator = contender(repo, fixture, barrier)
      assert_receive {^barrier, creator_pid, _backend}, 5_000

      %{num_rows: 1, rows: [[expires_at]]} =
        as_owner(fixture.org_id, """
        UPDATE identity_sessions
        SET expires_at_utc = clock_timestamp() AT TIME ZONE 'utc' + interval '200 milliseconds'
        WHERE org_id = '#{fixture.org_id}' AND user_id = '#{fixture.actor.user_id}'
        RETURNING expires_at_utc AT TIME ZONE 'utc'
        """)

      wait = "SELECT pg_sleep(GREATEST(EXTRACT(EPOCH FROM ($1 - clock_timestamp())), 0))"
      Repo.query!(String.replace(wait, "$1", "$1::timestamptz"), [expires_at])
      send(creator_pid, barrier)

      assert Task.await(creator) == @session_expired
      assert effects(fixture.org_id) == [nil, nil, nil, nil, nil]
    end

    test "private actions reject direct calls, even from a real organizer" do
      fixture = seed!()

      opts = [
        actor: fixture.actor,
        tenant: fixture.org_id,
        authorize?: true,
        context: %{private: %{producer_invocation: make_ref()}}
      ]

      attributes = Map.take(params(fixture), Info.action(Occurrence, :create).accept)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.create(Occurrence, attributes, [action: :create] ++ opts)

      for resource <- [Event, Occurrence, OccurrenceAdmissionPolicy] do
        arguments =
          if resource == OccurrenceAdmissionPolicy, do: %{}, else: %{event_id: fixture.event_id}

        query = Ash.Query.for_read(resource, :read_for_occurrence_create, arguments, opts)
        assert {:error, %Ash.Error.Forbidden{}} = Ash.read(query)
        assert {:error, %Ash.Error.Forbidden{}} = Ash.count(query)
      end

      assert occurrences(fixture.org_id) == []
    end

    test "an ambient transaction is rejected before any read" do
      fixture = seed!()
      assert {:ok, @internal} = Repo.transaction(fn -> create(fixture) end)
      assert occurrences(fixture.org_id) == []
    end
  end

  describe "database enforcement" do
    test "the constrained role is subject to forced RLS and owns no table" do
      fixture = seed!()
      foreign = seed!()
      assert {:ok, _} = create(fixture)

      assert %{rows: [[true, true, true]]} =
               Repo.query!("""
               SELECT NOT role.rolsuper AND NOT role.rolbypassrls AND role.oid <> rel.relowner,
                      rel.relrowsecurity, rel.relforcerowsecurity
               FROM pg_roles role, pg_class rel
               WHERE role.rolname = current_user AND rel.oid = 'occurrences'::regclass
               """)

      assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM occurrences")
      assert occurrences(foreign.org_id) == []

      assert {:error, %{postgres: %{code: :insufficient_privilege}}} =
               write(foreign.org_id, copy_row("'{}'"), fixture.org_id)
    end

    test "the primary key is the only unique constraint and the Event key is composite" do
      assert %{rows: rows} =
               Repo.query!("""
               SELECT contype::text, pg_get_constraintdef(oid) FROM pg_constraint
               WHERE conrelid = 'occurrences'::regclass AND contype IN ('p', 'u', 'f', 'x')
               ORDER BY contype
               """)

      assert [["f", foreign_key], ["p", "PRIMARY KEY (org_id, occurrence_id)"]] = rows
      assert foreign_key =~ "REFERENCES events("
      assert foreign_key =~ "event_id"
      assert foreign_key =~ "org_id"
      refute foreign_key =~ "CASCADE"

      assert %{rows: [[1, true]]} =
               Repo.query!("""
               SELECT count(*) FILTER (WHERE indisunique),
                      bool_or(pg_get_indexdef(indexrelid) LIKE '%(org_id, event_id)')
               FROM pg_index WHERE indrelid = 'occurrences'::regclass
               """)

      fixture = seed!()
      foreign = seed!()
      assert {:ok, _} = create(fixture)

      assert {:error, %{postgres: %{code: :foreign_key_violation}}} =
               write(fixture.org_id, copy_row("jsonb_build_object('event_id', $1::text)"), [
                 foreign.event_id
               ])

      assert {:error, %{postgres: %{code: :foreign_key_violation}}} =
               write(fixture.org_id, "DELETE FROM events")
    end

    test "row constraints reject invalid stored values" do
      fixture = seed!()
      assert {:ok, _} = create(fixture)
      before = occurrences(fixture.org_id)

      for change <- [
            "depth_level = 1",
            "parent_occurrence_id = occurrence_id",
            "cached_parent_status = 'scheduled'",
            "parent_state_fingerprint = 'abc'",
            "parent_sovereignty_verified_at_utc = created_at_utc",
            "supersedes_occurrence_id = occurrence_id",
            "superseded_by_occurrence_id = occurrence_id",
            "occurrence_kind = 'concert'",
            "timezone = 'UTC'",
            "check_in_open_at_utc = check_in_close_at_utc + interval '1 microsecond'",
            "reentry_policy = 'sometimes'",
            "reentry_policy = 'scan_out_required'",
            "check_out_open_at_utc = starts_at_utc",
            "(reentry_policy, check_out_open_at_utc) = ('scan_out_required', starts_at_utc)",
            "(reentry_policy, check_out_open_at_utc, check_out_close_at_utc) = ('scan_out_required', ends_at_utc, starts_at_utc)",
            "scan_preferred_authority = 'cloud'",
            "scan_max_offline_age_seconds = 604801",
            "scan_duplicate_grace_seconds = 301",
            "scan_stale_behavior = 'ignore'",
            "capacity_max = 0",
            "capacity_max = 200001",
            "inventory_mode = 'none'",
            "status = 'draft'",
            "venue = '[]'",
            "version = 0",
            "lock_version = 0"
          ] do
        assert {^change, {:error, %{postgres: %{code: :check_violation}}}} =
                 {change, write(fixture.org_id, "UPDATE occurrences SET #{change}")}
      end

      assert occurrences(fixture.org_id) == before
    end
  end

  describe "the per-Event limit" do
    test "two contenders at 1,999 commit exactly one Occurrence" do
      fixture = seed!()
      assert {:ok, _} = create(fixture)

      assert %{num_rows: 1_998} =
               as_owner(fixture.org_id, """
               INSERT INTO occurrences
               SELECT (jsonb_populate_record(o, jsonb_build_object('occurrence_id', uuidv7()))).*
               FROM occurrences AS o, generate_series(1, 1998)
               WHERE o.org_id = '#{fixture.org_id}' AND o.event_id = '#{fixture.event_id}'
               """)

      assert length(occurrences(fixture.org_id)) == 1_999
      [_occurrences | outbox_before] = effects(fixture.org_id)

      barrier = attach_barrier("identity_org_role_assignments")
      counts = attach_counts()
      contenders = Enum.map(start_repos!(2), &contender(&1, fixture, barrier))
      assert_receive {^barrier, first, first_backend}, 5_000
      assert_receive {^barrier, second, second_backend}, 5_000
      assert first != second and first_backend != second_backend
      Enum.each([first, second], &send(&1, barrier))

      results = Enum.map(contenders, &{&1.pid, Task.await(&1)})
      assert [{winner, {:ok, created}}] = Enum.filter(results, &match?({_, {:ok, _}}, &1))
      assert [{loser, @precondition}] = Enum.reject(results, &match?({_, {:ok, _}}, &1))
      assert_received {^counts, ^winner, 1_999}
      assert_received {^counts, ^loser, 2_000}

      assert length(occurrences(fixture.org_id)) == 2_000
      [_occurrences | outbox_after] = effects(fixture.org_id)
      assert [1, 1, 1, 1] == Enum.map(outbox_before, &length/1)
      assert [2, 1, 2, 2] == Enum.map(outbox_after, &length/1)
      assert inspect(outbox_after, limit: :infinity) =~ created.occurrence_id
    end
  end

  defp create(fixture, overrides \\ %{}) do
    params =
      fixture
      |> params()
      |> Map.merge(overrides)
      |> Map.reject(fn {_key, value} -> value == :missing end)

    Events.create_occurrence(params, actor: fixture.actor)
  end

  defp params(fixture) do
    %{
      org_id: fixture.org_id,
      active_scope: "org",
      active_role: fixture.role,
      event_id: fixture.event_id,
      occurrence_kind: "main",
      timezone: "Africa/Johannesburg",
      starts_at_utc: @starts,
      ends_at_utc: @ends,
      check_in_open_at_utc: DateTime.add(@starts, -3_600, :second),
      check_in_close_at_utc: @ends,
      capacity_max: 500,
      inventory_mode: "ga_capacity",
      venue: %{"name" => "Main hall", "geo" => %{"lat" => -33.9, "lng" => 18.4}, "gates" => [1]},
      workshops_require_primary_access: true,
      standalone_allowed: false,
      sales_open_at_utc: ~U[2027-01-01 08:00:00.000000Z],
      sales_close_at_utc: @starts,
      depth_level: 0,
      reentry_policy: "none",
      scan_preferred_authority: "edge",
      scan_max_offline_age_seconds: 604_800,
      scan_duplicate_grace_seconds: 0,
      scan_stale_behavior: "deny",
      actor_id: (fixture.actor && fixture.actor.user_id) || Ash.UUIDv7.generate(),
      actor_kind: "human",
      request_id: Ash.UUIDv7.generate(),
      trace_id: String.replace(Ash.UUIDv7.generate(), "-", "")
    }
  end

  defp seed!(opts \\ []) do
    org_id = Ash.UUIDv7.generate()
    user_id = Ash.UUIDv7.generate()
    session_id = Ash.UUIDv7.generate()
    role = Keyword.get(opts, :role, "org_admin")
    on_exit(fn -> cleanup(org_id, user_id) end)

    OwnerFixtures.insert_user!(%{id: user_id})
    member = %{org_id: org_id, user_id: user_id}

    OwnerFixtures.insert_org_membership!(
      Map.put(member, :org_membership_id, Ash.UUIDv7.generate())
    )

    OwnerFixtures.insert_session!(Map.put(member, :id, session_id))

    OwnerFixtures.insert_org_role_assignment!(
      Map.merge(member, %{role_assignment_id: Ash.UUIDv7.generate(), role: role})
    )

    actor = Actor.authenticated_session(user_id, session_id)
    fixture = %{org_id: org_id, role: role, actor: actor}

    {:ok, event} =
      Events.create_event(
        %{
          org_id: org_id,
          active_scope: "org",
          active_role: role,
          slug: "event-#{org_id}",
          visibility: "public",
          default_locale: "en",
          supported_locales: ["en"],
          featured: false,
          taxonomy_refs: [],
          request_id: Ash.UUIDv7.generate(),
          trace_id: Ash.UUIDv7.generate()
        },
        actor: actor
      )

    if Keyword.get(opts, :policy, true),
      do: set_policy!(fixture, Keyword.get(opts, :early, @early), Keyword.get(opts, :late, @late))

    Map.put(fixture, :event_id, event.event_id)
  end

  defp set_policy!(fixture, early, late) do
    {:ok, _policy} =
      Events.set_occurrence_admission_policy(
        %{
          org_id: fixture.org_id,
          active_scope: "org",
          active_role: fixture.role,
          max_check_in_early_seconds: early,
          max_check_in_late_seconds: late,
          request_id: Ash.UUIDv7.generate(),
          trace_id: Ash.UUIDv7.generate()
        },
        actor: fixture.actor
      )
  end

  defp cleanup(org_id, user_id) do
    as_owner(org_id, [
      "DELETE FROM oban_jobs WHERE args->>'tenant' = '#{org_id}'"
      | for table <-
              ~w(outbox_events outbox_dedupe_keys outbox_stream_cursors occurrences events
                 occurrence_admission_policies identity_org_role_assignments identity_sessions
                 identity_org_memberships) do
          "DELETE FROM #{table} WHERE org_id = '#{org_id}'"
        end
    ])

    as_owner(org_id, "DELETE FROM identity_users WHERE id = '#{user_id}'")
  end

  defp update_identity!(fixture, table, set) do
    assert %{num_rows: 1} =
             as_owner(fixture.org_id, """
             UPDATE #{table} SET #{set}
             WHERE org_id = '#{fixture.org_id}' AND user_id = '#{fixture.actor.user_id}'
             """)
  end

  # Owner statements run with the tenant set, because RLS is also forced on the owner.
  # CI migrates as a superuser, which skips RLS, so every statement also names its tenant.
  defp as_owner(org_id, statements) do
    {:ok, {:ok, result}, _} =
      Migrator.with_repo(MigrationRepo, fn repo ->
        repo.transaction(fn ->
          SQL.query!(repo, "SELECT set_config('app.current_org_id', $1, true)", [org_id])
          statements |> List.wrap() |> Enum.map(&SQL.query!(repo, &1, [])) |> List.last()
        end)
      end)

    result
  end

  # Runs one statement as the constrained role inside the tenant, then rolls it back.
  defp write(org_id, sql, params \\ [])

  defp write(org_id, sql, source_org) when is_binary(source_org) do
    [row] = occurrences(source_org)
    sql = String.replace(sql, "FROM occurrences AS o", "FROM (SELECT $1::jsonb AS o) AS source")
    write(org_id, String.replace(sql, "to_jsonb(o)", "o"), [row])
  end

  defp write(org_id, sql, params) do
    {:error, result} =
      Repo.transaction(fn ->
        TenantContext.put_current_org!(org_id)

        case Repo.query(sql, params) do
          {:ok, result} -> Repo.rollback({:written, result.num_rows})
          {:error, error} -> Repo.rollback({:error, error})
        end
      end)

    result
  end

  defp copy_row(changes) do
    """
    INSERT INTO occurrences
    SELECT (jsonb_populate_record(NULL::occurrences,
      to_jsonb(o) || jsonb_build_object('occurrence_id', uuidv7()) || #{changes})).*
    FROM occurrences AS o
    """
  end

  defp occurrences(org_id), do: rows(org_id, "occurrences AS t", "occurrence_id") || []
  defp event_rows(org_id), do: rows(org_id, "events AS t", "event_id")

  defp identity_rows(org_id) do
    for table <- ~w(identity_org_memberships identity_sessions identity_org_role_assignments),
        do: [_] = rows(org_id, "#{table} AS t", "org_id")
  end

  defp effects(org_id) do
    [
      rows(org_id, "occurrences AS t", "occurrence_id"),
      rows(org_id, "outbox_dedupe_keys AS t", "dedupe_key_sha256"),
      rows(org_id, "outbox_stream_cursors AS t", "ordering_key_sha256"),
      rows(org_id, "outbox_events AS t", "outbox_event_id"),
      rows(org_id, "oban_jobs AS t WHERE args->>'tenant' = '#{org_id}'", "id")
    ]
  end

  defp rows(org_id, source, order) do
    {:ok, rows} =
      Repo.transaction(fn ->
        TenantContext.put_current_org!(org_id)
        Repo.query!("SELECT jsonb_agg(to_jsonb(t) ORDER BY #{order}) FROM #{source}").rows
      end)

    rows |> hd() |> hd()
  end

  defp json(%DateTime{} = value) do
    value |> DateTime.to_naive() |> NaiveDateTime.to_iso8601() |> String.replace(~r/\.?0+$/, "")
  end

  defp json(value), do: value

  defp database_age_ms(naive) do
    %{rows: [[age]]} =
      Repo.query!(
        "SELECT (EXTRACT(EPOCH FROM (now() AT TIME ZONE 'utc') - $1::text::timestamp) * 1000)::bigint",
        [naive]
      )

    age
  end

  defp start_repos!(count) do
    for index <- 1..count do
      start_supervised!(
        {Repo, name: nil, pool: DBConnection.ConnectionPool, pool_size: 1},
        id: {Repo, index}
      )
    end
  end

  defp on_repo(repo, fun) do
    Task.async(fn ->
      Repo.put_dynamic_repo(repo)
      fun.()
    end)
    |> Task.await()
  end

  defp contender(repo, fixture, barrier) do
    Task.async(fn ->
      Repo.put_dynamic_repo(repo)
      Process.put(barrier, true)
      create(fixture)
    end)
  end

  defp attach_barrier(table) do
    barrier = make_ref()
    event = [:ticketing, :repo, :query]
    :ok = :telemetry.attach(barrier, event, &__MODULE__.hold_query/4, {barrier, self(), table})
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
        6_000 -> raise "the test did not release the query barrier"
      end
    end
  end

  defp attach_counts do
    counts = make_ref()
    event = [:ticketing, :repo, :query]
    :ok = :telemetry.attach(counts, event, &__MODULE__.observe_count/4, {counts, self()})
    on_exit(fn -> :telemetry.detach(counts) end)
    counts
  end

  def observe_count(_, _, %{query: query, result: {:ok, %{rows: [[count]]}}}, {ref, owner}) do
    if query =~ "count(" and query =~ ~s("occurrences"), do: send(owner, {ref, self(), count})
  end

  def observe_count(_, _, _, _), do: :ok
end

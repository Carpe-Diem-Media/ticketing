defmodule Ticketing.Outbox.ObanBasicComparisonTest do
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.Engines.Basic
  alias Ticketing.Repo

  setup do
    :ok = Sandbox.checkout(Repo)
    assert Application.spec(:oban, :vsn) == ~c"2.24.2"
    assert Code.ensure_loaded?(Basic)

    :ok
  end

  test "the constrained role can claim both tenant jobs before setting tenant context" do
    assert %{rows: [[false, false, false, false, nil]]} =
             Repo.query!("""
             SELECT r.rolsuper, r.rolbypassrls,
                    pg_catalog.pg_has_role(c.relowner, 'MEMBER'),
                    pg_catalog.has_schema_privilege('public', 'CREATE'),
                    nullif(current_setting('app.current_org_id', true), '')
             FROM pg_catalog.pg_roles AS r
             CROSS JOIN pg_catalog.pg_class AS c
             WHERE r.rolname = current_user
               AND c.oid = 'public.oban_jobs'::regclass
             """)

    conf = Oban.Config.new(repo: Repo, engine: Basic, prefix: "public")
    queue = "tick72_" <> Ecto.UUID.generate()
    assert {:ok, meta} = Basic.init(conf, queue: queue, limit: 3)

    args = %{"tenant" => Ecto.UUID.generate(), "outbox_event_id" => Ecto.UUID.generate()}
    other_args = %{args | "tenant" => Ecto.UUID.generate()}

    changeset = fn args ->
      Oban.Job.new(args,
        worker: "FixtureWorker",
        queue: queue,
        unique: [fields: [:worker, :queue, :args]]
      )
    end

    assert {:ok, first} = Basic.insert_job(conf, changeset.(args), [])
    assert {:ok, other} = Basic.insert_job(conf, changeset.(other_args), [])
    refute first.id == other.id
    assert {:ok, %{conflict?: true, id: first_id}} = Basic.insert_job(conf, changeset.(args), [])
    assert first_id == first.id

    assert {:ok, {_, fetched}} = Basic.fetch_jobs(conf, meta, %{})
    assert Enum.sort(Enum.map(fetched, & &1.id)) == Enum.sort([first.id, other.id])
    assert Enum.all?(fetched, &(&1.state == "executing"))
  end

  test "Basic can complete a newer snoozed execution with the original execution tuple" do
    Repo.query!("CREATE TEMP TABLE oban_jobs (LIKE public.oban_jobs INCLUDING ALL)")

    # Model two reaches of the same node-clock instant at the persistence boundary.
    Repo.query!("""
    CREATE FUNCTION pg_temp.repeat_fetch_timestamp() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      NEW.attempted_at := timestamp '2026-12-04 08:50:00.123456';
      RETURN NEW;
    END;
    $$
    """)

    Repo.query!("""
    CREATE TRIGGER repeat_fetch_timestamp
    BEFORE UPDATE OF attempted_at ON pg_temp.oban_jobs
    FOR EACH ROW EXECUTE FUNCTION pg_temp.repeat_fetch_timestamp()
    """)

    conf = Oban.Config.new(repo: Repo, engine: Basic, prefix: "pg_temp")
    assert {:ok, meta} = Basic.init(conf, queue: "integrations", limit: 1)
    changeset = Oban.Job.new(%{}, queue: :integrations, worker: "FixtureWorker")
    assert {:ok, inserted} = Basic.insert_job(conf, changeset, [])
    assert {:ok, {_, [original]}} = Basic.fetch_jobs(conf, meta, %{})
    assert :ok = Basic.snooze_job(conf, original, 0)
    assert {:ok, [_]} = Basic.stage_jobs(conf, Oban.Job, limit: 1)
    assert {:ok, {_, [refetched]}} = Basic.fetch_jobs(conf, meta, %{})

    assert refetched.id == inserted.id
    assert refetched.meta["snoozed"] == 1
    refute original.meta["snoozed"]
    assert execution_tuple(original) == execution_tuple(refetched)
    assert original.attempted_by == refetched.attempted_by

    assert :ok = Basic.complete_job(conf, original)
    assert %{state: "completed"} = Repo.get!(Oban.Job, refetched.id, prefix: "pg_temp")
  end

  defp execution_tuple(job), do: {job.id, job.attempt, job.attempted_at}
end

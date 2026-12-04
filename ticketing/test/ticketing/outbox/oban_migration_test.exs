defmodule Ticketing.Outbox.ObanMigrationTest do
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ticketing.Repo

  setup do
    :ok = Sandbox.checkout(Repo)
  end

  test "the migration installs the separate partial index for available jobs" do
    assert %{rows: [["public", columns, predicate, true, false]]} =
             SQL.query!(Repo, """
             SELECT table_schema.nspname,
                    ARRAY(SELECT pg_get_indexdef(idx.oid, position, false)
                          FROM generate_series(1, i.indnkeyatts) AS position),
                    pg_get_expr(i.indpred, i.indrelid), i.indisvalid, i.indisunique
             FROM pg_index AS i
             JOIN pg_class AS idx ON idx.oid = i.indexrelid
             JOIN pg_class AS jobs ON jobs.oid = i.indrelid
             JOIN pg_namespace AS table_schema ON table_schema.oid = jobs.relnamespace
             WHERE idx.relname = 'oban_jobs_available_priority_index'
               AND jobs.relname = 'oban_jobs'
               AND table_schema.nspname = 'public'
             """)

    assert columns == ~w(queue state priority scheduled_at id)
    assert predicate == "(state = 'available'::oban_job_state)"
  end
end

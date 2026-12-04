defmodule Ticketing.Outbox.ObanExportStorageTest do
  use ExUnit.Case, async: true

  import Ecto.Query, only: [where: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Oban.{Config, Job}
  alias Oban.Engines.Basic
  alias Ticketing.Repo

  @contract Path.expand(
              "../../../../authority/contracts/DATA-1/extracted/DATA-1_Contract_v2.0.3.json",
              __DIR__
            )

  test "the constrained queue role can store the DATA-1 IDs-only fixture but rejected args never enter the table" do
    :ok = Sandbox.checkout(Repo)

    assert %{rows: [["jsonb", false, false, false, false, false, true]]} =
             Repo.query!("""
             SELECT format_type(a.atttypid, a.atttypmod),
                    c.relrowsecurity, r.rolsuper, r.rolbypassrls,
                    pg_has_role(c.relowner, 'MEMBER'),
                    has_schema_privilege(n.oid, 'CREATE'),
                    has_table_privilege(c.oid, 'SELECT') AND
                    has_table_privilege(c.oid, 'INSERT') AND
                    has_table_privilege(c.oid, 'UPDATE') AND
                    has_table_privilege(c.oid, 'DELETE')
             FROM pg_class c
             JOIN pg_namespace n ON n.oid = c.relnamespace
             JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'args'
             JOIN pg_roles r ON r.rolname = current_user
             WHERE c.oid = 'public.oban_jobs'::regclass
             """)

    policy = @contract |> File.read!() |> Jason.decode!()

    assert %{"args_must_be_ids_only" => true, "max_args_bytes" => 2_048} =
             get_in(policy, ["access_control", "export_controls", "job_args_policy"])

    conf = Config.new(repo: Repo, engine: Basic, prefix: "public")
    queue = "tick72_export_" <> Ecto.UUID.generate()
    org_id = Ecto.UUID.generate()
    ids_only = %{"org_id" => org_id, "export_ids" => [Ecto.UUID.generate()]}
    non_id = Map.put(ids_only, "fixture_note", "synthetic non-ID")
    oversized = %{ids_only | "export_ids" => Enum.map(1..64, fn _ -> Ecto.UUID.generate() end)}

    assert byte_size(Jason.encode!(envelope(org_id, non_id))) < 2_048
    assert byte_size(Jason.encode!(envelope(org_id, oversized))) in 2_049..8_191

    assert {:ok, accepted} = insert_export_fixture(conf, queue, org_id, ids_only)
    assert {:error, :ids_only} = insert_export_fixture(conf, queue, org_id, non_id)
    assert {:error, :args_too_large} = insert_export_fixture(conf, queue, org_id, oversized)
    assert [%{id: id, args: args}] = Job |> where(queue: ^queue) |> Repo.all()
    assert id == accepted.id
    assert args == envelope(org_id, ids_only)
  end

  # This test-only gate models an export action's allowed input and passes the
  # accepted envelope to the stock engine on the actual test queue table.
  defp insert_export_fixture(conf, queue, org_id, payload) do
    args = envelope(org_id, payload)

    with :ok <- validate_ids(payload),
         true <- byte_size(Jason.encode!(args)) <= 2_048 do
      changeset = Job.new(args, worker: "ExportFixtureWorker", queue: queue)
      Basic.insert_job(conf, changeset, [])
    else
      false -> {:error, :args_too_large}
      error -> error
    end
  end

  defp validate_ids(%{"org_id" => org_id, "export_ids" => ids} = args)
       when map_size(args) == 2 and is_list(ids) do
    if Enum.all?([org_id | ids], &match?({:ok, _}, Ecto.UUID.cast(&1))),
      do: :ok,
      else: {:error, :ids_only}
  end

  defp validate_ids(_payload), do: {:error, :ids_only}

  defp envelope(org_id, payload) do
    %{
      "tenant" => org_id,
      "primary_key" => %{"id" => hd(payload["export_ids"])},
      "metadata" => %{},
      "action_arguments" => %{"ticketing_payload" => %{"version" => 1, "args" => payload}}
    }
  end
end

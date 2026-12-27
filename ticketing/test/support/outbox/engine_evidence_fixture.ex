defmodule Ticketing.Outbox.EngineEvidenceFixture do
  @moduledoc false

  alias Ecto.Adapters.SQL
  alias Ticketing.MigrationRepo
  alias Ticketing.Outbox.JobKeyring
  alias Ticketing.Repo

  defmodule Worker do
    @moduledoc false
    use Oban.Worker, queue: :integrations

    @impl true
    def perform(job) do
      %{perform: perform} = Application.fetch_env!(:ticketing, __MODULE__)
      perform.(job)
    end

    @impl true
    def timeout(job) do
      %{timeout: timeout} = Application.fetch_env!(:ticketing, __MODULE__)
      if is_function(timeout, 1), do: timeout.(job), else: timeout
    end
  end

  def signing_material do
    {public_key, private_key} = :crypto.generate_key(:eddsa, :ed25519)
    id = JobKeyring.key_id(public_key)
    keyset = %{id => public_key}

    signer = fn input -> JobKeyring.sign({id, private_key}, input) end

    verifier = fn input, key_id, signature ->
      JobKeyring.verify(keyset, input, key_id, signature)
    end

    {signer, verifier}
  end

  def refs do
    %{
      org_id: Ecto.UUID.generate(),
      event_id: Ecto.UUID.generate(),
      request_id: Ecto.UUID.generate()
    }
  end

  def args(refs) do
    %{
      "tenant" => refs.org_id,
      "primary_key" => %{"id" => refs.event_id},
      "metadata" => %{},
      "action_arguments" => %{
        "ticketing_payload" => %{
          "version" => 1,
          "args" => %{"org_id" => refs.org_id, "outbox_event_id" => refs.event_id}
        }
      }
    }
  end

  def repeat_fetch_timestamp do
    Repo.query!("CREATE TEMP TABLE oban_jobs (LIKE public.oban_jobs INCLUDING ALL)")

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
  end

  def fail_first_discard do
    fail_discard(:once)
  end

  def fail_discard(mode) when mode in [:once, :sustained] do
    Repo.query!("CREATE TEMP SEQUENCE tick72_discard_attempts")

    Repo.query!(discard_function("pg_temp.fail_first_discard", "pg_temp.tick72_discard_attempts"))

    Repo.query!("""
    CREATE TRIGGER fail_first_discard
    AFTER UPDATE OF state ON pg_temp.oban_jobs
    FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_first_discard('#{mode}')
    """)
  end

  # A deadline can disconnect the final writer. Its rollback must not destroy the
  # attempt counter or the job that the test reads from another checkout.
  def committed_discard_fault(refs) do
    verify_target!(Repo, "ticketing_test_runtime")
    name = "tick95_" <> String.replace(refs.org_id, "-", "")
    sequence = "public.#{name}_attempts"

    owner_transaction(fn owner ->
      ExUnit.Callbacks.on_exit(fn -> cleanup(refs, name, sequence) end)
      SQL.query!(owner, "CREATE SEQUENCE #{sequence}", [])

      SQL.query!(
        owner,
        "GRANT USAGE, SELECT ON SEQUENCE #{sequence} TO ticketing_test_runtime",
        []
      )

      SQL.query!(owner, discard_function("public.#{name}", sequence), [])

      SQL.query!(
        owner,
        """
        CREATE TRIGGER #{name} AFTER UPDATE OF state ON public.oban_jobs
        FOR EACH ROW WHEN (
          NEW.state = 'discarded' AND NEW.args->>'tenant' = '#{refs.org_id}'
          AND NEW.args->'primary_key'->>'id' = '#{refs.event_id}'
          AND NEW.meta->'request_binding'->>'request_id' = '#{refs.request_id}'
        ) EXECUTE FUNCTION public.#{name}('sustained')
        """,
        []
      )
    end)

    sequence
  end

  def ensure_idle_queue! do
    # This serial test owns the CI service. Fetch is queue-wide, not tenant-scoped.
    [] = Oban.Registry.select([{{:_, :_, :_}, [], [true]}])

    %{rows: [[false]]} =
      Repo.query!("""
      SELECT EXISTS (
        SELECT 1 FROM public.oban_jobs WHERE queue = 'integrations'
        AND state IN ('available', 'scheduled', 'retryable')
      )
      """)
  end

  defp verify_target!(repo, user) do
    config = repo.config()

    unless System.get_env("CI") == "true" and System.get_env("GITHUB_ACTIONS") == "true" and
             config[:hostname] == "127.0.0.1" and config[:port] == 5432 and
             config[:database] == "ticketing_test" and config[:username] == user do
      raise "unexpected sustained-discard CI target"
    end

    %{rows: [["ticketing_test", ^user, ^user, 5432, 180_007]]} =
      SQL.query!(
        repo,
        """
        SELECT current_database(), current_user, session_user, inet_server_port(),
               current_setting('server_version_num')::integer
        """,
        []
      )

    :ok
  end

  defp owner_transaction(operation) do
    {:ok, {:ok, _}, _} =
      Ecto.Migrator.with_repo(MigrationRepo, fn owner ->
        owner.transaction(fn ->
          verify_target!(owner, "ticketing_ci")
          operation.(owner)
        end)
      end)
  end

  defp cleanup(refs, name, sequence) do
    verify_target!(Repo, "ticketing_test_runtime")

    owner_transaction(fn owner ->
      SQL.query!(owner, "DROP TRIGGER IF EXISTS #{name} ON public.oban_jobs", [])
      SQL.query!(owner, "DROP FUNCTION IF EXISTS public.#{name}()", [])
      SQL.query!(owner, "DROP SEQUENCE IF EXISTS #{sequence}", [])
    end)

    Repo.query!(
      """
      DELETE FROM public.oban_jobs WHERE queue = 'integrations'
        AND args->>'tenant' = $1 AND args->'primary_key'->>'id' = $2
        AND meta->'request_binding'->>'request_id' = $3
      """,
      [refs.org_id, refs.event_id, refs.request_id]
    )
  end

  defp discard_function(function, sequence) do
    """
    CREATE FUNCTION #{function}() RETURNS trigger
    LANGUAGE plpgsql AS $$
    DECLARE
      entry jsonb;
      attempt bigint;
    BEGIN
      IF NEW.state <> 'discarded' THEN
        RETURN NEW;
      END IF;

      entry := NEW.errors[array_length(NEW.errors, 1)];
      IF (entry - 'occurred_at') IS DISTINCT FROM jsonb_build_object(
           'code', 'ERR_VALIDATION', 'category', 'validation', 'retryable', false,
           'request_id', NEW.meta->'request_binding'->>'request_id'
         ) OR coalesce(entry->>'occurred_at', '') !~ '[.][0-9]{6}Z$' THEN
        RAISE EXCEPTION 'discard candidate lacks the expected ERR-1 record';
      END IF;

      attempt := nextval('#{sequence}');
      IF attempt = 1 OR TG_ARGV[0] = 'sustained' THEN
        RAISE EXCEPTION 'synthetic pre-commit failure' USING ERRCODE = '40001';
      END IF;
      RETURN NEW;
    END;
    $$
    """
  end
end

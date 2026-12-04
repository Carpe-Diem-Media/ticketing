defmodule Ticketing.Outbox.EngineEvidenceFixture do
  @moduledoc false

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

    Repo.query!("""
    CREATE FUNCTION pg_temp.fail_first_discard() RETURNS trigger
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

      attempt := nextval('pg_temp.tick72_discard_attempts');
      IF attempt = 1 OR TG_ARGV[0] = 'sustained' THEN
        RAISE EXCEPTION 'synthetic pre-commit failure' USING ERRCODE = '40001';
      END IF;
      RETURN NEW;
    END;
    $$
    """)

    Repo.query!("""
    CREATE TRIGGER fail_first_discard
    AFTER UPDATE OF state ON pg_temp.oban_jobs
    FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_first_discard('#{mode}')
    """)
  end
end

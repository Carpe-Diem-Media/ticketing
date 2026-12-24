import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/ticketing start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :ticketing, TicketingWeb.Endpoint, server: true
end

# DEV uses the Ticketing-specific port configured in dev.exs. Keep PORT for other environments.
if config_env() != :dev do
  config :ticketing, TicketingWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end

if config_env() == :prod do
  # Key validation is part of the future outbox activation gate. Queue
  # supervision remains disabled until the rollout is approved.
  if System.get_env("TICKETING_OUTBOX_ENABLED") == "true" do
    {signing_material, verification_keys} =
      Ticketing.Outbox.JobKeyring.load_references!(
        System.get_env("TICKETING_OUTBOX_JOB_SIGNING_KEY_REF"),
        System.get_env("TICKETING_OUTBOX_JOB_VERIFY_KEYSET_REF")
      )

    config :ticketing, :outbox_job_signing, %{Oban => signing_material}

    config :ticketing, Ticketing.Outbox.SanitizingObanEngine, %{
      Oban => %{
        verify: verification_keys,
        read_evidence: &Ticketing.Outbox.OutboxEvent.read_evidence/2
      }
    }
  end

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  migration_database_url = System.get_env("MIGRATION_DATABASE_URL")

  if migration_database_url do
    runtime_userinfo = URI.parse(database_url).userinfo
    migration_userinfo = URI.parse(migration_database_url).userinfo

    if is_nil(runtime_userinfo) or is_nil(migration_userinfo) do
      raise ArgumentError,
            "DATABASE_URL and MIGRATION_DATABASE_URL must include distinct PostgreSQL role credentials"
    end

    runtime_username = runtime_userinfo |> String.split(":", parts: 2) |> hd() |> URI.decode()
    migration_username = migration_userinfo |> String.split(":", parts: 2) |> hd() |> URI.decode()

    if runtime_username == migration_username do
      raise ArgumentError,
            "DATABASE_URL and MIGRATION_DATABASE_URL must use different PostgreSQL roles"
    end

    config :ticketing, Ticketing.MigrationRepo,
      url: migration_database_url,
      priv: "priv/repo",
      pool_size: 2,
      show_sensitive_data_on_connection_error: false
  end

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :ticketing, Ticketing.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :ticketing, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :ticketing, TicketingWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :ticketing, TicketingWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :ticketing, TicketingWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :ticketing, Ticketing.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end

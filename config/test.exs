import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
#
# Credentials are overridable so the suite can run anywhere the `postgres`
# superuser isn't reachable by password (CI, a shared host), without editing
# this file.
config :vector, Vector.Repo,
  username: System.get_env("TEST_DB_USER", "postgres"),
  password: System.get_env("TEST_DB_PASS", "postgres"),
  hostname: System.get_env("TEST_DB_HOST", "localhost"),
  database: "vector_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :vector, VectorWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "LK/bh2Y7BSM7xnQ1/FuMCvuywRmiY9VMThDEYFQ7N/IdjY73qT0kNHT054UCx6gC",
  server: false

# Never send real mail from tests — deliveries land in Swoosh's test inbox.
config :vector, Vector.Mailer, adapter: Swoosh.Adapters.Test

# Paystack is never called in tests; a dummy key keeps config fetches working.
config :vector, paystack_secret_key: "sk_test_dummy_key_for_tests"

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

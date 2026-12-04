import Config

# Tests drive the app's pieces directly; the supervision tree is not started.
config :oracle_runner, start: false
config :logger, level: :warning

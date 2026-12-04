import Config

config :logger, :console, format: "$time [$level] $message\n"

# genswarms keeps its own event store; the runner does not need durable swarm events.
config :genswarms, :event_store, Genswarms.Observability.EventStore.Sqlite

import_config "#{config_env()}.exs"

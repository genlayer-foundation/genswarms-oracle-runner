defmodule OracleRunner.Application do
  @moduledoc """
  Boot order: config → Postgres + migrations → signer / client → HTTP → swarm.
  Refuses to start on a config error (`OracleRunner.Config`).
  """
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    if Application.get_env(:oracle_runner, :start, true) do
      boot()
    else
      Supervisor.start_link([], strategy: :one_for_one, name: OracleRunner.Supervisor)
    end
  end

  defp boot do
    cfg =
      case OracleRunner.Config.load() do
        {:ok, cfg} -> cfg
        {:error, errs} -> raise "oracle-runner config: " <> Enum.join(errs, "; ")
      end

    db = if cfg.database_url, do: [OracleRunner.DB.child_spec(cfg.database_url)], else: []
    {:ok, sup} = Supervisor.start_link(db, strategy: :one_for_one, name: OracleRunner.Supervisor)
    if cfg.database_url, do: OracleRunner.DB.migrate!()

    rt = OracleRunner.Runtime.boot(cfg, sup)
    OracleRunner.Runtime.put(rt)
    OracleRunner.Settings.put(OracleRunner.Runtime.settings(rt))
    Application.put_env(:oracle_runner, :swarm_name, rt.swarm_name)

    {:ok, _} =
      Supervisor.start_child(sup, {Bandit, plug: OracleRunner.HTTP.Router, port: cfg.port})

    Logger.info("[oracle-runner] HTTP on :#{cfg.port} (mode=#{cfg.mode}, client=#{cfg.client})")

    swarm_file = System.get_env("RUNNER_SWARM_FILE") || Path.join(File.cwd!(), "runner.swarm.exs")

    case Genswarms.start_swarm(swarm_file) do
      {:ok, name} -> Logger.info("[oracle-runner] swarm #{name} started from #{swarm_file}")
      {:error, reason} -> raise "oracle-runner: swarm failed to start: #{inspect(reason)}"
    end

    {:ok, sup}
  end
end

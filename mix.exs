defmodule OracleRunner.MixProject do
  use Mix.Project

  def project do
    [
      app: :oracle_runner,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: [oracle_runner: [include_executables_for: [:unix]]]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto, :inets], mod: {OracleRunner.Application, []}]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      dep(
        :genswarms_oracle,
        "GENSWARMS_ORACLE_PATH",
        "../genswarms-oracle",
        "genlayer-foundation/genswarms-oracle"
      ),
      # The swarm runtime. Not started in :test: the tests host the objects on the
      # in-process harness instead.
      dep(:genswarms, "GENSWARMS_PATH", "../genswarms", "genlayerlabs/genswarms",
        runtime: Mix.env() != :test
      ),
      {:bandit, "~> 1.5"},
      {:plug, "~> 1.16"},
      {:postgrex, "~> 0.19"},
      {:jason, "~> 1.4"}
    ]
  end

  # Sibling packages resolve from GitHub. For development against local checkouts, set
  # the env var to an absolute path, or keep the checkouts side by side: a sibling
  # directory that exists is used as a path dependency.
  defp dep(app, env, sibling, github, opts \\ []) do
    sibling = Path.expand(sibling, __DIR__)

    case System.get_env(env) do
      path when path not in [nil, ""] ->
        {app, [path: Path.expand(path)] ++ opts}

      _ ->
        if File.dir?(sibling),
          do: {app, [path: sibling] ++ opts},
          else: {app, [github: github] ++ opts}
    end
  end
end

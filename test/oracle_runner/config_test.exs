defmodule OracleRunner.ConfigTest do
  use ExUnit.Case, async: true

  alias OracleRunner.Config

  @live %{"ORACLE_FACTORY" => "0xfac", "GENLAYER_NODE_RPC" => "https://node.invalid"}

  test "dev defaults" do
    assert {:ok, c} = Config.load(@live)
    assert c.mode == :dev and c.client == :genlayer and c.network == "bradbury"
    assert c.shards == 4 and c.port == 4000 and c.freeze == :required
  end

  test "mock needs nothing in dev" do
    assert {:ok, %{client: :mock}} = Config.load(%{"ORACLE_CLIENT" => "mock"})
  end

  test "prod refuses mock, raw keys and a missing database" do
    assert {:error, errs} = Config.load(%{"RUNNER_MODE" => "prod", "ORACLE_CLIENT" => "mock"})
    assert "ORACLE_CLIENT=mock is refused in prod" in errs
    assert "DATABASE_URL is required in prod" in errs

    assert {:error, errs} =
             Config.load(
               Map.merge(@live, %{
                 "RUNNER_MODE" => "prod",
                 "DATABASE_URL" => "postgres://x/y",
                 "ORACLE_PRIVATE_KEY" => "0x1"
               })
             )

    assert Enum.any?(errs, &(&1 =~ "ORACLE_PRIVATE_KEY"))
  end

  test "the live client needs a factory and a GenLayer node RPC" do
    assert {:error, errs} = Config.load(%{})
    assert Enum.any?(errs, &(&1 =~ "ORACLE_FACTORY"))
    assert Enum.any?(errs, &(&1 =~ "GENLAYER_NODE_RPC"))
  end

  test "database URL parsing" do
    o = OracleRunner.DB.opts("postgres://u:p%40ss@db.internal:6543/oracles?sslmode=require")
    assert o[:hostname] == "db.internal" and o[:port] == 6543 and o[:database] == "oracles"
    assert o[:username] == "u" and o[:password] == "p@ss" and o[:ssl] == true
  end

  test "the swarm map has the keeper objects and a placeholder agent" do
    {:ok, cfg} = Config.load(%{"ORACLE_CLIENT" => "mock", "ORACLE_SHARDS" => "2"})
    cfg = %{cfg | factory: "0xfac"}

    rt = %{
      cfg: cfg,
      swarm_name: "oracle-runner",
      store_mod: Genswarms.Oracle.Store.Memory,
      client_mod: Genswarms.Oracle.Client.Mock,
      client_ctx: nil,
      source_check_opts: nil,
      readers: %{},
      evidence_proxy: nil,
      notify: nil
    }

    m = OracleRunner.SwarmConfig.build(rt)
    names = Enum.map(m.objects, & &1.name)

    assert names --
             [:oracle_owner, :oracle_router, :oracle_health, :oracle_shard_0, :oracle_shard_1] ==
             []

    assert [%{name: :oracle_idle, backend: :mock}] = m.agents

    finder =
      OracleRunner.SwarmConfig.build(%{rt | cfg: Map.put(cfg, :finder_model, "some/model")})

    assert [%{name: :evidence_finder, backend: :local}] = finder.agents
    assert {:oracle_router, :evidence_finder} in finder.topology
  end
end

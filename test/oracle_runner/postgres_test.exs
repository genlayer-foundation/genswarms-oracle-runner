defmodule OracleRunner.PostgresTest do
  # Against a throwaway database: DATABASE_URL=postgres://localhost/oracle_runner_test
  use ExUnit.Case, async: false

  @moduletag :db

  setup_all do
    url = System.fetch_env!("DATABASE_URL")

    case Process.whereis(OracleRunner.DB) do
      nil -> {:ok, _} = Postgrex.start_link(OracleRunner.DB.opts(url) ++ [name: OracleRunner.DB])
      _ -> :ok
    end

    OracleRunner.DB.migrate!()
    # idempotent
    OracleRunner.DB.migrate!()
    :ok
  end

  test "oracle store passes the genswarms-oracle conformance suite" do
    assert Genswarms.Oracle.StoreConformance.run!(OracleRunner.OracleStore) == :ok
  end

  test "evm store passes the genswarms-evm conformance suite" do
    assert Genswarms.Evm.StoreConformance.run!(OracleRunner.EvmStore) == :ok
  end

  test "registry insert / update / list" do
    id = "pg-#{System.unique_integer([:positive])}"
    r = OracleRunner.Registry.Postgres
    assert :ok = r.insert(id, %{"title" => "Postgres registry check", "kind" => "web"}, %{})
    assert {:error, :exists} = r.insert(id, %{}, %{})
    :ok = r.update(id, "ready", %{oracle_address: "0xabc"}, %{"kind" => "oracle_ready"})
    :ok = r.update(id, nil, %{outcome: "Yes"}, %{"kind" => "resolve"})
    row = r.get(id)
    assert row["status"] == "ready"
    assert row["record"]["oracle_address"] == "0xabc" and row["record"]["outcome"] == "Yes"
    assert Enum.map(row["record"]["events"], & &1["kind"]) == ["resolve", "oracle_ready"]
    assert Enum.any?(r.list(%{"query" => "postgres registry"}), &(&1["id"] == id))
  end

  test "snapshots: first write wins" do
    key = "u-pg-#{System.unique_integer([:positive])}"
    s = OracleRunner.Snapshots.Postgres
    assert :created = s.put(key, "https://example.org/a", <<0, 1, 2>>, "pushed")
    assert :same = s.put(key, "https://example.org/a", <<0, 1, 2>>, "pushed")
    assert :conflict = s.put(key, "https://example.org/a", "other", "pushed")
    assert %{body: <<0, 1, 2>>} = s.get(key)
  end
end

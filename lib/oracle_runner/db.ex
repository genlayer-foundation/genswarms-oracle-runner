defmodule OracleRunner.DB do
  @moduledoc """
  The Postgres pool (`Postgrex`, registered as `OracleRunner.DB`) and the boot-time
  migrator. Migrations are the `priv/migrations/*.sql` files, applied in name order,
  each once, inside a transaction.
  """

  @pool __MODULE__

  def child_spec(url) do
    %{id: __MODULE__, start: {Postgrex, :start_link, [opts(url) ++ [name: @pool]]}}
  end

  @doc "Postgrex options from a `postgres://user:pass@host:port/db?sslmode=require` URL."
  def opts(url) do
    uri = URI.parse(url)

    [user, pass] =
      (uri.userinfo || "") |> String.split(":", parts: 2) |> then(&(&1 ++ [nil])) |> Enum.take(2)

    query = URI.decode_query(uri.query || "")

    [
      hostname: uri.host || "localhost",
      port: uri.port || 5432,
      database: String.trim_leading(uri.path || "", "/"),
      username: user && URI.decode(user),
      password: pass && URI.decode(pass),
      ssl: query["sslmode"] in ["require", "verify-full", "verify-ca"],
      pool_size: String.to_integer(query["pool_size"] || "10")
    ]
    |> Enum.reject(fn {_k, v} -> is_nil(v) or v == "" end)
  end

  def query!(sql, params \\ []), do: Postgrex.query!(@pool, sql, params)

  def migrate!(conn \\ @pool) do
    Postgrex.query!(
      conn,
      "CREATE TABLE IF NOT EXISTS runner_migrations (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())",
      []
    )

    done =
      Postgrex.query!(conn, "SELECT name FROM runner_migrations", []).rows
      |> List.flatten()
      |> MapSet.new()

    Application.app_dir(:oracle_runner, "priv/migrations")
    |> Path.join("*.sql")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.reject(&MapSet.member?(done, Path.basename(&1)))
    |> Enum.each(fn file ->
      Postgrex.transaction(conn, fn c ->
        file |> File.read!() |> statements() |> Enum.each(&Postgrex.query!(c, &1, []))

        Postgrex.query!(c, "INSERT INTO runner_migrations (name) VALUES ($1)", [
          Path.basename(file)
        ])
      end)
    end)

    :ok
  end

  # Split on semicolons at line ends; strip comment lines. The migrations contain no
  # function bodies, so this is enough.
  defp statements(sql) do
    sql
    |> String.split("\n")
    |> Enum.reject(&String.starts_with?(String.trim_leading(&1), "--"))
    |> Enum.join("\n")
    |> String.split(~r/;\s*\n/)
    |> Enum.map(&String.trim(&1, "; \n"))
    |> Enum.reject(&(&1 == ""))
  end
end

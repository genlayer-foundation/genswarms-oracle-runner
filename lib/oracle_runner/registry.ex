defmodule OracleRunner.Registry do
  @moduledoc """
  The owner's record of every oracle it asked for: the intake spec, the status the
  keeper reported, and a short event log. Read by the intake API and the MCP server.

  Statuses: `requested` → `ready` → `frozen` → (`evidence_window`) → `resolved` |
  `refund` | `void` | `rejected`. `record` is a JSON map: `oracle_address`, `result`,
  `outcome`, `outcome_index`, `outcome_code`, `reason`, `preflight`, `window`, `void`,
  `meta`, `events` (last 50).
  """

  @callback insert(id :: String.t(), spec :: map(), record :: map()) :: :ok | {:error, :exists}
  @callback get(id :: String.t()) :: map() | nil
  @callback update(
              id :: String.t(),
              status :: String.t() | nil,
              patch :: map(),
              event :: map() | nil
            ) :: :ok
  @callback list(filters :: map()) :: [map()]

  @max_events 50

  def impl, do: Application.get_env(:oracle_runner, :registry, OracleRunner.Registry.Postgres)

  def insert(id, spec, record \\ %{}), do: impl().insert(id, spec, record)
  def get(id), do: impl().get(id)
  def update(id, status, patch, event \\ nil), do: impl().update(id, status, patch, event)
  def list(filters \\ %{}), do: impl().list(filters)

  @doc false
  def merge_record(record, patch, event) do
    record = Map.merge(record || %{}, stringify(patch))

    if event,
      do: Map.update(record, "events", [event], &Enum.take([event | &1], @max_events)),
      else: record
  end

  @doc false
  def matches?(row, filters) do
    q = filters |> Map.get("query", "") |> to_string() |> String.downcase()

    (filters["status"] in [nil, ""] or row["status"] == filters["status"]) and
      (filters["kind"] in [nil, ""] or row["spec"]["kind"] == filters["kind"]) and
      (q == "" or
         String.contains?(
           String.downcase("#{row["spec"]["title"]} #{row["spec"]["description"]}"),
           q
         ))
  end

  defp stringify(m), do: Map.new(m, fn {k, v} -> {to_string(k), v} end)
end

defmodule OracleRunner.Registry.Postgres do
  @moduledoc false
  @behaviour OracleRunner.Registry

  import OracleRunner.DB, only: [query!: 2]
  alias OracleRunner.Registry

  @impl true
  def insert(id, spec, record) do
    case query!(
           "INSERT INTO runner_oracles (id, status, spec, record) VALUES ($1, 'requested', $2::text::jsonb, $3::text::jsonb) ON CONFLICT (id) DO NOTHING",
           [id, Jason.encode!(spec), Jason.encode!(record)]
         ) do
      %{num_rows: 1} -> :ok
      _ -> {:error, :exists}
    end
  end

  @impl true
  def get(id) do
    case query!(
           "SELECT id, status, spec::text, record::text, created_at, updated_at FROM runner_oracles WHERE id = $1",
           [id]
         ).rows do
      [r] -> row(r)
      [] -> nil
    end
  end

  # Read-modify-write under a row lock, so concurrent owner messages do not lose events.
  @impl true
  def update(id, status, patch, event) do
    Postgrex.transaction(OracleRunner.DB, fn conn ->
      case Postgrex.query!(
             conn,
             "SELECT status, record::text FROM runner_oracles WHERE id = $1 FOR UPDATE",
             [id]
           ).rows do
        [[old, rec]] ->
          rec = Registry.merge_record(Jason.decode!(rec), patch, event)

          Postgrex.query!(
            conn,
            "UPDATE runner_oracles SET status = $2, record = $3::text::jsonb, updated_at = now() WHERE id = $1",
            [id, status || old, Jason.encode!(rec)]
          )

        [] ->
          :ok
      end
    end)

    :ok
  end

  @impl true
  def list(filters) do
    limit = min(String.to_integer(to_string(filters["limit"] || 50)), 200)

    query!(
      "SELECT id, status, spec::text, record::text, created_at, updated_at FROM runner_oracles ORDER BY created_at DESC LIMIT 2000",
      []
    ).rows
    |> Enum.map(&row/1)
    |> Enum.filter(&Registry.matches?(&1, filters))
    |> Enum.take(limit)
  end

  defp row([id, status, spec, rec, c, u]),
    do: %{
      "id" => id,
      "status" => status,
      "spec" => Jason.decode!(spec),
      "record" => Jason.decode!(rec),
      "created_at" => DateTime.to_iso8601(c),
      "updated_at" => DateTime.to_iso8601(u)
    }
end

defmodule OracleRunner.Registry.Memory do
  @moduledoc "In-memory registry for tests and `RUNNER_MODE=dev` without a database."
  @behaviour OracleRunner.Registry

  alias OracleRunner.Registry

  def ensure_started do
    case Agent.start(fn -> %{} end, name: __MODULE__) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end
  end

  def reset, do: Agent.update(__MODULE__, fn _ -> %{} end)

  @impl true
  def insert(id, spec, record) do
    Agent.get_and_update(__MODULE__, fn m ->
      if Map.has_key?(m, id) do
        {{:error, :exists}, m}
      else
        now = DateTime.utc_now() |> DateTime.to_iso8601()

        {:ok,
         Map.put(m, id, %{
           "id" => id,
           "status" => "requested",
           "spec" => spec,
           "record" => record,
           "created_at" => now,
           "updated_at" => now,
           "seq" => map_size(m)
         })}
      end
    end)
  end

  @impl true
  def get(id), do: Agent.get(__MODULE__, &(Map.get(&1, id) |> strip()))

  @impl true
  def update(id, status, patch, event) do
    Agent.update(__MODULE__, fn m ->
      case Map.get(m, id) do
        nil ->
          m

        row ->
          Map.put(m, id, %{
            row
            | "status" => status || row["status"],
              "record" => Registry.merge_record(row["record"], patch, event),
              "updated_at" => DateTime.utc_now() |> DateTime.to_iso8601()
          })
      end
    end)
  end

  @impl true
  def list(filters) do
    Agent.get(__MODULE__, fn m ->
      m
      |> Map.values()
      |> Enum.sort_by(& &1["seq"], :desc)
      |> Enum.filter(&Registry.matches?(&1, filters))
      |> Enum.take(filters["limit"] || 50)
      |> Enum.map(&strip/1)
    end)
  end

  defp strip(nil), do: nil
  defp strip(row), do: Map.delete(row, "seq")
end

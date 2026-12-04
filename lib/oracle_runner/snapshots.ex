defmodule OracleRunner.Snapshots do
  @moduledoc """
  Evidence-proxy storage: immutable snapshots keyed by
  `Genswarms.Oracle.EvidenceProxy.key_for(source_url)`. **First write wins**: the same
  bytes again are `:same`, different bytes are `:conflict`.
  """

  @callback put(
              key :: String.t(),
              source_url :: String.t(),
              body :: binary(),
              origin :: String.t()
            ) ::
              :created | :same | :conflict
  @callback get(key :: String.t()) ::
              %{
                source_url: String.t(),
                body: binary(),
                sha256: String.t(),
                created_at: String.t()
              }
              | nil

  def impl, do: Application.get_env(:oracle_runner, :snapshots, OracleRunner.Snapshots.Postgres)
  def put(key, url, body, origin), do: impl().put(key, url, body, origin)
  def get(key), do: impl().get(key)
  def sha256(body), do: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
end

defmodule OracleRunner.Snapshots.Postgres do
  @moduledoc false
  @behaviour OracleRunner.Snapshots

  import OracleRunner.DB, only: [query!: 2]

  @impl true
  def put(key, url, body, origin) do
    sha = OracleRunner.Snapshots.sha256(body)

    case query!(
           "INSERT INTO evidence_snapshots (key, source_url, body, sha256, origin) VALUES ($1, $2, $3, $4, $5) ON CONFLICT (key) DO NOTHING",
           [key, url, body, sha, origin]
         ) do
      %{num_rows: 1} ->
        :created

      _ ->
        case query!("SELECT sha256 FROM evidence_snapshots WHERE key = $1", [key]).rows do
          [[^sha]] -> :same
          _ -> :conflict
        end
    end
  end

  @impl true
  def get(key) do
    case query!(
           "SELECT source_url, body, sha256, created_at FROM evidence_snapshots WHERE key = $1",
           [key]
         ).rows do
      [[u, b, s, c]] -> %{source_url: u, body: b, sha256: s, created_at: DateTime.to_iso8601(c)}
      [] -> nil
    end
  end
end

defmodule OracleRunner.Snapshots.Memory do
  @moduledoc false
  @behaviour OracleRunner.Snapshots

  def ensure_started do
    case Agent.start(fn -> %{} end, name: __MODULE__) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end
  end

  def reset, do: Agent.update(__MODULE__, fn _ -> %{} end)

  @impl true
  def put(key, url, body, _origin) do
    sha = OracleRunner.Snapshots.sha256(body)

    Agent.get_and_update(__MODULE__, fn m ->
      case Map.get(m, key) do
        nil ->
          {:created,
           Map.put(m, key, %{
             source_url: url,
             body: body,
             sha256: sha,
             created_at: DateTime.utc_now() |> DateTime.to_iso8601()
           })}

        %{sha256: ^sha} ->
          {:same, m}

        _ ->
          {:conflict, m}
      end
    end)
  end

  @impl true
  def get(key), do: Agent.get(__MODULE__, &Map.get(&1, key))
end

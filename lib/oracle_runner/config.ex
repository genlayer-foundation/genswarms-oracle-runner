defmodule OracleRunner.Config do
  @moduledoc """
  Environment → runner config. Names only here; values live in the environment
  (`.env` for compose). `load/1` returns `{:ok, cfg}` or `{:error, [message]}`; the
  app refuses to boot on errors.

  | Variable | Default | |
  |---|---|---|
  | `RUNNER_MODE` | `dev` | `prod` refuses the mock client, raw keys, missing DB/factory |
  | `ORACLE_CLIENT` | `genlayer` | `mock`: in-memory GenLayer (dev only) |
  | `GENLAYER_NETWORK` | `bradbury` | `bradbury` \\| `clarke` |
  | `GENLAYER_CHAIN_RPC` | profile | EVM RPC (`eth_*`) |
  | `GENLAYER_NODE_RPC` | — | GenLayer node RPC (`gen_call`); required for the live client |
  | `ORACLE_SIGNER`, `ORACLE_PRIVATE_KEY`, `ORACLE_ADDRESS`, `ORACLE_KMS_KEY_ID`, `ORACLE_KMS_REGION` | | signer (genswarms-evm `Key.load(prefix: "ORACLE")`); raw key dev only |
  | `ORACLE_FACTORY` | — | IO v2 factory address |
  | `ORACLE_CREATE_MESSAGE_FEES` | `0` | wei pooled for the factory's child deploy; Bradbury needs it (`2000000000000008470` verified 2026-12-04) |
  | `SOURCE_CHECK_CONTRACT` | — | SourceCheck address; preflight off when unset |
  | `EVIDENCE_PROXY_URL` | — | this runner's **public** base URL; required for `tweet_proxy` |
  | `EVIDENCE_PROXY_WRITE_TOKEN` | — | proxy write token |
  | `SORSA_API_KEY`, `SORSA_BASE_URL` | —, `https://api.sorsa.io` | X reader for `tweet_proxy` |
  | `DATABASE_URL` | — | Postgres; memory stores when unset (dev only) |
  | `INTAKE_API_TOKEN` | — | `/v1/*`; intake disabled when unset |
  | `OPERATOR_API_TOKEN` | — | admin void routes; disabled when unset |
  | `MCP_API_TOKEN` | — | `/mcp`; open (read-only) when unset |
  | `PORT` | `4000` | HTTP |
  | `ORACLE_SHARDS` | `4` | keeper shards |
  | `ORACLE_FREEZE` | `required` | `required` \\| `skip` |
  | `SOURCE_BLOCKLIST_PATH` | — | deny-list file, one domain per line |
  | `ORACLE_FINDER_MODEL` | — | enables the `evidence_finder` agent (A11) with this model |
  """

  def load(env \\ System.get_env()) do
    get = fn k ->
      case env[k] do
        nil ->
          nil

        v ->
          case String.trim(v) do
            "" -> nil
            t -> t
          end
      end
    end

    mode = if get.("RUNNER_MODE") == "prod", do: :prod, else: :dev
    client = if get.("ORACLE_CLIENT") == "mock", do: :mock, else: :genlayer

    cfg = %{
      mode: mode,
      client: client,
      network: get.("GENLAYER_NETWORK") || "bradbury",
      chain_rpc: get.("GENLAYER_CHAIN_RPC"),
      node_rpc: get.("GENLAYER_NODE_RPC"),
      factory: get.("ORACLE_FACTORY"),
      create_message_fees: int(get.("ORACLE_CREATE_MESSAGE_FEES"), 0),
      source_check: get.("SOURCE_CHECK_CONTRACT"),
      evidence_proxy_url: get.("EVIDENCE_PROXY_URL"),
      evidence_write_token: get.("EVIDENCE_PROXY_WRITE_TOKEN"),
      sorsa_api_key: get.("SORSA_API_KEY"),
      sorsa_base_url: get.("SORSA_BASE_URL"),
      database_url: get.("DATABASE_URL"),
      intake_token: get.("INTAKE_API_TOKEN"),
      operator_token: get.("OPERATOR_API_TOKEN"),
      mcp_token: get.("MCP_API_TOKEN"),
      port: int(get.("PORT"), 4000),
      shards: int(get.("ORACLE_SHARDS"), 4),
      freeze: if(get.("ORACLE_FREEZE") == "skip", do: :skip, else: :required),
      source_blocklist_path: get.("SOURCE_BLOCKLIST_PATH"),
      finder_model: get.("ORACLE_FINDER_MODEL"),
      env: env
    }

    case errors(cfg) do
      [] -> {:ok, cfg}
      errs -> {:error, errs}
    end
  end

  defp errors(c) do
    [
      {c.network not in ["bradbury", "clarke"], "GENLAYER_NETWORK must be bradbury or clarke"},
      {c.mode == :prod and c.client == :mock, "ORACLE_CLIENT=mock is refused in prod"},
      {c.mode == :prod and is_nil(c.database_url), "DATABASE_URL is required in prod"},
      {c.client == :genlayer and is_nil(c.factory), "ORACLE_FACTORY is required"},
      {c.client == :genlayer and is_nil(c.node_rpc),
       "GENLAYER_NODE_RPC is required (the public chain RPC does not serve gen_call)"},
      {c.mode == :prod and not is_nil(c.env["ORACLE_PRIVATE_KEY"]),
       "ORACLE_PRIVATE_KEY is refused in prod (use ORACLE_SIGNER=aws_kms)"},
      {c.shards < 1 or c.shards > 64, "ORACLE_SHARDS must be 1..64"},
      {not is_nil(c.evidence_proxy_url) and
         not String.starts_with?(c.evidence_proxy_url, "https://") and c.mode == :prod,
       "EVIDENCE_PROXY_URL must be https in prod"}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp int(nil, d), do: d

  defp int(v, d) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> d
    end
  end
end

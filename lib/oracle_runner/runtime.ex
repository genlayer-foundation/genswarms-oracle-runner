defmodule OracleRunner.Runtime do
  @moduledoc """
  Boot-time wiring: from `OracleRunner.Config` to live handles (stores, signer,
  GenLayer client, readers). Held in `:persistent_term` for the swarm file.
  """

  require Logger

  alias Genswarms.Oracle.{Client, EvidenceReader, SourceBlocklist, Store}

  @key {__MODULE__, :runtime}

  def get, do: :persistent_term.get(@key)
  def put(rt), do: :persistent_term.put(@key, rt)

  @doc "Build the runtime. Starts the signer (or the mock chain) under `sup`."
  @mock_factory "0x00000000000000000000000000000000000fac01"
  @mock_source_check "0x00000000000000000000000000000000000005c1"

  def boot(cfg, sup) do
    # The mock chain has its own factory and SourceCheck; point at them unless told otherwise.
    cfg =
      if cfg.client == :mock,
        do: %{
          cfg
          | factory: cfg.factory || @mock_factory,
            source_check: cfg.source_check || @mock_source_check
        },
        else: cfg

    db? = cfg.database_url != nil
    store_mod = if db?, do: OracleRunner.OracleStore, else: Store.Memory
    evm_store = if db?, do: OracleRunner.EvmStore, else: Genswarms.Evm.Store.Memory

    unless db? do
      Logger.warning(
        "[oracle-runner] DATABASE_URL unset: in-memory stores, state is lost on restart (dev only)"
      )

      Store.Memory.ensure_started()
      Genswarms.Evm.Store.Memory.ensure_started()
      OracleRunner.Registry.Memory.ensure_started()
      OracleRunner.Snapshots.Memory.ensure_started()
      Application.put_env(:oracle_runner, :registry, OracleRunner.Registry.Memory)
      Application.put_env(:oracle_runner, :snapshots, OracleRunner.Snapshots.Memory)
    end

    # The swarm config must hold no structs (see OracleRunner.ClientRef): pass a reference.
    {mod, ctx} = client(cfg, sup, evm_store)
    {client_mod, client_ctx} = OracleRunner.ClientRef.put(:oracle_client, mod, ctx)

    source_check_opts =
      if cfg.source_check do
        %{
          client_mod: client_mod,
          client_ctx: client_ctx,
          contract: cfg.source_check,
          store_mod: store_mod,
          source_blocklist_path: cfg.source_blocklist_path
        }
      end

    readers =
      if cfg.sorsa_api_key,
        do: %{
          "tweet_proxy" =>
            {EvidenceReader.Sorsa,
             Enum.reject(
               [api_key: cfg.sorsa_api_key, base_url: cfg.sorsa_base_url],
               &is_nil(elem(&1, 1))
             )}
        },
        else: %{}

    evidence_proxy =
      if cfg.evidence_proxy_url && cfg.evidence_write_token,
        do: %{url: cfg.evidence_proxy_url, write_token: cfg.evidence_write_token}

    %{
      cfg: cfg,
      swarm_name: "oracle-runner",
      store_mod: store_mod,
      client_mod: client_mod,
      client_ctx: client_ctx,
      source_check_opts: source_check_opts,
      readers: readers,
      evidence_proxy: evidence_proxy,
      notify: nil,
      blocklist: SourceBlocklist.from_config!(%{source_blocklist_path: cfg.source_blocklist_path})
    }
  end

  defp client(%{client: :mock} = cfg, sup, _evm_store) do
    Logger.warning(
      "[oracle-runner] ORACLE_CLIENT=mock: in-memory GenLayer, nothing reaches a chain"
    )

    {:ok, _} =
      Supervisor.start_child(sup, %{
        id: :mock_chain,
        start:
          {Client.Mock, :start_link,
           [[name: OracleRunner.MockChain, factory: cfg.factory, source_check: cfg.source_check]]}
      })

    {Client.Mock, OracleRunner.MockChain}
  end

  defp client(cfg, sup, evm_store) do
    net =
      Genswarms.GenLayer.Network.profile(
        network_name(cfg.network),
        Enum.reject([chain_rpc: cfg.chain_rpc, genlayer_rpc: cfg.node_rpc], &is_nil(elem(&1, 1)))
      )

    {:ok, key} = Genswarms.Evm.Key.load(mode: cfg.mode, prefix: "ORACLE", env: cfg.env)

    {:ok, _} =
      Supervisor.start_child(
        sup,
        {Genswarms.Evm.Signer,
         rpc: net.chain_rpc,
         chain_id: net.chain_id,
         key: key,
         store_mod: evm_store,
         mode: cfg.mode,
         name: OracleRunner.Signer}
      )

    chain =
      Genswarms.Evm.Chain.new(
        rpc: net.chain_rpc,
        chain_id: net.chain_id,
        signer: OracleRunner.Signer
      )

    {Client.GenLayer,
     Client.GenLayer.new(network: net, chain: chain, create_message_fees: cfg.create_message_fees)}
  end

  @doc "Settings for the HTTP layer."
  def settings(rt) do
    %{
      mode: rt.cfg.mode,
      intake_token: rt.cfg.intake_token,
      operator_token: rt.cfg.operator_token,
      mcp_token: rt.cfg.mcp_token,
      evidence_write_token: rt.cfg.evidence_write_token,
      spec_opts: [blocklist: rt.blocklist, resolver: &Genswarms.Oracle.UrlGate.resolve_host/1],
      job_store: rt.store_mod,
      source_check_opts:
        rt.source_check_opts && Genswarms.Oracle.SourceCheck.opts_from(rt.source_check_opts),
      owner: :oracle_owner,
      router: :oracle_router
    }
  end

  # Config.load/1 admits only these two. Not String.to_existing_atom/1: the atom lives in
  # genswarms-genlayer's Network module, which is not loaded yet at boot in dev, so the
  # lookup raised for "bradbury".
  defp network_name("bradbury"), do: :bradbury
  defp network_name("clarke"), do: :clarke
end

defmodule OracleRunner.SwarmConfig do
  @moduledoc """
  Builds the genswarms swarm map (`runner.swarm.exs` evaluates `build/1`) from the
  booted runtime: the GenLayer client context, the stores and the config.

  Objects: `oracle_owner` (this app), `oracle_router`, `oracle_shard_0..n-1`,
  `oracle_source_check` (when `SOURCE_CHECK_CONTRACT` is set), `oracle_health`.
  Objects deliver to each other directly (`deliver_message/4`); messages to an agent
  go through the genswarms router and its topology (`OracleRunner.Delivery`).

  Agents: `evidence_finder` (A11) when `ORACLE_FINDER_MODEL` is set (local subzeroclaw
  backend, skill `priv/skills/evidence_finder.md`). Otherwise an inert `oracle_idle`
  agent on the mock backend, because genswarms refuses a swarm with no agents.
  """

  alias Genswarms.Oracle

  def build(rt) do
    cfg = rt.cfg
    swarm = rt.swarm_name
    shard_names = for i <- 0..(cfg.shards - 1), do: String.to_atom("oracle_shard_#{i}")

    finder = if rt.cfg[:finder_model], do: :evidence_finder
    deliver = OracleRunner.Delivery.fun(swarm, if(finder, do: [finder], else: []))

    common = %{
      deliver_fn: deliver,
      swarm_name: swarm,
      store_mod: rt.store_mod,
      client_mod: rt.client_mod,
      client_ctx: rt.client_ctx,
      mode: cfg.mode,
      notify: rt.notify
    }

    shards =
      for {name, i} <- Enum.with_index(shard_names) do
        %{
          name: name,
          handler: Oracle.Shard,
          config:
            Map.merge(common, %{
              name: name,
              shard: i,
              shard_count: cfg.shards,
              factory: cfg.factory,
              freeze: cfg.freeze,
              readers: rt.readers,
              evidence_proxy: rt.evidence_proxy,
              source_blocklist_path: cfg.source_blocklist_path,
              finder: finder
            })
        }
      end

    source_check =
      if rt.source_check_opts do
        [
          %{
            name: :oracle_source_check,
            handler: Oracle.SourceCheck,
            config:
              Map.merge(rt.source_check_opts, %{
                name: :oracle_source_check,
                swarm_name: swarm,
                deliver_fn: deliver,
                requesters: [:oracle_owner],
                mode: cfg.mode
              })
          }
        ]
      else
        []
      end

    agents =
      if finder do
        [
          %{
            name: finder,
            backend: :local,
            model: cfg.finder_model,
            skills: [Application.app_dir(:oracle_runner, "priv/skills/evidence_finder.md")]
          }
        ]
      else
        [%{name: :oracle_idle, backend: :mock, skills: []}]
      end

    topology = if finder, do: [{:oracle_router, finder}, {finder, :oracle_router}], else: []

    %{
      name: swarm,
      agents: agents,
      objects:
        [
          %{
            name: :oracle_owner,
            handler: OracleRunner.Owner,
            config: %{
              name: :oracle_owner,
              swarm_name: swarm,
              deliver_fn: deliver,
              preflight: rt.source_check_opts != nil
            }
          },
          %{
            name: :oracle_router,
            handler: Oracle.Router,
            config: %{
              name: :oracle_router,
              swarm_name: swarm,
              deliver_fn: deliver,
              finder: finder,
              owner: :oracle_owner,
              shard_count: cfg.shards,
              shard_names: shard_names,
              store_mod: rt.store_mod,
              operator_sources: [:operator],
              evidence_sources: [:oracle_owner | List.wrap(finder)]
            }
          },
          %{
            name: :oracle_health,
            handler: Oracle.Health,
            config: Map.merge(common, %{name: :oracle_health})
          }
        ] ++ shards ++ source_check,
      topology: topology,
      options: %{log_level: :info}
    }
  end
end

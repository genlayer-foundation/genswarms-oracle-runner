defmodule OracleRunner.Test.Stack do
  @moduledoc false
  # The runner's objects (owner + oracle keeper + source check) on the genswarms-oracle
  # in-process harness, with Client.Mock, memory stores and a settable clock.

  alias Genswarms.Oracle.{Client, Harness, Router, Shard, SourceCheck, Store}
  alias OracleRunner.{Owner, Registry, Settings, Snapshots}

  @public {93, 184, 216, 34}

  def resolver, do: fn _ -> {:ok, [@public]} end

  def start(opts \\ []) do
    {:ok, clock} = Agent.start_link(fn -> Keyword.get(opts, :t0, 1_900_000_000) end)
    now = fn -> Agent.get(clock, & &1) end

    Store.Memory.ensure_started()
    Store.Memory.reset()
    Registry.Memory.ensure_started()
    Registry.Memory.reset()
    Snapshots.Memory.ensure_started()
    Snapshots.Memory.reset()
    Application.put_env(:oracle_runner, :registry, Registry.Memory)
    Application.put_env(:oracle_runner, :snapshots, Snapshots.Memory)

    {:ok, mock} = Client.Mock.start_link(now_fn: now)
    {:ok, bus} = Harness.start_link()
    Application.put_env(:oracle_runner, :deliver_fn, Harness.deliver_fn(bus))

    Harness.host(bus, :oracle_owner, Owner, %{})

    Harness.host(bus, :oracle_router, Router, %{
      owner: :oracle_owner,
      shard_count: 2,
      store_mod: Store.Memory,
      operator_sources: [:operator]
    })

    for i <- 0..1 do
      Harness.host(bus, String.to_atom("oracle_shard_#{i}"), Shard, %{
        shard: i,
        shard_count: 2,
        store_mod: Store.Memory,
        client_mod: Client.Mock,
        client_ctx: mock,
        factory: "0x00000000000000000000000000000000000fac01",
        now_ms_fn: fn -> now.() * 1000 end,
        async?: false,
        poll_interval_ms: 1_000,
        min_backoff_ms: 1_000,
        auto_tick: false,
        resolver: resolver(),
        notify: false
      })
    end

    sc_opts = %{
      client_mod: Client.Mock,
      client_ctx: mock,
      contract: "0x00000000000000000000000000000000000005c1",
      store_mod: Store.Memory,
      resolver: resolver(),
      now_s: now,
      sleep_fn: fn _ -> :ok end,
      poll_interval_ms: 1
    }

    Harness.host(
      bus,
      :oracle_source_check,
      SourceCheck,
      Map.put(sc_opts, :requesters, [:oracle_owner])
    )

    Settings.put(%{
      intake_token: "intake-t",
      operator_token: "op-t",
      evidence_write_token: "proxy-t",
      mcp_token: Keyword.get(opts, :mcp_token),
      resolver: resolver(),
      spec_opts: [resolver: resolver()],
      job_store: Store.Memory,
      source_check_opts: SourceCheck.opts_from(sc_opts),
      owner: :oracle_owner,
      router: :oracle_router,
      fetch_fn: Keyword.get(opts, :fetch_fn)
    })

    %{bus: bus, mock: mock, clock: clock}
  end

  def tick(%{bus: bus, clock: clock}, s \\ 2) do
    Agent.update(clock, &(&1 + s))
    Harness.send_msg(bus, :oracle_router, :oracle_owner, ~s({"action":"tick"}))
    settle(bus)
  end

  def settle(%{bus: bus}), do: settle(bus)
  def settle(bus), do: Harness.settle(bus, 4)

  def advance(%{clock: c}, s), do: Agent.update(c, &(&1 + s))
  def now(%{clock: c}), do: Agent.get(c, & &1)

  def await(fun, tries \\ 200) do
    case fun.() do
      v when v in [nil, false] and tries > 0 ->
        Process.sleep(10)
        await(fun, tries - 1)

      v ->
        v
    end
  end

  def spec(id, at, extra \\ %{}) do
    Map.merge(
      %{
        "id" => id,
        "kind" => "web",
        "title" => "Will the example team win the 2030 final?",
        "description" => "Resolves from the official results page.",
        "outcomes" => ["Yes", "No"],
        "rules" => ["The official final score decides."],
        "resolution_date" => Genswarms.Oracle.Time.iso(at),
        "sources" => %{"domains" => ["example.org"]}
      },
      extra
    )
  end
end

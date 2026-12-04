defmodule OracleRunner.ClientRef do
  @moduledoc """
  A `Genswarms.Oracle.Client` that stands in for the live client in swarm object config.

  genswarms evaluates `runner.swarm.exs` through `Genswarms.Config.Loader`, which walks
  every map in the config with `Map.new/2`. A struct is a map without `Enumerable`, so the
  live `%Genswarms.Oracle.Client.GenLayer{}` context made the swarm fail to start
  (`Protocol.UndefinedError`). The mock context is a plain tuple and never hit it.

  The runtime stores the real `{module, ctx}` under a key in `:persistent_term`; the swarm
  config carries only this module and the key (an atom), and every call is delegated.
  """

  @behaviour Genswarms.Oracle.Client

  @doc "Store `{mod, ctx}` under `key`; returns `{__MODULE__, key}` for the swarm config."
  def put(key, mod, ctx) when is_atom(key) do
    :persistent_term.put({__MODULE__, key}, {mod, ctx})
    {__MODULE__, key}
  end

  @doc "The stored `{mod, ctx}`."
  def get(key), do: :persistent_term.get({__MODULE__, key})

  @impl true
  def mode(key), do: call(key, :mode, [])

  @impl true
  def address(key), do: call(key, :address, [])

  @impl true
  def write(key, action_key, to, method, args, opts \\ []),
    do: call(key, :write, [action_key, to, method, args, opts])

  @impl true
  def tx_status(key, tx_id), do: call(key, :tx_status, [tx_id])

  @impl true
  def read(key, to, method, args), do: call(key, :read, [to, method, args])

  @impl true
  def deploy(key, action_key, code, args, opts),
    do: call(key, :deploy, [action_key, code, args, opts])

  @impl true
  def health(key) do
    {mod, ctx} = get(key)
    if function_exported?(mod, :health, 1), do: mod.health(ctx), else: :ok
  end

  defp call(key, fun, args) do
    {mod, ctx} = get(key)
    apply(mod, fun, [ctx | args])
  end
end

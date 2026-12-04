defmodule OracleRunner.Bus do
  @moduledoc """
  How code outside the swarm (HTTP handlers) talks to swarm objects:
  `deliver(to, from, json)`. Production: `Genswarms.Objects.ObjectServer.deliver_message/4`
  under the runner's swarm name. Tests: the genswarms-oracle in-process harness.
  """

  def deliver(to, from, json) when is_binary(json), do: deliver_fn().(to, from, json)
  def deliver(to, from, msg), do: deliver(to, from, Jason.encode!(msg))

  def deliver_fn do
    Application.get_env(:oracle_runner, :deliver_fn) ||
      Genswarms.Oracle.Deliver.default(
        Application.get_env(:oracle_runner, :swarm_name, "oracle-runner")
      )
  end
end

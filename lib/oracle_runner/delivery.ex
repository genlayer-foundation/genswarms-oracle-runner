defmodule OracleRunner.Delivery do
  @moduledoc """
  The `deliver_fn` the runner gives every oracle object: objects get a direct
  `ObjectServer.deliver_message/4`; agent names go through the genswarms router (so the
  topology applies and the agent's inbox is used).
  """

  def fun(swarm, agents) do
    agents = MapSet.new(agents, &to_string/1)

    fn to, from, json ->
      if MapSet.member?(agents, to_string(to)),
        do: apply(Genswarms.Routing.Router, :route, [swarm, from, to, json]),
        else: apply(Genswarms.Objects.ObjectServer, :deliver_message, [swarm, to, from, json])
    end
  end
end

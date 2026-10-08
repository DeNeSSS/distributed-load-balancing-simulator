defmodule LoadBalancer.RoundRobin do
  @moduledoc "Deterministic round-robin routing"

  @behaviour LoadBalancer

  def select_node([], _state), do: node()

  def select_node(nodes, state) do
    index = Map.get(state, :index, 0)
    node = Enum.at(nodes, rem(index, length(nodes)))
    {node, Map.put(state, :index, index + 1)}
  end

  def name() do
    "round-robin"
  end
end

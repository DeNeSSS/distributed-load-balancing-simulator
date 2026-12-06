defmodule LoadBalancer.RoundRobin do
  @moduledoc "Deterministic round-robin routing"

  use LoadBalancer

  @impl LoadBalancer
  def name(), do: "Round Robin"

  @impl LoadBalancer
  def init_state(_params) do
    %{index: 0}
  end

  @impl LoadBalancer
  def select_node([], state, _params), do: {node(), state}

  def select_node(nodes, state, _params) do
    index = Map.get(state, :index, 0)
    node = Enum.at(nodes, rem(index, length(nodes)))
    {node, Map.put(state, :index, index + 1)}
  end
end

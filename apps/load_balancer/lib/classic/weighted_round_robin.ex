defmodule LoadBalancer.SmoothWeightedRoundRobin do
  @moduledoc """
  Smooth Weighted Round Robin (SWRR) load balancer strategy.
  Nagy súlyokat is hatékonyan, egyenletes elosztással kezel.
  """

  use LoadBalancer

  @impl LoadBalancer
  def name(), do: "Smooth Weighted Round Robin"

  @impl LoadBalancer
  def init_state(_params) do
    %{
      total_weight: 0,
      weights: %{}
    }
  end

  @impl LoadBalancer
  def add_node(node, %{max_load: weight}, state) do
    new_total_weight = Map.get(state, :total_weight) + weight
    new_weights = Map.put(Map.get(state, :weights), node, %{weight: weight, current_weight: 0})
    %{state | total_weight: new_total_weight, weights: new_weights}
  end

  @impl LoadBalancer
  def remove_node(node, state) do
    new_total_weight = Map.get(state, :total_weight, 0) - Map.get(state, :weights, %{})[node].weight
    new_weights = Map.delete(Map.get(state, :weights, %{}), node)
    %{state | total_weight: new_total_weight, weights: new_weights}
  end

  @impl LoadBalancer
  def select_node([], state, _params), do: {node(), state}

  def select_node(nodes, state, _params) do
    updated_weights =
      Enum.reduce(nodes, state.weights, fn node, acc ->
        update_in(acc[node].current_weight, &(&1 + acc[node].weight))
      end)

    best_node = Enum.max_by(nodes, fn node -> updated_weights[node].current_weight end)

    new_weights =
      update_in(updated_weights[best_node].current_weight, &(&1 - state.total_weight))

    {best_node, %{state | weights: new_weights}}
  end
end

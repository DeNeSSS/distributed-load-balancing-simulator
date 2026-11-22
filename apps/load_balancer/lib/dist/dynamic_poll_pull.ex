defmodule LoadBalancer.DynamicPollPull do
  @moduledoc """
  This module implements a dynamic pull strategy for load balancing.
  It allows for the distribution of requests to different nodes based on their current load and availability.
  """
  use LoadBalancer
  alias LoadBalancer.Util

  @impl LoadBalancer
  def select_node(nodes, state, _request) do
    case Util.steal?(state) do
      false ->
        {node(), :no_state}

      true ->
        count = Util.steal_count(state) - 1
        nodes_with_info =
          Enum.map(nodes, fn node ->
            {node, Util.get_node_info(Util.route_by(), node), Util.get_node_info(:queue, node)}
          end)

        {Util.get_nodes_to_steal(count, state, nodes_with_info), :no_state}
    end
  end

  @impl LoadBalancer
  def name() do
    "Dynamic poll pull, route by: #{Util.route_by()}"
  end
end

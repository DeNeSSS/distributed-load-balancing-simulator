defmodule LoadBalancer.DynamicPollPull do
  @moduledoc """
  This module implements a dynamic pull strategy for load balancing.
  It allows for the distribution of requests to different nodes based on their current load and availability.
  """
  use LoadBalancer
  alias LoadBalancer.Util

  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(nodes, lb_state, %{state: state}) do
    case Util.steal?(state) do
      false ->
        {node(), lb_state}

      true ->
        count = Util.steal_count(state) - 1
        route_by = Util.route_by()
        local_value = Util.local_node_info(route_by, state)

        route_info = Map.new(Util.parallel_get_all_node_info(route_by, nodes))
        queue_info = Map.new(Util.parallel_get_all_node_info(:queue, nodes))

        nodes_with_info =
          Enum.map(nodes, fn remote_node ->
            {remote_node, Map.get(route_info, remote_node, :infinity),
             Map.get(queue_info, remote_node, :infinity)}
          end)
          |> Enum.filter(fn {_remote_node, remote_value, _queue_length} ->
            Util.route_to_node?(route_by, local_value, remote_value)
          end)

        {Util.get_nodes_to_steal(count, state, nodes_with_info), lb_state}
    end
  end

  @impl LoadBalancer
  def name(), do: "Dynamic poll pull, route by: #{Util.route_by()}"
end

defmodule LoadBalancer.DynamicPollPull do
  @moduledoc """
  This module implements a dynamic pull strategy for load balancing.
  It allows for the distribution of requests to different nodes based on their current load and availability.
  """
  use LoadBalancer
  alias LoadBalancer.Util

  @min_queue_size 10
  @route_by :queue # :queue, :avg_response_time, :last_x_response_time

  @impl LoadBalancer
  def select_node(nodes, state, _request) do
    case Util.steal?(state, @min_queue_size) do
      false ->
        {node(), :no_state}

      true ->
        count = Util.steal_count(state, @min_queue_size) - 1
        {steal_tasks(count, state, nodes), :no_state}
    end
  end

 defp steal_tasks(count, state, nodes) do
    nodes_with_info =
      Enum.map(nodes, fn node ->
        {node, Util.get_node_info(@route_by, node), Util.get_node_info(:queue, node)}
      end)

    Enum.sort(nodes_with_info, fn {_, info1, _}, {_, info2, _} ->
      info1 < info2
    end)
    |> Enum.filter(fn {_, _, queue_size} -> queue_size >   length(state.request_queue) end)
    |> Enum.take(count)
    |> Enum.map(fn {node, _info, _queue_size} -> node end)
  end

  @impl LoadBalancer
  def name() do
    "Dynamic poll pull, route by: #{@route_by}"
  end

end

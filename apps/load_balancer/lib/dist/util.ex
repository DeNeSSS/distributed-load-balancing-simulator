defmodule LoadBalancer.Util do
  @moduledoc """
  Utility functions for the LoadBalancer application.
  """

  def route?(state, max_queue_size) do
    length(state.request_queue) >= max_queue_size
  end

  def steal?(state, min_queue_size) do
    length(state.request_queue) < min_queue_size
  end

  def steal_count(state, min_queue_size) do
    min_queue_size - length(state.request_queue)
  end

  def route(route_by, nodes) do
    {node, } =
      Enum.min_by(nodes, fn node ->
        get_node_info(route_by, node)
      end)

    node
  end

  def get_node_info(:queue, node) do
    serverState = :rpc.call(node, ServerNode, :get_server_state, [])
    length(serverState.request_queue)
  end
  def get_node_info(:avg_response_time, node) do
    statisticsData = :rpc.call(node, ServerNode, :get_statistics_data, [])
    statisticsData.avg_response_time
  end
  def get_node_info(:last_x_response_time, node) do
    statisticsData = :rpc.call(node, ServerNode, :get_statistics_data, [])
    statisticsData.last_x_response_time
  end
  def get_node_info(_route_by, _node) do
    raise "Invalid route_by option"
  end

end

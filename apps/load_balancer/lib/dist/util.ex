defmodule LoadBalancer.Util do
  @moduledoc """
  Utility functions for the LoadBalancer application.
  """

###---------------------------
### Env variables getters
###---------------------------

@def_max_queue_size 10
@def_min_queue_size 5
@def_update_interval 500
@def_route_by :queue

  def max_queue_size do
    env_integer("MAX_QUEUE_SIZE", @def_max_queue_size)
  end

  def min_queue_size() do
    env_integer("MIN_QUEUE_SIZE", @def_min_queue_size)
  end

  def update_interval do
    env_integer("UPDATE_INTERVAL", @def_update_interval)
  end

  def route_by do
    env_value =
      System.get_env("ROUTE_BY") ||
      @def_route_by

    case env_value do
      "queue" -> :queue
      "avg_response_time" -> :avg_response_time
      "last_x_response_time" -> :last_x_response_time
      value -> raise "Invalid DISTLB_ROUTE_BY: #{value}"
    end
  end

  defp env_integer(primary_name, default) do
    env_value =
      System.get_env(primary_name) ||
        Integer.to_string(default)

    case Integer.parse(env_value) do
      {value, ""} when value >= 0 ->
        value

      _ ->
        raise "Invalid #{primary_name}: #{env_value}"
    end
  end

###---------------------------
### Utility functions
###---------------------------

  def route?(state) do
    length(state.request_queue) >= max_queue_size()
  end

  def steal?(state) do
    length(state.request_queue) < min_queue_size()
  end

  def steal_count(state) do
    min_queue_size() - length(state.request_queue)
  end

  def route(nodes) do
    route_by = route_by()

    {node, _value} =
      Enum.min_by(nodes, fn node ->
        get_node_info(route_by, node)
      end)

    node
  end

  def get_node_info(:queue, node) do
    server_state = :rpc.call(node, ServerNode, :get_server_state, [])
    length(server_state.request_queue)
  end

  def get_node_info(:avg_response_time, node) do
    statistics_data = :rpc.call(node, ServerNode, :get_statistics_data, [])
    statistics_data.avg_response_time
  end

  def get_node_info(:last_x_response_time, node) do
    statistics_data = :rpc.call(node, ServerNode, :get_statistics_data, [])
    statistics_data.last_x_response_time
  end

  def get_node_info(_route_by, _node) do
    raise "Invalid route_by option"
  end

  def get_nodes_to_steal(count, state, nodes_with_info) do
    # The nodes are sorted in descending order based on the selected routing criteria (info1 > info2).
    # This means that nodes with higher values for the selected routing criteria will be prioritized for task stealing.
    Enum.sort(nodes_with_info, fn {_, info1, _}, {_, info2, _} ->
      info1 > info2
    end)
    |> Enum.filter(fn {_, _, queue_size} -> queue_size > length(state.request_queue) end)
    |> Enum.take(count)
    |> Enum.map(fn {node, _info, _queue_size} -> node end)
  end
end

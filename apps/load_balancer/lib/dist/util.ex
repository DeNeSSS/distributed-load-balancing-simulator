defmodule LoadBalancer.Util do
  @moduledoc """
  Utility functions for the LoadBalancer application.
  """

  ### ---------------------------
  ### Env variables getters
  ### ---------------------------

  @def_max_queue_size 10
  @def_min_queue_size 5
  @def_update_interval 300
  @def_route_by "queue"
  @def_queue_threshold 5
  @def_avg_response_time_threshold 1
  @def_last_x_threshold 5
  @max_hop_count 10
  @node_info_rpc_timeout_ms 100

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
      "last_x_average" -> :last_x_response_time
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

  ### ---------------------------
  ### Utility functions
  ### ---------------------------

  def route?(state, request) do
    length(state.request_queue) + 1 >= max_queue_size() &&
      request.metadata[:hop_count] < @max_hop_count
  end

  def steal?(state) do
    length(state.request_queue) < min_queue_size()
  end

  def steal_count(state) do
    min_queue_size() - length(state.request_queue)
  end

  def route([], _local_state), do: node()

  def route(nodes, _local_state) do
    route_by = route_by()

    parallel_get_all_node_info(route_by, nodes)
    |> Enum.min_by(fn {_node, value} -> value end, fn -> {node(), nil} end)
    |> elem(0)
  end

  def local_node_info(:queue, state), do: length(state.request_queue)

  def local_node_info(:avg_response_time, state),
    do: state.statistics_data.avg_response_time

  def local_node_info(:last_x_response_time, state),
    do: state.statistics_data.last_x_response_time

  @spec route_to_node?(number(), number()) :: boolean()
  def route_to_node?(remote_value, local_value),
    do: route_to_node?(route_by(), remote_value, local_value)

  @spec route_to_node?(atom(), number(), number()) :: boolean()
  def route_to_node?(:queue, remote_value, local_value)
      when is_number(remote_value) and is_number(local_value),
      do: remote_value < local_value - env_integer("QUEUE_THRESHOLD", @def_queue_threshold)

  def route_to_node?(:avg_response_time, remote_value, local_value)
      when is_number(remote_value) and is_number(local_value),
      do:
        remote_value <
          local_value -
            env_integer("AVG_RESPONSE_TIME_THRESHOLD", @def_avg_response_time_threshold)

  def route_to_node?(:last_x_response_time, remote_value, local_value)
      when is_number(remote_value) and is_number(local_value),
      do: remote_value < local_value - env_integer("LAST_X_THRESHOLD", @def_last_x_threshold)

  def route_to_node?(_route_by, _remote_value, _local_value), do: false

  def get_node_info(route_by, node) do
    try do
      do_get_node_info(route_by, node)
    rescue
      _error in [KeyError, BadMapError] -> :infinity
    catch
      :exit, _ -> :infinity
    end
  end

  @spec parallel_get_all_node_info(atom(), [node()]) :: [{node(), number() | :infinity}]
  def parallel_get_all_node_info(route_by, nodes) do
    nodes
    |> Task.async_stream(
      fn remote_node -> get_node_info(route_by, remote_node) end,
      max_concurrency: max(length(nodes), 1),
      timeout: @node_info_rpc_timeout_ms + 100,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.zip(nodes)
    |> Enum.map(fn
      {{:ok, info}, remote_node} -> {remote_node, info}
      {{:exit, _reason}, remote_node} -> {remote_node, :infinity}
    end)
  end

  def do_get_node_info(:avg_response_time, node) do
    statistics_data =
      :rpc.call(node, ServerNode, :get_statistics_data, [], @node_info_rpc_timeout_ms)

    statistics_data.avg_response_time
  end

  def do_get_node_info(:last_x_response_time, node) do
    statistics_data =
      :rpc.call(node, ServerNode, :get_statistics_data, [], @node_info_rpc_timeout_ms)

    statistics_data.last_x_response_time
  end

  def do_get_node_info(:queue, node) do
    server_state = :rpc.call(node, ServerNode, :get_server_state, [], @node_info_rpc_timeout_ms)
    length(server_state.request_queue)
  end

  def do_get_node_info(_route_by, _node) do
    raise "Invalid route_by option"
  end

  def get_nodes_to_steal(count, state, nodes_with_info) do
    nodes_with_info
    |> Enum.filter(fn {_, info, queue_size} ->
      is_number(info) and is_integer(queue_size) and queue_size > length(state.request_queue)
    end)
    |> Enum.sort(fn {_, info1, _}, {_, info2, _} -> info1 > info2 end)
    |> Enum.take(count)
    |> Enum.map(fn {node, _info, _queue_size} -> node end)
  end
end

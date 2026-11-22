defmodule LoadBalancer.MinResponseTime do
  @moduledoc "Min response time routing across available nodes."

  use LoadBalancer

  @time_avarage_window 500

  @impl LoadBalancer
  def name() do
    "minimum response time"
  end

  @doc "Selects the node with the least number of tasks."
  @impl LoadBalancer
  def select_node(nodes, _state, _params) do
    {selected_node, _task_count} =
      Enum.reduce(
        nodes,
        {List.first(nodes), get_min_response_time(List.first(nodes))},
        fn node, {acc_node, acc_state} ->
          node_task_count = get_min_response_time(node)

          if node_task_count < acc_state do
            {node, node_task_count}
          else
            {acc_node, acc_state}
          end
        end
      )

    {selected_node, :no_state}
  end

  defp get_min_response_time(node) do
    statistics_data = :rpc.call(node, ServerNode, :get_statistics_data, [])

    last_requests =
      Enum.filter(
        statistics_data.executed_requests,
        fn {start_time, _, _request} ->
          DateTime.diff(start_time, DateTime.utc_now()) < @time_avarage_window
        end
      )

    case last_requests do
      [] -> 0
      _ -> calculate_average_response_time(last_requests)
    end
  end

  defp calculate_average_response_time(last_requests) do
    last_requests_time =
      Enum.map(last_requests, fn {start_time, end_time, _request} -> DateTime.diff(end_time, start_time) end)

    Enum.sum(last_requests_time) / Enum.count(last_requests_time)
  end
end

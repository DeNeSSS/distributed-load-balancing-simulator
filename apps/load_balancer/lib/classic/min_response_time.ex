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

    lastRequests =
      Enum.filter(
        statistics_data.executed_requests,
        fn {startT, _, _request} ->
          DateTime.diff(startT, DateTime.utc_now()) < @time_avarage_window
        end
      )

    case lastRequests do
      [] -> 0
      _ -> calculate_average_response_time(lastRequests)
    end
  end

  defp calculate_average_response_time(lastRequests) do
    lastRequestsTime =
      Enum.map(lastRequests, fn {startT, endT, _request} -> DateTime.diff(endT, startT) end)

    Enum.sum(lastRequestsTime) / Enum.count(lastRequestsTime)
  end
end

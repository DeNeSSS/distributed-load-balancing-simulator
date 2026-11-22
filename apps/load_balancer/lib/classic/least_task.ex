defmodule LoadBalancer.LeastTask do
  @moduledoc "Least task routing across available nodes."

  use LoadBalancer

  @impl LoadBalancer
  def name() do
    "least task"
  end

  @doc "Selects the node with the least number of tasks."
  @impl LoadBalancer
  def select_node(nodes, _state, _params) do
    {selected_node, _task_count} =
      Enum.reduce(nodes, {List.first(nodes), get_task_count(List.first(nodes))}, fn node,
                                                                                    {acc_node,
                                                                                     acc_state} ->
        node_task_count = get_task_count(node)

        if node_task_count < acc_state do
          {node, node_task_count}
        else
          {acc_node, acc_state}
        end
      end)

    {selected_node, :no_state}
  end

  defp get_task_count(node) do
    server_state = :rpc.call(node, ServerNode, :get_server_state, [])
    server_state.current_load + length(server_state.request_queue)
  end
end

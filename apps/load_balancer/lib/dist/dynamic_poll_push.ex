defmodule LoadBalancer.DynamicPollPush do
  @moduledoc "Push-based routing across available nodes."

  use LoadBalancer
  alias LoadBalancer.Util

  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(nodes, lb_state, %{state: state, request: request}) do
    case Util.route?(state, request) do
      true ->
        route_by = Util.route_by()
        local_value = Util.local_node_info(route_by, state)

        {target_node, remote_value} =
          Util.parallel_get_all_node_info(route_by, nodes)
          |> Enum.min_by(fn {_candidate, value} -> value end, fn -> {node(), nil} end)

        if target_node != node() and
             Util.route_to_node?(route_by, remote_value, local_value) do
          {target_node, lb_state}
        else
          {node(), lb_state}
        end

      false ->
        {node(), lb_state}
    end
  end
end

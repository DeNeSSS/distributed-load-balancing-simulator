defmodule LoadBalancer.PeriodicPollPush do
  @moduledoc "Periodic poll push-based routing across available nodes."

  use LoadBalancer
  alias LoadBalancer.Util
  alias LoadBalancer.PeriodicPoll

  @doc "Selects all nodes for a key."
  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(available_nodes, lb_state, %{state: state, request: request}) do
    case Util.route?(state, request) do
      false ->
        {node(), lb_state}

      true ->
        nodes =
          __MODULE__
          |> PeriodicPoll.get_nodes()
          |> Enum.filter(fn {candidate, info} ->
            candidate in available_nodes and is_number(info)
          end)

        {selected_node, selected_info} =
          Enum.min_by(nodes, fn {_candidate, info} -> info end, fn -> {node(), nil} end)

        local_info = Util.local_node_info(Util.route_by(), state)

        if selected_node != node() and
             Util.route_to_node?(Util.route_by(), selected_info, local_info) do
          {selected_node, lb_state}
        else
          {node(), lb_state}
        end
    end
  end

  @impl LoadBalancer
  def name(), do: "Periodic poll push, route by: #{Util.route_by()}"

  @impl LoadBalancer
  def init_state(_opts) do
    PeriodicPoll.start_link(name: __MODULE__, route_by: Util.route_by())
  end

  @impl LoadBalancer
  def add_node(node, _params, _state) do
    PeriodicPoll.add_node(__MODULE__, node)
  end

  @impl LoadBalancer
  def remove_node(node, _state) do
    PeriodicPoll.remove_node(__MODULE__, node)
  end
end

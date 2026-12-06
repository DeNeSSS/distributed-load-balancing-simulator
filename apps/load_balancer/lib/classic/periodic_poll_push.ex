defmodule LoadBalancer.ClassicPeriodicPollPush do
  @moduledoc "Periodically refreshed metric-based routing without task stealing."

  use LoadBalancer

  alias LoadBalancer.Util
  alias LoadBalancer.PeriodicPoll

  @impl LoadBalancer
  def select_node([], _lb_state, _params), do: {node(), :no_state}

  def select_node(_nodes, _lb_state, %{state: state}) do
    route_by = Util.route_by()

    nodes =
      __MODULE__
      |> PeriodicPoll.get_nodes()
      |> Enum.filter(fn {_node, info} -> is_number(info) end)

    {selected_node, selected_info} =
      Enum.min_by(nodes, fn {_node, info} -> info end, fn -> {node(), nil} end)

    local_info = Util.local_node_info(route_by, state)

    if selected_node != node() and
         Util.route_to_node?(route_by, selected_info, local_info) do
      {selected_node, :no_state}
    else
      {node(), :no_state}
    end
  end

  @impl LoadBalancer
  def name(), do: "Classic periodic poll push, route by: #{Util.route_by()}"

  @impl LoadBalancer
  def init_state(_opts) do
    {:ok, _pid} =
      PeriodicPoll.start_link(name: __MODULE__, route_by: Util.route_by())

    :no_state
  end

  @impl LoadBalancer
  def add_node(node, _params, state) do
    PeriodicPoll.add_node(__MODULE__, node)
    state
  end

  @impl LoadBalancer
  def remove_node(node, state) do
    PeriodicPoll.remove_node(__MODULE__, node)
    state
  end
end

defmodule LoadBalancer.PeriodicPollPull do
  @moduledoc """
  This module implements a periodic poll pull strategy for load balancing.
  It allows for the distribution of requests to different nodes based on their current load and availability.
  """

  use LoadBalancer
  alias LoadBalancer.Util
  alias LoadBalancer.PeriodicPoll

  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(_nodes, lb_state, %{state: state}) do
    case Util.steal?(state) do
      false ->
        {node(), lb_state}

      true ->
        route_by = Util.route_by()
        local_value = Util.local_node_info(route_by, state)

        nodes =
          __MODULE__
          |> PeriodicPoll.get_nodes()
          |> Enum.filter(fn {_node, {value, queue_length}} ->
            is_number(value) and is_integer(queue_length) and
              Util.route_to_node?(route_by, local_value, value)
          end)
          |> Enum.map(fn {node, {value, queue_length}} -> {node, value, queue_length} end)

        PeriodicPoll.refresh(__MODULE__)
        {Util.get_nodes_to_steal(Util.steal_count(state) - 1, state, nodes), lb_state}
    end
  end

  @impl LoadBalancer
  def name() do
    "Periodic poll pull, route by: #{Util.route_by()}"
  end

  @impl LoadBalancer
  def init_state(_opts) do
    PeriodicPoll.start_link(
      name: __MODULE__,
      route_by: Util.route_by(),
      include_queue: true
    )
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

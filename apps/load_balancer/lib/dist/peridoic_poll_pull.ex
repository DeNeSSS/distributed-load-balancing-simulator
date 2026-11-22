defmodule LoadBalancer.PeriodicPollPull do
  @moduledoc """
  This module implements a periodic poll pull strategy for load balancing.
  It allows for the distribution of requests to different nodes based on their current load and availability.
  """

  use LoadBalancer
  use GenServer
  alias LoadBalancer.Util

  defstruct nodes: %{}

  @impl LoadBalancer
  def select_node(_nodes, state, _request) do
    case Util.steal?(state) do
      false ->
        {node(), :no_state}

      true ->
        {GenServer.call(__MODULE__, {:route, state}), :no_state}
    end
  end

  @impl LoadBalancer
  def name() do
    "Periodic poll pull, route by: #{Util.route_by()}"
  end

  @impl LoadBalancer
  def init_state(_params) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
    :no_external_state
  end

  @impl LoadBalancer
  def add_node(node, _params, _state) do
    GenServer.cast(__MODULE__, {:add_node, node})
  end

  @impl LoadBalancer
  def remove_node(node, _state) do
    GenServer.cast(__MODULE__, {:remove_node, node})
  end

  ### --------------------------
  ### GenServer callbacks
  ### --------------------------

  @impl GenServer
  @spec init(:ok) :: {:ok, %__MODULE__{nodes: %{}}}
  def init(:ok) do
    send(self(), :update_nodes_info)
    {:ok, %__MODULE__{}}
  end

  @impl GenServer
  def handle_call({:route, server_state}, _from, state) do
    count = Util.steal_count(server_state) - 1
    send(self(), :update_nodes_info)

    formatted_nodes =
      Enum.map(state.nodes, fn {node, {value, queue_length}} ->
        {node, value, queue_length}
      end)

    {:reply, Util.get_nodes_to_steal(count, server_state, formatted_nodes), state}
  end

  @impl GenServer
  def handle_cast({:add_node, node}, state) do
    new_nodes =
      Map.put(
        state.nodes,
        node,
        {Util.get_node_info(Util.route_by(), node), Util.get_node_info(:queue, node)}
      )

    {:noreply, %{state | nodes: new_nodes}}
  end

  def handle_cast({:remove_node, node}, state) do
    new_nodes = Map.delete(state.nodes, node)
    {:noreply, %{state | nodes: new_nodes}}
  end

  @impl GenServer
  def handle_info(:update_nodes_info, state) do
    route_by = Util.route_by()

    new_nodes =
      Enum.reduce(state.nodes, %{}, fn {node, _info}, acc ->
        Map.put(acc, node, {Util.get_node_info(route_by, node), Util.get_node_info(:queue, node)})
      end)

    Process.send_after(self(), :update_nodes_info, Util.update_interval())
    {:noreply, %{state | nodes: new_nodes}}
  end
end

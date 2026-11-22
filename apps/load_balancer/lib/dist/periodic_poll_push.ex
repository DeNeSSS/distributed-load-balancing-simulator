defmodule LoadBalancer.PeriodicPollPush do
  @moduledoc "Periodic poll push-based routing across available nodes."

  use LoadBalancer
  use GenServer
  alias LoadBalancer.Util

  defstruct nodes: %{}

  @type state :: %__MODULE__{
          nodes: %{optional(node()) => term()}
        }

  @doc "Selects all nodes for a key."
  @impl LoadBalancer
  def select_node(_nodes, state, _request) do
    node =
      case Util.route?(state) do
        false ->
          node()

        true ->
          GenServer.call(__MODULE__, :route)
      end

    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "Periodic poll push, route by: #{Util.route_by()}"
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
  def handle_call(:route, _from, state) do
    {node, _} = Enum.min_by(state.nodes, fn {_, info} -> info end)
    {:reply, node, state}
  end

  @impl GenServer
  def handle_cast({:add_node, node}, state) do
    new_nodes = Map.put(state.nodes, node, Util.get_node_info(Util.route_by(), node))
    {:noreply, %{state | nodes: new_nodes}}
  end

  def handle_cast({:remove_node, node}, state) do
    new_nodes = Map.delete(state.nodes, node)
    {:noreply, %{state | nodes: new_nodes}}
  end

  @impl GenServer
  def handle_info(:update_nodes_info, state) do
    new_nodes =
      Enum.reduce(
        state.nodes,
        %{},
        fn {node, _info}, acc ->
          Map.put(acc, node, Util.get_node_info(Util.route_by(), node))
        end
      )

    Process.send_after(self(), :update_nodes_info, Util.update_interval())
    {:noreply, %{state | nodes: new_nodes}}
  end
end

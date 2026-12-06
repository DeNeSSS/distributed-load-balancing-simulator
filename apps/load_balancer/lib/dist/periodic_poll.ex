defmodule LoadBalancer.PeriodicPoll do
  @moduledoc "Caches periodically refreshed node metrics for polling load balancers."

  use GenServer
  require Logger

  alias LoadBalancer.Util

  @node_update_timeout_ms 5_000

  defstruct nodes: %{},
            route_by: :queue,
            include_queue: false,
            is_updating: false,
            update_task: nil,
            refresh_requested: false

  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  def get_nodes(server), do: GenServer.call(server, :get_nodes)

  def add_node(server, node), do: GenServer.cast(server, {:add_node, node})

  def remove_node(server, node), do: GenServer.cast(server, {:remove_node, node})

  def refresh(server), do: GenServer.cast(server, :refresh)

  @impl GenServer
  def init(opts) do
    send(self(), :start_node_update)

    {:ok,
     %__MODULE__{
       route_by: Keyword.fetch!(opts, :route_by),
       include_queue: Keyword.get(opts, :include_queue, false)
     }}
  end

  @impl GenServer
  def handle_call(:get_nodes, _from, state), do: {:reply, state.nodes, state}

  @impl GenServer
  def handle_cast({:add_node, node}, state) do
    nodes = Map.put_new(state.nodes, node, empty_info(state.include_queue))
    state = %{state | nodes: nodes}
    {:noreply, request_refresh(state)}
  end

  def handle_cast({:remove_node, node}, state) do
    {:noreply, %{state | nodes: Map.delete(state.nodes, node)}}
  end

  def handle_cast(:refresh, state), do: {:noreply, request_refresh(state)}

  @impl GenServer
  def handle_info(:start_node_update, %{is_updating: false} = state) do
    parent = self()
    task_ref = make_ref()
    nodes_snapshot = Map.keys(state.nodes)
    route_by = state.route_by
    include_queue = state.include_queue

    {pid, monitor} =
      spawn_monitor(fn ->
        route_info = Map.new(Util.parallel_get_all_node_info(route_by, nodes_snapshot))

        queue_info =
          if include_queue do
            Map.new(Util.parallel_get_all_node_info(:queue, nodes_snapshot))
          else
            %{}
          end

        nodes =
          Map.new(nodes_snapshot, fn remote_node ->
            info = Map.get(route_info, remote_node, :infinity)

            info =
              if include_queue do
                {info, Map.get(queue_info, remote_node, :infinity)}
              else
                info
              end

            {remote_node, info}
          end)

        send(parent, {:node_update_complete, task_ref, nodes})
      end)

    timer = Process.send_after(self(), {:node_update_timeout, task_ref}, @node_update_timeout_ms)
    update_task = %{pid: pid, monitor: monitor, timer: timer, ref: task_ref}

    {:noreply, %{state | is_updating: true, update_task: update_task, refresh_requested: false}}
  end

  def handle_info(:start_node_update, state), do: {:noreply, state}

  def handle_info(
        {:node_update_complete, task_ref, nodes},
        %{update_task: %{ref: task_ref} = task} = state
      ) do
    Process.cancel_timer(task.timer)
    Process.demonitor(task.monitor, [:flush])

    updated_nodes =
      Map.new(state.nodes, fn {node, current_info} ->
        {node, Map.get(nodes, node, current_info)}
      end)

    next_refresh(state.refresh_requested)

    {:noreply,
     %{
       state
       | nodes: updated_nodes,
         is_updating: false,
         update_task: nil,
         refresh_requested: false
     }}
  end

  def handle_info({:node_update_complete, _task_ref, _nodes}, state), do: {:noreply, state}

  def handle_info(
        {:node_update_timeout, task_ref},
        %{update_task: %{ref: task_ref, pid: pid, monitor: monitor, timer: timer}} = state
      ) do
    Process.exit(pid, :kill)
    Process.demonitor(monitor, [:flush])
    Process.cancel_timer(timer)
    Logger.warning("Periodic load balancer node update timed out")
    send(self(), :start_node_update)

    {:noreply, %{state | is_updating: false, update_task: nil, refresh_requested: false}}
  end

  def handle_info({:node_update_timeout, _task_ref}, state), do: {:noreply, state}

  def handle_info(
        {:DOWN, monitor, :process, _pid, reason},
        %{update_task: %{monitor: monitor, timer: timer}} = state
      ) do
    Process.cancel_timer(timer)
    Logger.warning("Periodic load balancer node update failed: #{inspect(reason)}")
    next_refresh(false)

    {:noreply, %{state | is_updating: false, update_task: nil, refresh_requested: false}}
  end

  defp request_refresh(%{is_updating: true} = state),
    do: %{state | refresh_requested: true}

  defp request_refresh(state) do
    send(self(), :start_node_update)
    state
  end

  defp next_refresh(true), do: send(self(), :start_node_update)

  defp next_refresh(false),
    do: Process.send_after(self(), :start_node_update, Util.update_interval())

  defp empty_info(true), do: {:infinity, :infinity}
  defp empty_info(false), do: :infinity
end

defmodule ServerNode.GenServer do
  @moduledoc """
  OTP server for task dispatch in a distributed node cluster.

  `ServerNode` owns the dispatch configuration while `ServerNode.Cluster`
  maintains connections to peer nodes. Tasks implement `ServerNode.Task` and
  are selected through the configured `ServerNode.LoadBalancer` module.
  """

  use GenServer

  alias ServerNode.{Cluster, LoadBalancer}

  @type task :: module()
  @type options :: keyword()

###-------------------------------------------
### Gen_server callbacks
###-------------------------------------------

  @impl true
  @spec init(keyword()) ::
          {:error, {:invalid_load_balancer, atom()} | {:invalid_task, atom()}}
          | {:ok, %{load_balancer: atom(), task: atom()}}
  def init(options) do
    task = Keyword.get(options, :task, ServerNode.Task.Echo)
    load_balancer = Keyword.get(options, :load_balancer, LoadBalancer.ConsistentHash)
    lb_state = Keyword.get(options, :lb_state, %{})

    with :ok <- validate_task(task),
         :ok <- validate_load_balancer(load_balancer) do
      {:ok, %{task: task, load_balancer: load_balancer, lb_state: lb_state}}
    end
  end

  @impl true
  def handle_call({:submit, payload, options}, _from, state) do
    with task = Keyword.get(options, :task, state.task),
         :ok <- validate_task(task),
         {:ok, target} <- target_node(options, state.load_balancer, state.lb_state),
         {:ok, result} <- execute(target, task, payload) do
      {:reply, {:ok, result}, state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end
  def handle_call(:get_load_balancer, _from, state), do:
    {:reply, state.load_balancer, state}

###-------------------------------------------
### priv functions
###-------------------------------------------

  defp target_node(options, load_balancer, lb_state) do
    case Keyword.get(options, :node) do
      target when is_atom(target) and not is_nil(target) ->
        {:ok, target}

      _ ->
        nodes = [node() | Cluster.peers()]

        case load_balancer.select_node(nodes, lb_state) do
          {target, _next_lb_state} when is_atom(target) -> {:ok, target}
          target when is_atom(target) -> {:ok, target}
          selection -> {:error, {:invalid_target_node, selection}}
        end
    end
  end

  defp execute(target, task, payload) when target == node(), do: {:ok, task.execute(payload)}

  defp execute(target, task, payload) do
    case :rpc.call(target, task, :execute, [payload]) do
      {:badrpc, reason} -> {:error, {:remote_call_failed, reason}}
      result -> {:ok, result}
    end
  end

  defp validate_task(task) do
    if Code.ensure_loaded?(task) and function_exported?(task, :execute, 1),
      do: :ok,
      else: {:error, {:invalid_task, task}}
  end

  defp validate_load_balancer(load_balancer) do
    if Code.ensure_loaded?(load_balancer) and function_exported?(load_balancer, :select_node, 2),
      do: :ok,
      else: {:error, {:invalid_load_balancer, load_balancer}}
  end
end

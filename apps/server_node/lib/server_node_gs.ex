defmodule ServerNode.GenServer do
  @moduledoc """
  OTP server for task dispatch in a distributed node cluster.

  `ServerNode` owns the dispatch configuration while `ServerNode.Cluster`
  maintains connections to peer nodes. Tasks implement `ServerNode.Task` and
  are selected through the configured `ServerNode.LoadBalancer` module.
  """

  use GenServer

  alias ServerNode.{Cluster, LoadBalancer}

  @type state :: %{
          task: ServerNode.task(),
          load_balancer: module(),
          load_balancer_state: ServerNode.load_balancer_state(),
          received_request: [term()],
          load_balancer_mode: :classic | :distributed
        }

  ### -------------------------------------------
  ### GenServer callbacks
  ### -------------------------------------------

  @doc """
  Initializes the GenServer state with the configured task and load balancer modules.
  """
  @impl true
  @spec init(opts) :: result
        when opts: ServerNode.options(),
             result:
               {:ok, state()}
               | {:stop, {:invalid_load_balancer, term()} | {:invalid_task, term()}}
  def init(opts) do
    task = Keyword.get(opts, :task, ServerNode.Task.Echo)
    load_balancer = Keyword.get(opts, :load_balancer, LoadBalancer.ConsistentHash)
    lb_state = Keyword.get(opts, :load_balancer_state, %{})

    with :ok <- validate_task(task),
         :ok <- validate_load_balancer(load_balancer) do
      {:ok, %{task: task, load_balancer: load_balancer, lb_state: lb_state, received_request: [], load_balancer_mode: :distributed}}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @doc """
  Handles synchronous calls for retrieving the load balancer or health-check pings.
  """
  @impl true
  @spec handle_call(request, from, current_state) :: result
        when request:
               :get_load_balancer
               | :ping
               | {:set_load_balancer, module(), ServerNode.load_balancer_state()},
             from: GenServer.from(),
             current_state: state(),
             result: {:reply, String.t() | :pong | :ok | {:error, reason :: term()}, state()}
  def handle_call(:ping, _from, state) do
    {:reply, :pong, state}
  end

  def handle_call(:get_load_balancer, _from, state) do
    {:reply, state.load_balancer.name(), state}
  end

  def handle_call({:set_load_balancer, load_balancer, load_balancer_state}, _from, state) do
    with :ok <- validate_load_balancer(load_balancer) do
      new_state = %{state | load_balancer: load_balancer, lb_state: load_balancer_state}
      {:reply, :ok, new_state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:get_task, _from, state) do
    {:reply, state.task.name(), state}
  end

  def handle_call({:set_task, task}, _from, state) do
    with :ok <- validate_task(task) do
      new_state = %{state | task: task}
      {:reply, :ok, new_state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:set_to_loadbalancer_mode, mode}, _from, state) do
    {:reply, :ok, Map.put(state, :load_balancer_mode, mode)}
  end

  @doc """
  Handles asynchronous task submissions, executing them locally or forwarding them to a peer node.
  """
  @impl true
  @spec handle_cast(request, current_state) :: result
        when request: {:submit, payload :: term(), from :: pid(), submit_opts :: map()},
             current_state: state(),
             result: {:noreply, state()}
  def handle_cast({:submit, payload, from, submit_opts}, state) do
    IO.puts("Task: #{inspect(payload)}")
    task = Map.get(submit_opts, :task, state.task)

    case target_node(submit_opts, state.load_balancer, state.lb_state, state.load_balancer_mode) do
      {:ok, target, next_lb_state} ->
        if target == node() do
          execute_task(target, task, from, payload)
        else
          pass_on_task(target, task, from, payload)
        end

        {:noreply, %{state | lb_state: next_lb_state, received_request: [payload | state.received_request]}}

      {:error, _reason} ->
        {:noreply, state}
    end
  end

  ### -------------------------------------------
  ### Private functions
  ### -------------------------------------------

  @doc false
  @spec target_node(submit_opts, load_balancer, lb_state, load_balancer_mode) :: result
        when submit_opts: map(),
             load_balancer: module(),
             lb_state: term(),
             load_balancer_mode: :classic | :distributed,
             result: {:ok, node(), term()} | {:error, {:invalid_target_node, term()}}
  defp target_node(submit_opts, load_balancer, lb_state, load_balancer_mode) do
    case Map.get(submit_opts, :node) do
      target when is_atom(target) and not is_nil(target) ->
        {:ok, target, lb_state}

      nil ->
        nodes =
          if load_balancer_mode == :distributed do
            [node() | Cluster.peers()]
          else
            Cluster.peers()
          end

        case load_balancer.select_node(nodes, lb_state) do
          {target, next_lb_state} when is_atom(target) ->
            {:ok, target, next_lb_state}

          selection ->
            {:error, {:invalid_target_node, selection}}
        end
    end
  end

  @doc false
  @spec execute_task(target, task_mod, from, payload) :: result
        when target: node(),
             task_mod: ServerNode.task(),
             from: pid(),
             payload: term(),
             result: {:ok, pid()}
  defp execute_task(target, task_mod, from, payload) when target == node() do
    Task.start(fn ->
      result = task_mod.execute(payload)
      GenServer.cast(from, {:task_result, result})
    end)
  end

  @doc false
  @spec pass_on_task(target, task_mod, from, payload) :: result
        when target: node(),
             task_mod: ServerNode.task(),
             from: pid(),
             payload: term(),
             result: :ok
  defp pass_on_task(target, task_mod, from, payload) do
    ServerNode.remote_submit(payload, target, %{task: task_mod, from: from})
  end

  @doc false
  @spec validate_task(task_mod) :: result
        when task_mod: term(),
             result: :ok | {:error, {:invalid_task, term()}}
  defp validate_task(task_mod) do
    if is_atom(task_mod) and Code.ensure_loaded?(task_mod) and
         function_exported?(task_mod, :execute, 1) do
      :ok
    else
      {:error, {:invalid_task, task_mod}}
    end
  end

  @doc false
  @spec validate_load_balancer(load_balancer) :: result
        when load_balancer: term(),
             result: :ok | {:error, {:invalid_load_balancer, term()}}
  defp validate_load_balancer(load_balancer) do
    if is_atom(load_balancer) and Code.ensure_loaded?(load_balancer) and
         function_exported?(load_balancer, :select_node, 2) do
      :ok
    else
      {:error, {:invalid_load_balancer, load_balancer}}
    end
  end
end

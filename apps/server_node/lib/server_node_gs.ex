defmodule ServerNode.GenServer do
  @moduledoc """
  OTP server for task dispatch in a distributed node cluster.

  `ServerNode` owns the dispatch configuration while `ServerNode.Cluster`
  maintains connections to peer nodes. Tasks implement `ServerNode.Task` and
  are selected through the configured `ServerNode.LoadBalancer` module.
  """

  use GenServer
  require Logger

  alias ServerNode.{Cluster, LoadBalancer}

  @type state :: %{
          request_queue: [ServerNode.request()],
          current_load: non_neg_integer(),
          load_balancer_state: ServerNode.load_balancer_state(),
          server_spec: server_spec(),
          statistics_data: statistics_data()
        }

  @type server_spec :: %{
          task: ServerNode.task(),
          load_balancer: module(),
          load_balancer_mode: :classic | :distributed,
          max_load: non_neg_integer()
        }

  @type statistics_data :: %{
          received_requests: [{DateTime.t(), term(), term()}],
          executed_requests: [{DateTime.t(), DateTime.t(), term(), term()}],
          passed_requests: [{DateTime.t(), term(), term()}],
          work_log: [
            {action :: :received | :executed | :passed | :finished, DateTime.t(), term(),
             non_neg_integer()}
          ]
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
      {:ok,
       %{
         request_queue: [],
         load_balancer_state: lb_state,
         current_load: 0,
         server_spec: %{
           task: task,
           load_balancer: load_balancer,
           load_balancer_mode: :distributed,
           max_load: Keyword.get(opts, :max_load, 1)
         },
         statistics_data: %{
           received_requests: [],
           executed_requests: [],
           passed_requests: [],
           work_log: []
         }
       }}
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
               | :get_server_spec
               | :get_statistics_data
               | :ping
               | {:set_load_balancer, module(), ServerNode.load_balancer_state()},
             from: GenServer.from(),
             current_state: state(),
             result:
               {:reply,
                String.t()
                | :pong
                | :ok
                | server_spec()
                | statistics_data()
                | {:error, reason :: term()}, state()}
  def handle_call(:ping, _from, state) do
    {:reply, :pong, state}
  end

  def handle_call(:get_load_balancer, _from, state) do
    {:reply, state.server_spec.load_balancer.name(), state}
  end

  def handle_call(:get_server_spec, _from, state) do
    {:reply, state.server_spec, state}
  end

  def handle_call(:get_statistics_data, _from, state) do
    {:reply, state.statistics_data, state}
  end

  def handle_call({:set_load_balancer, load_balancer, load_balancer_state}, _from, state) do
    with :ok <- validate_load_balancer(load_balancer) do
      server_spec = %{
        state.server_spec
        | load_balancer: load_balancer,
          load_balancer_state: load_balancer_state
      }

      new_state = %{state | server_spec: server_spec}
      {:reply, :ok, new_state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:get_task, _from, state) do
    {:reply, state.server_spec.task.name(), state}
  end

  def handle_call({:set_task, task}, _from, state) do
    with :ok <- validate_task(task) do
      new_state = %{state | server_spec: %{state.server_spec | task: task}}
      {:reply, :ok, new_state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:set_to_loadbalancer_mode, mode}, _from, state) do
    {:reply, :ok, %{state | server_spec: %{state.server_spec | load_balancer_mode: mode}}}
  end

  def handle_call(:get_server_state, _from, state) do
    {:reply, Map.drop(state, [:server_spec, :load_balancer_state]), state}
  end

  def handle_call(request, _from, state) do
    Logger.warning("Unhandled call request: #{inspect(request)}")
    {:reply, {:error, :unhandled_request}, state}
  end

  @doc """
  Handles asynchronous task submissions, executing them locally or forwarding them to a peer node.
  """
  @impl true
  @spec handle_cast(request, current_state) :: result
        when request:
               {:submit, request_id :: term(), payload :: term(), from :: pid(), options :: map()}
               | {:task_finished, request_id :: term(), start_t :: term(), end_t :: term(),
                  payload :: term()},
             current_state: state(),
             result: {:noreply, state()}
  def handle_cast({:submit, request_id, payload, from, options}, state) do
    handle_submit({request_id, payload, from, options}, state)
  end

  def handle_cast({:task_finished, request_id, start_t, end_t, payload}, state) do
    handle_task_finished(request_id, start_t, end_t, payload, state)
  end

  def handle_cast({:connect, peer}, state) do
    load_balancer_state = state.server_spec.load_balancer.add_node(peer, state.server_spec, state.load_balancer_state)
    {:noreply, %{state | load_balancer_state: load_balancer_state}}
  end

  def handle_cast(request, state) do
    Logger.warning("Unhandled cast request: #{inspect(request)}")
    {:noreply, state}
  end

  ### -------------------------------------------
  ### Private functions
  ### -------------------------------------------

  @doc false
  @spec handle_submit(request, state) :: result
        when request: {request_id :: term(), payload :: term(), from :: pid(), options :: map()},
             state: state(),
             result: {:noreply, state()}
  defp handle_submit({request_id, payload, from, _options}, state) when state.current_load < state.server_spec.max_load do
    start_t = DateTime.utc_now()
    request = %{id: request_id, payload: payload}
    log(request_id, "request received")

    next_state = route_and_execute(state, from, request)

    statistics_data = %{
      next_state.statistics_data
      | received_requests: [
          {start_t, request_id, payload} | next_state.statistics_data.received_requests
        ],
        work_log: [
          {:received, start_t, request_id, next_state.current_load}
          | next_state.statistics_data.work_log
        ]
    }
    IO.puts("Current load: #{next_state.current_load} Queue length: #{length(next_state.request_queue)}")
    {:noreply, %{next_state | statistics_data: statistics_data}}
  end

  defp handle_submit({request_id, payload, from, _options}, state) do
    log(request_id, "request queued")
    new_state = %{
      state
      | request_queue: [{request_id, payload, from} | state.request_queue]
    }
    IO.puts("Current load: #{new_state.current_load} Queue length: #{length(new_state.request_queue)}")
    {:noreply, new_state}
  end

  @doc false
  @spec handle_task_finished(request_id, start_t, end_t, payload, state) :: result
        when request_id: term(),
             start_t: DateTime.t(),
             end_t: DateTime.t(),
             payload: term(),
             state: state(),
             result: {:noreply, state()}
  defp handle_task_finished(request_id, start_t, end_t, payload, state) do
    statistics_data = %{
      state.statistics_data
      | executed_requests: [
          {start_t, end_t, request_id, payload} | state.statistics_data.executed_requests
        ],
        work_log: [
          {:finished, end_t, request_id, max(state.current_load - 1, 0)}
          | state.statistics_data.work_log
        ]
    }
    log(request_id, "request finished")

    new_state = start_queued_requests(%{state | current_load: max(state.current_load - 1, 0), statistics_data: statistics_data})

    {:noreply, new_state}
  end

  @doc false
  @spec start_queued_requests(state) :: state
        when state: state()
  defp start_queued_requests(state) when state.current_load < state.server_spec.max_load and state.request_queue != [] do
    {request_id, payload, from} = List.last!(state.request_queue)
    log(request_id, "request dequeued")
    new_state = route_and_execute(state, from, %{id: request_id, payload: payload})
    start_queued_requests(%{new_state | request_queue: List.delete(state.request_queue, {request_id, payload, from})})
  end

  defp start_queued_requests(state) do
    state
  end

  defp route_and_execute(state, from, request) do
    {target, next_lb_state} =
      calculate_target(
        state,
        state.server_spec.load_balancer,
        state.load_balancer_state,
        state.server_spec.load_balancer_mode,
        request
      )

    new_state = execute_or_pass_task(target, state, from, request)
    %{new_state | load_balancer_state: next_lb_state}
  end

  @doc false
  @spec calculate_target(state, load_balancer, lb_state, load_balancer_mode, request) :: result
        when state: state(),
             load_balancer: module(),
             lb_state: term(),
             load_balancer_mode: :classic | :distributed,
             request: %{id: term(), payload: term()},
             result: {node(), term()}
  defp calculate_target(state, load_balancer, lb_state, load_balancer_mode, request) do
    nodes =
      if load_balancer_mode == :distributed do
        [node() | Cluster.peers()]
      else
        Cluster.peers()
      end
    normalize_target(load_balancer.select_node(nodes, lb_state, Map.merge(state, request)), lb_state)
  end

  defp normalize_target({target, next_lb_state}, _lb_state) when is_atom(target),
    do: {target, next_lb_state}

  defp normalize_target(target, lb_state) when is_atom(target), do: {target, lb_state}

  @spec execute_or_pass_task(target, state, from, payload) :: result
        when target: node(),
             state: state(),
             from: pid(),
             payload: term(),
             result: state()
  defp execute_or_pass_task(target, state, from, %{id: request_id, payload: payload})
       when state.current_load < state.server_spec.max_load and target == node() do
    start_t = DateTime.utc_now()

    Task.start(fn ->
      log(request_id, "request execution started")
      result = state.server_spec.task.execute(payload)
      GenServer.cast(from, {:task_result, request_id, result})
      GenServer.cast(ServerNode, {:task_finished, request_id, start_t, DateTime.utc_now(), payload})
    end)

    %{
      state
      | current_load: state.current_load + 1,
        statistics_data: %{
          state.statistics_data
          | work_log: [
              {:executed, start_t, request_id, state.current_load + 1}
              | state.statistics_data.work_log
            ]
        }
    }
  end

  defp execute_or_pass_task(target, state, from, %{id: request_id, payload: payload})
       when target == node() and state.current_load == state.server_spec.max_load do
    log(request_id, "request queued due to max load reached")
    %{
      state
      | request_queue: [{request_id, payload, from} | state.request_queue]
    }
  end

  defp execute_or_pass_task(target, state, from, %{id: request_id, payload: payload}) do
    passed_t = DateTime.utc_now()
    log(request_id, "request passed to #{inspect(target)} form #{inspect(node())}")

    ServerNode.remote_submit(payload, target, %{
      id: request_id,
      task: state.server_spec.task,
      from: from
    })

    %{
      state
      | current_load: state.current_load + 1,
        statistics_data: %{
          state.statistics_data
          | passed_requests: [{passed_t, request_id, payload} | state.statistics_data.passed_requests],
            work_log: [
              {:passed, passed_t, request_id, state.current_load + 1}
              | state.statistics_data.work_log
            ]
        }
    }
  end

  defp log(request_id, message) do
    Logger.info("[request_id=#{inspect(request_id)}] [message=\"#{message}\"]")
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
         function_exported?(load_balancer, :select_node, 3) do
      :ok
    else
      {:error, {:invalid_load_balancer, load_balancer}}
    end
  end
end

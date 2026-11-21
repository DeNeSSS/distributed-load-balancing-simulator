defmodule ServerNode.GenServer do
  @moduledoc """
  OTP server for task dispatch in a distributed node cluster.

  `ServerNode` owns the dispatch configuration while `ServerNode.Cluster`
  maintains connections to peer nodes. Tasks implement `ServerNode.Task` and
  are selected through the configured `ServerNode.LoadBalancer` module.
  """

  use GenServer
  require Logger

  @type state :: %{
          request_queue: [ServerNode.request()],
          current_load: non_neg_integer(),
          load_balancer_state: ServerNode.load_balancer_state(),
          server_spec: server_spec(),
          statistics_data: statistics_data()
        }

  @last_x_response_count 500

  @type server_spec :: %{
          task: ServerNode.task(),
          load_balancer: module(),
          load_balancer_mode: :classic | :distributed,
          max_load: non_neg_integer()
        }

  @type statistics_data :: %{
          received_requests: [{DateTime.t(), ServerNode.request()}],
          executed_requests: [{DateTime.t(), DateTime.t(), ServerNode.request()}],
          passed_requests: [{DateTime.t(), ServerNode.request()}],
          avg_response_time: float(),
          last_x_response_time: float(),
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
        when opts: ServerNode.start_options(),
             result:
               {:ok, state()}
               | {:stop, {:invalid_load_balancer, term()} | {:invalid_task, term()}}
  def init(opts) do
    task = Keyword.get(opts, :task, ServerNode.Task.Echo)
    load_balancer = Keyword.get(opts, :load_balancer, LoadBalancer.RoundRobin)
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
           avg_response_time: 0.0,
           last_x_response_time: 0.0,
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

  def handle_call({:set_mode, mode}, _from, state) do
    {:reply, :ok, %{state | server_spec: %{state.server_spec | load_balancer_mode: mode}}}
  end

  def handle_call(:get_server_state, _from, state) do
    {:reply, Map.drop(state, [:server_spec, :load_balancer_state]), state}
  end

  def handle_call({:steal_task}, _from, state) do
    case List.pop_at(state.request_queue, -1) do
      nil ->
        {:reply, {:error, :no_tasks_to_steal}, state}

      {stolen_task, remaining_queue} ->
        new_state = %{state | request_queue: remaining_queue}
        {:reply, {:ok, stolen_task}, new_state}
    end
  end

  def handle_call(request, _from, state) do
    Logger.warning("Unexpected call message: #{inspect(request)}")
    {:reply, {:error, :unhandled_request}, state}
  end

  @doc """
  Handles asynchronous task submissions, executing them locally or forwarding them to a peer node.
  """
  @impl true
  @spec handle_cast(request, current_state) :: result
        when request:
               {:submit, ServerNode.request()}
               | {:task_finished, request_id :: term(), start_t :: term(), end_t :: term(),
                  ServerNode.request()},
             current_state: state(),
             result: {:noreply, state()}
  def handle_cast({:submit, request}, state) do
    handle_submit(request, state)
  end

  def handle_cast({:task_finished, request_id, start_t, end_t, request}, state) do
    handle_task_finished(request_id, start_t, end_t, request, state)
  end

  def handle_cast({:connect, peer}, state) do
    load_balancer_state =
      state.server_spec.load_balancer.add_node(peer, state.server_spec, state.load_balancer_state)

    {:noreply, %{state | load_balancer_state: load_balancer_state}}
  end

  def handle_cast(request, state) do
    Logger.warning("Unexpected cast message: #{inspect(request)}")
    {:noreply, state}
  end

  @impl true
  def handle_info(message, state) do
    Logger.warning("Unexpected info message: #{inspect(message)}")
    {:noreply, state}
  end

  @impl true
  def terminate(reason, state) do
    ServerNode.Measurement.write(__MODULE__, reason, state)
    :ok
  end

  ### -------------------------------------------
  ### Private functions
  ### -------------------------------------------

  @doc false
  @spec handle_submit(request, state) :: result
        when request: ServerNode.request(),
             state: state(),
             result: {:noreply, state()}
  defp handle_submit(%{id: request_id} = request, state)
       when state.current_load < state.server_spec.max_load do
    start_t = DateTime.utc_now()
    log(request_id, "received")

    received_request =
      add_history(request, %{
        event: :received,
        node: node(),
        timestamp: start_t,
        current_load: state.current_load
      })

    next_state = route_and_execute(state, received_request)

    statistics_data = %{
      next_state.statistics_data
      | received_requests: [
          {start_t, received_request} | next_state.statistics_data.received_requests
        ],
        work_log: [
          {:received, start_t, request_id, next_state.current_load}
          | next_state.statistics_data.work_log
        ]
    }

    {:noreply, %{next_state | statistics_data: statistics_data}}
  end

  defp handle_submit(%{id: request_id} = request, state) do
    log(request_id, "queued")

    queued_request =
      add_history(request, %{
        event: :queued,
        node: node(),
        timestamp: DateTime.utc_now(),
        queue_length: length(state.request_queue) + 1
      })

    new_state = %{
      state
      | request_queue: [queued_request | state.request_queue]
    }

    {:noreply, new_state}
  end

  @doc false
  @spec handle_task_finished(request_id, start_t, end_t, request, state) :: result
        when request_id: term(),
             start_t: DateTime.t(),
             end_t: DateTime.t(),
             request: ServerNode.request(),
             state: state(),
             result: {:noreply, state()}
  defp handle_task_finished(request_id, start_t, end_t, request, state) do
    response_time = response_time(request, end_t)
    all_response_times = [response_time | response_times(state.statistics_data)]

    statistics_data = %{
      state.statistics_data
      | executed_requests: [
          {start_t, end_t, request} | state.statistics_data.executed_requests
        ],
        avg_response_time: calculate_average_response_time(all_response_times),
        last_x_response_time:
          calculate_average_response_time(Enum.take(all_response_times, @last_x_response_count)),
        work_log: [
          {:finished, end_t, request_id, max(state.current_load - 1, 0)}
          | state.statistics_data.work_log
        ]
    }

    log(request_id, "finished")

    new_state =
      start_queued_requests(%{
        state
        | current_load: max(state.current_load - 1, 0),
          statistics_data: statistics_data
      })

    {:noreply, new_state}
  end

  @doc false
  @spec start_queued_requests(state) :: state
        when state: state()
  defp start_queued_requests(state)
       when state.current_load < state.server_spec.max_load and state.request_queue != [] do
    request = List.last!(state.request_queue)
    request_id = request.id
    log(request_id, "dequeued")

    dequeued_request =
      add_history(request, %{
        event: :dequeued,
        node: node(),
        timestamp: DateTime.utc_now(),
        queue_length: length(state.request_queue) - 1
      })

    received_request =
      add_history(dequeued_request, %{
        event: :received,
        node: node(),
        timestamp: DateTime.utc_now(),
        current_load: state.current_load
      })

    new_state = route_and_execute(state, received_request)
    start_queued_requests(%{new_state | request_queue: List.delete(state.request_queue, request)})
  end

  defp start_queued_requests(state) do
    state
  end

  @spec route_and_execute(state, request) :: state
        when state: state(),
             request: ServerNode.request()
  defp route_and_execute(state, request) do
    load_balancer = state.server_spec.load_balancer

    server_args = Map.merge(state, request)

    {new_state, next_lb_state} =
      case load_balancer.select_node(ServerNode.peers(), state.load_balancer_state, server_args) do
        {target, new_lb_state} when is_atom(target) ->
          {execute_or_pass_task(target, state, request), new_lb_state}
        {steal_targets, new_lb_state} ->
          temp_state = execute_or_pass_task(node(), state, request)
          {steal_and_execute(temp_state, request, steal_targets), new_lb_state}
      end
    %{new_state | load_balancer_state: next_lb_state}
  end

  defp steal_and_execute(state, request, steal_targets) do
    Enum.reduce(steal_targets, state,
      fn target, temp_state ->
        case ServerNode.steal_task(target) do
          {:ok, stolen_request} ->
            log(request.id, "stolen from #{inspect(format_node_name(target))}")
            execute_or_pass_task(node(), temp_state, stolen_request)
          {:error, :no_tasks_to_steal} ->
            log(request.id, "no tasks to steal from #{inspect(format_node_name(target))}")
            temp_state
        end
      end
    )
  end

  @spec execute_or_pass_task(target, state, request) :: result
        when target: node(),
             state: state(),
             request: ServerNode.request(),
             result: state()
  defp execute_or_pass_task(
         target,
         state,
         %{id: request_id, payload: payload, metadata: %{from: from}} = request
       )
       when state.current_load < state.server_spec.max_load and target == node() do
    start_t = DateTime.utc_now()

    executing_request =
      add_history(request, %{
        event: :executing,
        node: node(),
        timestamp: start_t,
        current_load: state.current_load + 1
      })

    Task.start(fn ->
      log(request_id, "execution started")
      result = state.server_spec.task.execute(payload)
      end_t = DateTime.utc_now()

      finished_request =
        add_history(executing_request, %{
          event: :finished,
          node: node(),
          timestamp: end_t
        })

      GenServer.cast(from, {:task_result, finished_request, result})
      GenServer.cast(ServerNode, {:task_finished, request_id, start_t, end_t, finished_request})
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

  defp execute_or_pass_task(target, state, %{id: request_id, payload: payload, metadata: metadata}) do
    passed_t = DateTime.utc_now()

    forwarded_request =
      add_history(
        %{id: request_id, payload: payload, metadata: metadata},
        %{
          event: :delegated,
          node: node(),
          target: target,
          timestamp: passed_t
        }
      )

    forwarded_metadata =
      forwarded_request.metadata
      |> Map.put(:task, state.server_spec.task)
      |> Map.update(:hop_count, 1, &(&1 + 1))
      |> Map.put(:node, target)

    log(
      request_id,
      "passed to #{inspect(format_node_name(target))} form #{inspect(format_node_name(node()))}"
    )

    ServerNode.submit(
      request_id,
      payload,
      forwarded_metadata
    )

    %{
      state
      | statistics_data: %{
          state.statistics_data
          | passed_requests: [
              {passed_t, %{id: request_id, payload: payload, metadata: forwarded_metadata}}
              | state.statistics_data.passed_requests
            ],
            work_log: [
              {:passed, passed_t, request_id, state.current_load} | state.statistics_data.work_log
            ]
        }
    }
  end

  defp log(request_id, message) do
    Logger.info("[request_id=#{inspect(request_id)}] [message=\"#{message}\"]")
  end

  defp response_times(statistics_data) do
    Enum.map(statistics_data.executed_requests, fn {_start_t, previous_end_t, previous_request} ->
      response_time(previous_request, previous_end_t)
    end)
  end

  defp response_time(%{metadata: %{history: history}}, end_t) do
    case Enum.find(history, fn %{event: event} -> event == :received end) do
      %{timestamp: received_t} -> DateTime.diff(end_t, received_t, :microsecond) / 1_000
      nil -> 0.0
    end
  end

  defp calculate_average_response_time([]), do: 0.0

  defp calculate_average_response_time(response_times) do
    Enum.sum(response_times) / length(response_times)
  end

  defp add_history(%{metadata: metadata} = request, entry) do
    history = Map.get(metadata, :history, [])
    %{request | metadata: Map.put(metadata, :history, history ++ [entry])}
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

  defp format_node_name(node) when is_atom(node) do
    node
    |> Atom.to_string()
    |> String.split("@")
    |> List.first()
  end
end

defmodule ServerNode.GenServer do
  @moduledoc """
  OTP server for task dispatch in a distributed node cluster.

  `ServerNode` owns the dispatch configuration while `ServerNode.Cluster`
  maintains connections to peer nodes. Tasks implement `Request.Task` and
  are selected through the configured `ServerNode.LoadBalancer` module.
  """

  use GenServer
  require Logger

  @last_x_response_count 5

  @type state :: %{
          request_queue: [ServerNode.request()],
          current_load: non_neg_integer(),
          load_balancer_state: ServerNode.load_balancer_state(),
          routing_queue: :queue.queue(ServerNode.request()),
          active_route: %{ref: reference(), task: Task.t(), request: ServerNode.request()} | nil,
          dequeue_scheduled: boolean(),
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
          avg_response_time: float(),
          last_x_response_time: float(),
          response_time_count: non_neg_integer(),
          recent_response_times: [float()],
          work_log: [
            {
              action ::
                :received
                | :executed
                | :passed
                | :finished
                | :queued
                | :dequeued
                | :stolen_from
                | :stolen,
              DateTime.t(),
              term(),
              non_neg_integer()
            }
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
    task = Keyword.get(opts, :task, Request.Task.Timer)
    load_balancer = Keyword.get(opts, :load_balancer, LoadBalancer.RoundRobin)

    with :ok <- validate_task(task),
         :ok <- validate_load_balancer(load_balancer) do
      lb_state =
        Keyword.get_lazy(opts, :load_balancer_state, fn -> load_balancer.init_state(opts) end)

      {:ok,
       %{
         request_queue: [],
         load_balancer_state: lb_state,
         routing_queue: :queue.new(),
         active_route: nil,
         dequeue_scheduled: false,
         current_load: 0,
         server_spec: %{
           task: task,
           load_balancer: load_balancer,
           load_balancer_mode: :distributed,
           max_load: Keyword.get(opts, :max_load, 1)
         },
         statistics_data: %{
           avg_response_time: 0.0,
           last_x_response_time: 0.0,
           response_time_count: 0,
           recent_response_times: [],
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
    case validate_load_balancer(load_balancer) do
      :ok ->
        server_spec = %{
          state.server_spec
          | load_balancer: load_balancer,
            load_balancer_state: load_balancer_state
        }

        new_state = %{state | server_spec: server_spec}
        {:reply, :ok, new_state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:get_task, _from, state) do
    {:reply, state.server_spec.task.name(), state}
  end

  def handle_call({:set_task, task}, _from, state) do
    case validate_task(task) do
      :ok ->
        new_state = %{state | server_spec: %{state.server_spec | task: task}}
        {:reply, :ok, new_state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:set_mode, mode}, _from, state) do
    {:reply, :ok, %{state | server_spec: %{state.server_spec | load_balancer_mode: mode}}}
  end

  def handle_call(:get_server_state, _from, state) do
    {:reply,
     Map.drop(state, [
       :server_spec,
       :load_balancer_state,
       :routing_queue,
       :active_route,
       :dequeue_scheduled
     ]), state}
  end

  def handle_call({:steal_task}, _from, state) do
    case List.pop_at(state.request_queue, -1) do
      {nil, _} ->
        {:reply, {:error, :no_tasks_to_steal}, state}

      {stolen_task, remaining_queue} ->
        new_state = %{
          state
          | request_queue: remaining_queue,
            statistics_data: %{
              state.statistics_data
              | work_log: [
                  {:stolen_from, DateTime.utc_now(), stolen_task.id, state.current_load}
                  | state.statistics_data.work_log
                ]
            }
        }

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
                  ServerNode.request()}
               | {:connect, node(), server_spec()},
             current_state: state(),
             result: {:noreply, state()}
  def handle_cast({:submit, request}, state) do
    handle_submit(request, state)
  end

  def handle_cast({:task_finished, request_id, start_t, end_t, request}, state) do
    handle_task_finished(request_id, start_t, end_t, request, state)
  end

  def handle_cast({:connect, peer, peer_server_spec}, state) do
    load_balancer_state =
      state.server_spec.load_balancer.add_node(
        peer,
        peer_server_spec,
        state.load_balancer_state
      )

    {:noreply, %{state | load_balancer_state: load_balancer_state}}
  end

  def handle_cast(request, state) do
    Logger.warning("Unexpected cast message: #{inspect(request)}")
    {:noreply, state}
  end

  @impl true
  def handle_info(
        {ref, selection},
        %{active_route: %{ref: ref, request: request}} = state
      ) do
    Process.demonitor(ref, [:flush])

    next_state =
      state
      |> Map.put(:active_route, nil)
      |> handle_node_selection(request, selection)
      |> start_next_routing()
      |> schedule_dequeue()

    {:noreply, next_state}
  end

  def handle_info(:dequeue, state) do
    next_state =
      state
      |> Map.put(:dequeue_scheduled, false)
      |> dequeue_request()
      |> schedule_dequeue()

    {:noreply, next_state}
  end

  def handle_info(
        {:DOWN, ref, :process, _pid, reason},
        %{active_route: %{ref: ref, request: request}} = state
      ) do
    Logger.error(
      "Load balancer selection failed for request #{inspect(request.id)}: #{inspect(reason)}"
    )

    {:stop, {:load_balancer_selection_failed, reason}, state}
  end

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

  @spec handle_submit(request, state) :: result
        when request: ServerNode.request(),
             state: state(),
             result: {:noreply, state()}
  defp handle_submit(%{id: request_id} = request, state) do
    start_t = DateTime.utc_now()
    log(request_id, "received")

    received_request =
      add_history(request, %{
        event: :received,
        node: node(),
        timestamp: start_t,
        current_load: state.current_load
      })

    statistics_data = %{
      state.statistics_data
      | work_log: [
          {:received, start_t, request_id, state.current_load}
          | state.statistics_data.work_log
        ]
    }

    state = %{state | statistics_data: statistics_data}

    {:noreply, route_request(state, received_request)}
  end

  @spec handle_task_finished(request_id, start_t, end_t, request, state) :: result
        when request_id: term(),
             start_t: DateTime.t(),
             end_t: DateTime.t(),
             request: ServerNode.request(),
             state: state(),
             result: {:noreply, state()}
  defp handle_task_finished(request_id, _start_t, end_t, request, state) do
    statistics_data =
      state.statistics_data
      |> update_response_time(response_time(request, end_t))

    statistics_data = %{
      statistics_data
      | work_log: [
          {:finished, end_t, request_id, max(state.current_load - 1, 0)}
          | statistics_data.work_log
        ]
    }

    log(request_id, "finished")

    new_state =
      %{
        state
        | current_load: max(state.current_load - 1, 0),
          statistics_data: statistics_data
      }
      |> start_next_routing()
      |> schedule_dequeue()

    {:noreply, new_state}
  end

  @spec route_request(state, request) :: state
        when state: state(),
             request: ServerNode.request()
  defp route_request(state, request) do
    %{state | routing_queue: :queue.in(request, state.routing_queue)}
    |> start_next_routing()
  end

  defp start_next_routing(%{active_route: active_route} = state) when not is_nil(active_route),
    do: state

  defp start_next_routing(state), do: start_routing_task(state)

  defp dequeue_request(state) do
    if state.request_queue != [] and state.current_load < state.server_spec.max_load do
      {request, remaining_queue} = List.pop_at(state.request_queue, -1)
      request_id = request.id
      dequeued_t = DateTime.utc_now()

      dequeued_request =
        request
        |> add_history(%{
          event: :dequeued,
          node: node(),
          timestamp: dequeued_t,
          queue_length: length(state.request_queue) - 1
        })
        |> add_history(%{
          event: :received,
          node: node(),
          timestamp: DateTime.utc_now(),
          current_load: state.current_load
        })

      state = %{
        state
        | request_queue: remaining_queue,
          statistics_data: %{
            state.statistics_data
            | work_log: [
                {:dequeued, dequeued_t, request_id, state.current_load}
                | state.statistics_data.work_log
              ]
          }
      }

      execute_or_pass_task(node(), state, dequeued_request)
    else
      state
    end
  end

  defp schedule_dequeue(state) do
    if state.request_queue != [] and state.current_load < state.server_spec.max_load and
         not state.dequeue_scheduled do
      send(self(), :dequeue)
      %{state | dequeue_scheduled: true}
    else
      state
    end
  end

  defp start_routing_task(%{routing_queue: routing_queue} = state) do
    case :queue.out(routing_queue) do
      {:empty, _routing_queue} ->
        state

      {{:value, request}, remaining_routing_queue} ->
        load_balancer = state.server_spec.load_balancer
        load_balancer_state = state.load_balancer_state
        server_args = %{state: state, request: request}

        task =
          Task.Supervisor.async_nolink(ServerNode.TaskSupervisor, fn ->
            load_balancer.select_node(ServerNode.peers(), load_balancer_state, server_args)
          end)

        %{
          state
          | routing_queue: remaining_routing_queue,
            active_route: %{ref: task.ref, task: task, request: request}
        }
    end
  end

  defp handle_node_selection(state, request, {target, next_lb_state})
       when is_atom(target) do
    state =
      if target == node() do
        queue_task(state, request)
      else
        execute_or_pass_task(target, state, request)
      end

    %{state | load_balancer_state: next_lb_state}
  end

  defp handle_node_selection(state, request, {steal_targets, next_lb_state}) do
    new_state = queue_task(state, request)

    new_state =
      if state.current_load < state.server_spec.max_load,
        do: steal_and_queue(new_state, request, steal_targets),
        else: new_state

    %{new_state | load_balancer_state: next_lb_state}
  end

  defp steal_and_queue(state, request, steal_targets) do
    Enum.reduce(steal_targets, state, fn target, temp_state ->
      case ServerNode.steal_task(target) do
        {:ok, stolen_request} ->
          log(request.id, "stolen from #{inspect(format_node_name(target))}")

          stolen_request = %{
            stolen_request
            | metadata: Map.update(stolen_request.metadata, :hop_count, 1, &(&1 + 1))
          }

          stolen_state = %{
            temp_state
            | statistics_data: %{
                temp_state.statistics_data
                | work_log: [
                    {:stolen, DateTime.utc_now(), stolen_request.id, temp_state.current_load}
                    | temp_state.statistics_data.work_log
                  ]
              }
          }

          queue_task(stolen_state, stolen_request)

        {:error, :no_tasks_to_steal} ->
          log(request.id, "no tasks to steal from #{inspect(format_node_name(target))}")
          temp_state
      end
    end)
  end

  defp queue_task(state, %{id: request_id} = request) do
    log(request_id, "queued")
    queued_t = DateTime.utc_now()

    queued_request =
      add_history(request, %{
        event: :queued,
        node: node(),
        timestamp: queued_t,
        queue_length: length(state.request_queue) + 1
      })

    %{
      state
      | request_queue: [queued_request | state.request_queue],
        statistics_data: %{
          state.statistics_data
          | work_log: [
              {:queued, queued_t, request_id, state.current_load}
              | state.statistics_data.work_log
            ]
        }
    }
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
        |> put_in([:metadata, :hop_count], Map.get(executing_request.metadata, :hop_count, 0) + 1)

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

    statistics_data =
      state.statistics_data
      |> update_response_time(response_time(forwarded_request, passed_t))

    statistics_data = %{
      statistics_data
      | work_log: [
          {:passed, passed_t, request_id, state.current_load} | statistics_data.work_log
        ]
    }

    ServerNode.submit(
      request_id,
      payload,
      forwarded_metadata
    )

    %{state | statistics_data: statistics_data}
  end

  defp log(request_id, message) do
    Logger.info("[request_id=#{inspect(request_id)}] [message=\"#{message}\"]")
  end

  defp response_time(%{metadata: %{history: history}}, end_t) do
    case Enum.find(Enum.reverse(history), fn
           %{event: :received, node: received_node} -> received_node == node()
           _entry -> false
         end) do
      %{timestamp: received_t} -> DateTime.diff(end_t, received_t, :microsecond) / 1_000
      nil -> 0.0
    end
  end

  defp update_response_time(statistics_data, response_time) do
    response_time_count = statistics_data.response_time_count + 1

    recent_response_times =
      [response_time | statistics_data.recent_response_times]
      |> Enum.take(@last_x_response_count)

    %{
      statistics_data
      | avg_response_time:
          statistics_data.avg_response_time +
            (response_time - statistics_data.avg_response_time) / response_time_count,
        last_x_response_time: calculate_average_response_time(recent_response_times),
        response_time_count: response_time_count,
        recent_response_times: recent_response_times
    }
  end

  defp calculate_average_response_time([]), do: 0.0

  defp calculate_average_response_time(response_times) do
    Enum.sum(response_times) / length(response_times)
  end

  defp add_history(%{metadata: metadata} = request, entry) do
    history = Map.get(metadata, :history, [])
    %{request | metadata: Map.put(metadata, :history, history ++ [entry])}
  end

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

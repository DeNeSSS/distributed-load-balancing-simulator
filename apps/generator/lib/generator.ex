defmodule Generator do
  @moduledoc """
  Generates request data for local and distributed load tests.
  """
  use GenServer
  require Logger

  @type request :: term()
  @type node_select_fun :: ([node()], term() -> {node(), term()} | node())
  @type request_generator_fun :: (non_neg_integer() -> Enumerable.t())
  @type state :: %{
          nodes: [node()],
          node_select_fun: node_select_fun(),
          node_select_state: term(),
          request_generator: request_generator_fun(),
          requests: %{(request_id :: term()) => ServerNode.request()},
          dispatch_queue: :queue.queue(map()),
          active_dispatch: map() | nil
        }

  ### -------------------------------------------
  ### Public API
  ### -------------------------------------------

  @doc """
  Starts the Generator GenServer linked to the current process.
  """
  @spec start_link(options) :: result
        when options: keyword(),
             result: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))
  end

  @doc """
  Generates `count` requests utilizing the currently configured nodes in state.

  Dispatch runs in a separate process, allowing the generator to handle task
  results while requests are being spread across the interval.
  """
  @spec generate_traffic(count) :: result
        when count: non_neg_integer(),
             result: [request()] | {:error, {:dispatch_failed, term()}}
  def generate_traffic(count) do
    GenServer.call(__MODULE__, {:generate_traffic, count}, :infinity)
  end

  @doc """
  Generates `count` requests spread across `interval_ms` milliseconds with slight random jitter.
  """
  @spec generate_traffic_interval(count, interval_ms) :: result
        when count: non_neg_integer(),
             interval_ms: non_neg_integer(),
             result: [request()] | {:error, {:dispatch_failed, term()}}
  def generate_traffic_interval(0, _interval_ms), do: []

  def generate_traffic_interval(count, interval_ms) do
    GenServer.call(__MODULE__, {:generate_traffic_interval, count, interval_ms}, :infinity)
  end

  @doc """
  Generates `count` requests at approximately `tps` transactions per second.

  The request count and rate determine the total dispatch interval. Individual
  requests are distributed across that interval with slight random jitter.
  """
  @spec generate_traffic_tps(count, tps) :: result
        when count: non_neg_integer(),
             tps: pos_integer() | float(),
             result: [request()] | {:error, {:dispatch_failed, term()}}
  def generate_traffic_tps(0, _tps), do: []

  def generate_traffic_tps(count, tps) when is_number(tps) and tps > 0 do
    interval_ms = round(count * 1000 / tps)
    generate_traffic_interval(count, interval_ms)
  end

  def generate_traffic_tps(_count, tps) do
    raise ArgumentError, "tps must be greater than zero, got: #{inspect(tps)}"
  end

  ### -------------------------------------------
  ### Public API - Getters & Setters
  ### -------------------------------------------

  @doc """
  Returns the currently configured list of target nodes.
  """
  @spec get_nodes() :: result
        when result: [node()]
  def get_nodes do
    GenServer.call(__MODULE__, :get_nodes)
  end

  def add_node(node) do
    nodes = get_nodes()
    set_nodes([node | nodes])
  end

  def add_nodes(nodes) do
    registered_nodes = get_nodes()
    set_nodes(nodes ++ registered_nodes)
  end

  @doc """
  Updates the list of target nodes.
  """
  @spec set_nodes(nodes) :: result
        when nodes: [node()],
             result: :ok | {:error, term()}
  def set_nodes(nodes) when is_list(nodes) do
    GenServer.call(__MODULE__, {:set_nodes, nodes})
  end

  @doc """
  Returns the currently configured node selection function.
  """
  @spec get_node_select_fun() :: result
        when result: node_select_fun()
  def get_node_select_fun do
    GenServer.call(__MODULE__, :get_node_select_fun)
  end

  @doc """
  Updates the node selection function (arity 2: `fun(nodes, state)`).
  """
  @spec set_node_select_fun(fun) :: result
        when fun: node_select_fun(),
             result: :ok
  def set_node_select_fun(fun) when is_function(fun, 2) do
    GenServer.call(__MODULE__, {:set_node_select_fun, fun})
  end

  @doc """
  Returns the current state used by the node selection function.
  """
  @spec get_node_select_state() :: result
        when result: term()
  def get_node_select_state do
    GenServer.call(__MODULE__, :get_node_select_state)
  end

  @doc """
  Updates the state used by the node selection function.
  """
  @spec set_node_select_state(select_state) :: result
        when select_state: term(),
             result: :ok
  def set_node_select_state(select_state) do
    GenServer.call(__MODULE__, {:set_node_select_state, select_state})
  end

  @doc """
  Returns the currently configured request generator function.
  """
  @spec get_request_generator() :: result
        when result: request_generator_fun()
  def get_request_generator do
    GenServer.call(__MODULE__, :get_request_generator)
  end

  @doc """
  Updates the request generator function (arity 1: `fun(count)`).
  """
  @spec set_request_generator(fun) :: result
        when fun: request_generator_fun(),
             result: :ok
  def set_request_generator(fun) when is_function(fun, 1) do
    GenServer.call(__MODULE__, {:set_request_generator, fun})
  end

  def get_requests do
    GenServer.call(__MODULE__, :get_requests)
  end

  ### -------------------------------------------
  ### GenServer callbacks
  ### -------------------------------------------

  @doc """
  Initializes the Generator state with default or provided options.
  """
  @impl true
  @spec init(options) :: result
        when options: keyword(),
             result: {:ok, state()}
  def init(options) do
    nodes = Keyword.get(options, :nodes, [])

    node_select_fun =
      Keyword.get(options, :node_select_fun, fn nodes_list, _st -> Enum.random(nodes_list) end)

    node_select_state = Keyword.get(options, :node_select_state, nil)

    request_generator =
      Keyword.get(options, :request_generator, fn count -> List.duplicate(0.1, count) end)

    {:ok,
     %{
       nodes: nodes,
       node_select_fun: node_select_fun,
       node_select_state: node_select_state,
       request_generator: request_generator,
       requests: %{},
       dispatch_queue: :queue.new(),
       active_dispatch: nil
     }}
  end

  @impl true
  def terminate(reason, state) do
    IO.puts("Generator terminating with reason: #{inspect(reason)}")
    Generator.Measurement.write(__MODULE__, reason, state)
    :ok
  end

  @doc """
  Handles synchronous calls for traffic generation and state getters/setters.
  """
  @impl true
  @spec handle_call(request, from, current_state) :: result
        when request:
               {:generate_traffic, non_neg_integer()}
               | {:generate_traffic_interval, non_neg_integer(), non_neg_integer()}
               | :get_nodes
               | {:set_nodes, [node()]}
               | :get_node_select_fun
               | {:set_node_select_fun, node_select_fun()}
               | :get_node_select_state
               | {:set_node_select_state, term()}
               | :get_request_generator
               | {:set_request_generator, request_generator_fun()},
             from: GenServer.from(),
             current_state: state(),
             result:
               {:reply, [request()], state()}
               | {:reply, [node()], state()}
               | {:reply, node_select_fun(), state()}
               | {:reply, request_generator_fun(), state()}
               | {:reply, term(), state()}
               | {:reply, :ok, state()}
               | {:noreply, state()}
  def handle_call({:generate_traffic, count}, from, state) do
    enqueue_dispatch(count, 0, from, state)
  end

  def handle_call({:generate_traffic_interval, count, interval_ms}, from, state) do
    enqueue_dispatch(count, interval_ms, from, state)
  end

  def handle_call(:get_nodes, _from, state), do: {:reply, state.nodes, state}

  def handle_call({:set_nodes, nodes}, _from, state) do
    case connect_nodes(nodes) do
      :ok ->
        {:reply, :ok, %{state | nodes: nodes}}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:get_node_select_fun, _from, state), do: {:reply, state.node_select_fun, state}

  def handle_call({:set_node_select_fun, fun}, _from, state),
    do: {:reply, :ok, %{state | node_select_fun: fun}}

  def handle_call(:get_node_select_state, _from, state),
    do: {:reply, state.node_select_state, state}

  def handle_call({:set_node_select_state, select_state}, _from, state),
    do: {:reply, :ok, %{state | node_select_state: select_state}}

  def handle_call(:get_request_generator, _from, state),
    do: {:reply, state.request_generator, state}

  def handle_call({:set_request_generator, fun}, _from, state),
    do: {:reply, :ok, %{state | request_generator: fun}}

  def handle_call(:get_requests, _from, state),
    do: {:reply, state.requests, state}

  def handle_call(message, _from, state) do
    Logger.warning("Unexpected call message: #{inspect(message)}")
    {:reply, {:error, :unexpected_message}, state}
  end

  @doc """
  Handles asynchronous task results sent back by worker nodes.
  """
  @impl true
  @spec handle_cast(message, current_state) :: result
        when message: {:task_result, ServerNode.request(), term()} | term(),
             current_state: state(),
             result: {:noreply, state()}
  def handle_cast({:task_result, %{id: request_id, metadata: metadata}, result}, state) do
    Logger.info("Received task result #{inspect(request_id)}: #{inspect(result)}")

    new_requests =
      Map.update(
        state.requests,
        request_id,
        %{id: request_id, payload: nil, metadata: %{end_time: DateTime.utc_now()}},
        fn request ->
          update_in(request, [:metadata], fn _ ->
            Map.merge(metadata, %{result: result, end_time: DateTime.utc_now()})
          end)
        end
      )

    {:noreply, %{state | requests: new_requests}}
  end

  def handle_cast(message, state) do
    Logger.warning("Unexpected cast message: #{inspect(message)}")
    {:noreply, state}
  end

  @impl true
  def handle_info(
        {:dispatch_complete, dispatch_ref, task_pid, requests, next_select_state},
        %{active_dispatch: %{ref: dispatch_ref, pid: task_pid} = dispatch} = state
      ) do
    Process.demonitor(dispatch.monitor_ref, [:flush])
    GenServer.reply(dispatch.from, requests)

    next_state =
      %{state | active_dispatch: nil, node_select_state: next_select_state}
      |> start_next_dispatch()

    {:noreply, next_state}
  end

  def handle_info(
        {:DOWN, monitor_ref, :process, task_pid, reason},
        %{active_dispatch: %{monitor_ref: monitor_ref, pid: task_pid} = dispatch} = state
      ) do
    Logger.error("Request dispatch task failed: #{inspect(reason)}")
    GenServer.reply(dispatch.from, {:error, {:dispatch_failed, reason}})

    next_state =
      %{state | active_dispatch: nil}
      |> start_next_dispatch()

    {:noreply, next_state}
  end

  def handle_info(message, state) do
    Logger.warning("Unexpected info message: #{inspect(message)}")
    {:noreply, state}
  end

  ### -------------------------------------------
  ### Private functions
  ### -------------------------------------------

  defp enqueue_dispatch(_count, _interval_ms, _from, %{nodes: []} = state) do
    {:reply, [], state}
  end

  defp enqueue_dispatch(0, _interval_ms, _from, state) do
    {:reply, [], state}
  end

  defp enqueue_dispatch(count, interval_ms, from, state) do
    request_entries =
      state.request_generator.(count)
      |> Enum.to_list()
      |> Enum.map(fn payload ->
        %{id: "request-#{System.unique_integer([:positive, :monotonic])}", payload: payload}
      end)

    if request_entries == [] do
      {:reply, [], state}
    else
      dispatch = %{
        from: from,
        entries: request_entries,
        interval_ms: interval_ms
      }

      queued_state = %{
        state
        | dispatch_queue: :queue.in(dispatch, state.dispatch_queue)
      }

      {:noreply, start_next_dispatch(queued_state)}
    end
  end

  defp start_next_dispatch(%{active_dispatch: active} = state) when not is_nil(active), do: state

  defp start_next_dispatch(state) do
    case :queue.out(state.dispatch_queue) do
      {:empty, _queue} ->
        state

      {{:value, %{entries: _entries} = dispatch}, remaining_queue} when state.nodes == [] ->
        GenServer.reply(dispatch.from, [])

        %{state | dispatch_queue: remaining_queue}
        |> start_next_dispatch()

      {{:value, %{entries: []} = dispatch}, remaining_queue} ->
        GenServer.reply(dispatch.from, [])

        %{state | dispatch_queue: remaining_queue}
        |> start_next_dispatch()

      {{:value, dispatch}, remaining_queue} ->
        parent = self()
        dispatch_ref = make_ref()
        interval_ms = dispatch.interval_ms
        entries = dispatch.entries
        nodes = state.nodes
        select_fun = state.node_select_fun
        select_state = state.node_select_state

        request_records =
          Map.new(entries, fn %{id: id, payload: payload} ->
            {id,
             %{
               id: id,
               payload: payload,
               metadata: %{
                 from: parent,
                 hop_count: 1,
                 start_time: DateTime.utc_now()
               }
             }}
          end)

        {task_pid, monitor_ref} =
          spawn_monitor(fn ->
            dispatch_requests(
              parent,
              dispatch_ref,
              entries,
              interval_ms,
              nodes,
              select_fun,
              select_state
            )
          end)

        %{
          state
          | dispatch_queue: remaining_queue,
            requests: Map.merge(state.requests, request_records),
            active_dispatch: %{
              ref: dispatch_ref,
              pid: task_pid,
              monitor_ref: monitor_ref,
              from: dispatch.from
            }
        }
    end
  end

  defp dispatch_requests(
         parent,
         dispatch_ref,
         request_entries,
         interval_ms,
         nodes,
         node_select_fun,
         node_select_state
       ) do
    base_delay =
      if request_entries != [] and interval_ms > 0,
        do: div(interval_ms, length(request_entries)),
        else: 0

    next_select_state =
      Enum.reduce(request_entries, node_select_state, fn %{id: request_id, payload: payload},
                                                         acc_select_state ->
        if base_delay > 0 do
          Process.sleep(jitter_delay(base_delay))
        end

        {target_node, updated_select_state} =
          select_target_node(node_select_fun, nodes, acc_select_state)

        ServerNode.submit(request_id, payload, %{
          from: parent,
          hop_count: 1,
          start_time: DateTime.utc_now(),
          node: target_node
        })

        Logger.info("Dispatched request #{request_id} to node #{inspect(target_node)}")
        updated_select_state
      end)

    send(
      parent,
      {:dispatch_complete, dispatch_ref, self(), Enum.map(request_entries, & &1.payload),
       next_select_state}
    )
  end

  defp connect_nodes(nodes) do
    Enum.reduce_while(nodes, :ok, fn target, :ok ->
      case Node.connect(target) do
        true -> {:cont, :ok}
        false -> {:halt, {:error, {:node_connect_failed, target}}}
        :ignored -> {:halt, {:error, {:distribution_not_started, target}}}
      end
    end)
  end

  @spec select_target_node(fun, nodes, select_state) :: result
        when fun: node_select_fun(),
             nodes: [node()],
             select_state: term(),
             result: {node(), term()}
  defp select_target_node(fun, nodes, select_state) do
    case fun.(nodes, select_state) do
      {target, next_state} when is_atom(target) -> {target, next_state}
      target when is_atom(target) -> {target, select_state}
    end
  end

  @spec jitter_delay(base_delay) :: result
        when base_delay: non_neg_integer(),
             result: non_neg_integer()
  defp jitter_delay(base_delay) when base_delay <= 1, do: base_delay

  defp jitter_delay(base_delay) do
    jitter_range = max(1, round(base_delay * 0.3))
    offset = Enum.random(-jitter_range..jitter_range)
    max(0, base_delay + offset)
  end
end

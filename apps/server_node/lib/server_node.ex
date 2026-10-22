defmodule ServerNode do
  @moduledoc """
  The public API of the ServerNode application.
  """

  alias ServerNode.Cluster

  @type task :: module()
  @type request :: %{id: term(), payload: term()}
  @type start_options :: keyword()
  @type options :: keyword()
  @type load_balancer_state :: map()
  @type submit_options :: %{
          optional(:task) => task(),
          optional(:from) => pid(),
          optional(:node) => node(),
          optional(:key) => term(),
          optional(:id) => term(),
          optional(:request_id) => term()
        }

  @doc """
  Starts a server node process linked to the current process.

  The `:task` option selects the default task module and `:load_balancer`
  selects the routing strategy. Both default to the built-in implementations.
  """
  @spec start_link(options) :: result
        when options: start_options(),
             result: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(ServerNode.GenServer, options, name: __MODULE__)
  end

  @doc """
  Returns a specification to start this module under a supervisor.
  """
  @spec child_spec(options) :: result
        when options: start_options(),
             result: Supervisor.child_spec()
  def child_spec(options) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [options]},
      type: :worker,
      restart: :permanent,
      shutdown: 5000
    }
  end

  @doc """
  Connects the local BEAM node to a peer node.

  The peer must be addressable by the Erlang distribution system, for example
  as `:worker@host`. The operation is idempotent for already connected nodes.
  """
  @spec connect(peer) :: result
        when peer: node(),
             result: {:ok, String.t() | boolean()} | {:error, term()}
  def connect(peer) when is_atom(peer) do
    case Cluster.connect(peer) do
      {:ok, _} = result ->
        GenServer.cast(__MODULE__, {:connect, peer})
        result
      error ->
        error
    end
  end

  @doc """
  Returns the currently connected peer nodes.
  """
  @spec peers() :: result
        when result: [node()]
  def peers do
    Cluster.peers()
  end

  @doc """
  Executes a task locally or forwards it to a selected peer.

  Use `submit(id, payload, target_node)` when the request ID and target node
  are already known.

  The task module must implement `ServerNode.Task`. Pass `key: value` in options
  to make routing stable for the same key, or `node: node()` to target a peer directly.
  """
  @spec submit(request_id, payload, options) :: result
        when request_id: term(),
             payload: term(),
             options: submit_options() | node(),
             result: :ok
  def submit(request_id, payload, options \\ %{})

  def submit(request_id, payload, options) when is_map(options) do
    from = Map.get(options, :from, self())
    GenServer.cast(__MODULE__, {:submit, request_id, payload, from, options})
  end

  @spec submit(id, payload, target_node) :: result
        when id: term(),
             payload: term(),
             target_node: node(),
             result: :ok
  def submit(id, payload, target_node) when is_atom(target_node) do
    submit(payload, %{id: id, node: target_node, from: self()})
  end

  @doc """
  Submits a task directly to a remote server node.
  """
  @spec remote_submit(payload, target_node, options) :: result
        when payload: term(),
             target_node: node(),
             options: submit_options(),
             result: :ok
  def remote_submit(payload, target_node, options \\ %{})
      when is_atom(target_node) and is_map(options) do
    from = Map.get(options, :from, self())
    request_id = Map.get(options, :id, Map.get(options, :request_id, make_ref()))
    GenServer.cast({__MODULE__, target_node}, {:submit, request_id, payload, from, [[options]]})
  end

  @doc """
  Returns the health-check value (`:pong`) if healthy else returns (`:pong`).
  """
  @spec ping() :: result
        when result: :pong
  def ping do
    try do
      GenServer.call(__MODULE__, :ping, 500)
    catch
      :exit, _reason -> :pong
    end
  end

  @doc """
  Returns the task and load balancer configuration of the server node.
  """
  @spec get_server_spec() :: result
        when result: ServerNode.GenServer.server_spec()
  def get_server_spec do
    GenServer.call(__MODULE__, :get_server_spec)
  end

  @doc """
  Returns the request timing statistics collected by the server node.
  """
  @spec get_statistics_data() :: result
        when result: ServerNode.GenServer.statistics_data()
  def get_statistics_data do
    GenServer.call(__MODULE__, :get_statistics_data)
  end

  @doc """
  Returns the active server state.
  """
  @spec get_server_state() :: result
        when result: %{
          request_queue: [ServerNode.request()],
          current_load: non_neg_integer(),
          load_balancer_state: ServerNode.load_balancer_state()
        }
  def get_server_state do
    GenServer.call(__MODULE__, :get_server_state)
  end

  @doc """
  Updates the active load balancer module (currently not implemented).
  """
  @spec set_load_balancer(load_balancer, load_balancer_state) :: result
        when load_balancer: module(),
             load_balancer_state: load_balancer_state(),
             result: {:ok} | {:error, reason :: term()}
  def set_load_balancer(load_balancer, load_balancer_state),
    do: GenServer.call(__MODULE__, {:set_load_balancer, load_balancer, load_balancer_state})

  @doc """
  Returns the currently configured default task module (currently not implemented).
  """
  @spec get_task() :: result
        when result: String.t()
  def get_task, do: GenServer.call(__MODULE__, :get_task)

  @doc """
  Updates the default task module (currently not implemented).
  """
  @spec set_task(task) :: result
        when task: task(),
             result: :not_implemented
  def set_task(task), do: GenServer.call(__MODULE__, {:set_task, task})

    @doc """
  Returns the currently configured load balancer module.
  """
  @spec get_load_balancer() :: result
        when result: String.t()
  def get_load_balancer do
    GenServer.call(__MODULE__, :get_load_balancer)
  end

  @spec set_to_loadbalancer_mode(mode) :: result
        when mode: :classic | :distributed,
             result: :ok
  def set_to_loadbalancer_mode(mode) do
    GenServer.call(__MODULE__, {:set_to_loadbalancer_mode, mode})
  end
end

defmodule ServerNode do
  @moduledoc """
  The public API of the ServerNode application.
  """

  alias ServerNode.Cluster

  @type task :: module()
  @type request :: %{id: term(), payload: term(), metadata: map()}
  @type history_entry :: %{
          optional(atom()) => term(),
          event: atom(),
          node: node(),
          timestamp: DateTime.t()
        }
  @type start_options :: keyword()
  @type load_balancer_state :: map()
  @type submit_metadata :: %{optional(atom()) => term()}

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
        server_spec = get_server_spec()

        try do
          peer_server_spec = GenServer.call({__MODULE__, peer}, :get_server_spec)
          GenServer.cast(__MODULE__, {:connect, peer, peer_server_spec})
          GenServer.cast({__MODULE__, peer}, {:connect, node(), server_spec})
          result
        catch
          :exit, reason -> {:error, {:peer_server_spec_unavailable, peer, reason}}
        end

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

  The task module must implement `Request.Task`. Pass `key: value` in metadata
  to make routing stable for the same key, or `node: node()` to target a peer directly.
  """
  @spec submit(payload, metadata) :: result
        when payload: term(),
             metadata: submit_metadata(),
             result: :ok
  def submit(payload, metadata \\ %{})

  def submit(payload, metadata) when is_map(metadata) do
    request_id = Map.get(metadata, :id, Map.get(metadata, :request_id, make_ref()))
    submit(request_id, payload, metadata)
  end

  @spec submit(request_id, payload, metadata) :: result
        when request_id: term(),
             payload: term(),
             metadata: submit_metadata() | node(),
             result: :ok
  def submit(request_id, payload, metadata) when is_map(metadata) do
    target_node = Map.get(metadata, :node, node())

    request = %{
      id: request_id,
      payload: payload,
      metadata:
        metadata
        |> Map.put_new(:from, self())
        |> Map.put_new(:hop_count, 0)
        |> Map.put_new(:history, [
          %{
            event: :submitted,
            node: target_node,
            timestamp: DateTime.utc_now()
          }
        ])
    }

    GenServer.cast({__MODULE__, target_node}, {:submit, request})
  end

  def steal_task(node) do
    GenServer.call({__MODULE__, node}, {:steal_task})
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

  `avg_response_time` and `last_x_response_time` are measured in milliseconds.
  Each node measures from its own `:received` event until it either finishes
  the task or delegates it to another node. The latter is averaged over the
  most recent `@last_x_response_count` locally handled requests in
  `ServerNode.GenServer`.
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

  @spec set_mode(mode) :: result
        when mode: :classic | :distributed,
             result: :ok
  def set_mode(mode) do
    GenServer.call(__MODULE__, {:set_mode, mode})
  end
end

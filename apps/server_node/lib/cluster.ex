defmodule ServerNode.Cluster do
  @moduledoc """
  Maintains BEAM distribution connections to peer nodes.
  """

  use GenServer
  require Logger

  @type state :: MapSet.t(node())

  ### -------------------------------------------
  ### Public API
  ### -------------------------------------------

  @doc """
  Starts the cluster connection manager linked to the current process.
  """
  @spec start_link(options) :: result
        when options: keyword(),
             result: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @doc """
  Connects to a peer node and registers the connection bidirectionally.
  """
  @spec connect(peer) :: result
        when peer: node(),
             result: {:ok, String.t() | boolean()} | {:error, term()}
  def connect(peer) when is_atom(peer) do
    GenServer.call(__MODULE__, {:connect, peer})
  end

  @doc """
  Accepts an incoming peer connection and stores the peer in the cluster state.
  """
  @spec accept_connection(peer) :: result
        when peer: node(),
             result: :ok
  def accept_connection(peer) when is_atom(peer) do
    GenServer.call(__MODULE__, {:accept_connection, peer})
  end

  @doc """
  Returns the list of currently connected peer nodes, excluding the local node.
  """
  @spec peers() :: result
        when result: [node()]
  def peers do
    GenServer.call(__MODULE__, :peers)
  end

  ### -------------------------------------------
  ### GenServer callbacks
  ### -------------------------------------------

  @doc """
  Initializes the cluster state and attempts to connect to any initial peers provided in `options`.
  """
  @impl true
  @spec init(options) :: result
        when options: keyword(),
             result: {:ok, state()}
  def init(options) do
    initial_peers = Keyword.get(options, :peers, [])

    connected =
      Enum.filter(initial_peers, fn peer ->
        Node.connect(peer) == true
      end)

    {:ok, MapSet.new(connected)}
  end

  @doc """
  Handles synchronous calls for connecting to peers, accepting connections, and listing active peers.
  """
  @impl true
  @spec handle_call(request, from, current_state) :: result
        when request: {:connect, node()} | {:accept_connection, node()} | :peers,
             from: GenServer.from(),
             current_state: state(),
             result:
               {:reply, {:ok, String.t() | boolean()} | {:error, term()}, state()}
               | {:reply, :ok, state()}
               | {:reply, [node()], state()}
  def handle_call({:connect, peer}, _from, state) do
    case Node.connect(peer) do
      true ->
        case :rpc.call(peer, __MODULE__, :accept_connection, [node()]) do
          :ok ->
            {:reply, {:ok, "Connected to #{peer}"}, MapSet.put(state, peer)}

          {:badrpc, reason} ->
            {:reply, {:error, {:remote_call_failed, reason}}, state}

          response ->
            {:reply, {:error, {:unexpected_response, response}}, state}
        end

      false ->
        {:reply, {:ok, false}, state}

      :ignored ->
        {:reply, {:error, :distribution_not_started}, state}
    end
  end

  def handle_call({:accept_connection, peer}, _from, state) do
    {:reply, :ok, MapSet.put(state, peer)}
  end

  def handle_call(:peers, _from, state) do
    active_nodes = Node.list()

    connected_list =
      state
      |> MapSet.to_list()
      |> Enum.filter(&(&1 in active_nodes))

    {:reply, connected_list, MapSet.new(connected_list)}
  end

  def handle_call(message, _from, state) do
    Logger.warning("Unexpected call to Cluster, message: #{inspect(message)}")
    {:reply, {:error, :unexpected_message}, state}
  end

  @impl true
  def handle_cast(message, state) do
    Logger.warning("Unexpected cast to Cluster, message: #{inspect(message)}")
    {:noreply, state}
  end

  @impl true
  def handle_info(message, state) do
    Logger.warning("Unexpected info to Cluster, message: #{inspect(message)}")
    {:noreply, state}
  end
end

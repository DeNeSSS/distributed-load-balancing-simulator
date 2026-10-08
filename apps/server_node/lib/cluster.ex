defmodule ServerNode.Cluster do
  @moduledoc "Maintains BEAM distribution connections to peer nodes."

  use GenServer

  @doc "Starts the cluster connection manager."
  @spec start_link() :: :ignore | {:error, any()} | {:ok, pid()}
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options \\ []), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Connects to a peer and returns whether the connection succeeded."
  @spec connect(node()) :: {:ok, term()} | {:error, term()}
  def connect(peer),
    do: GenServer.call(__MODULE__, {:connect, peer})

  @doc "Accept connection"
  @spec accept_connection(node()) :: :ok
  def accept_connection(peer), do: GenServer.call(__MODULE__, {:accept_connection, peer})

  @doc "Returns connected peer nodes, excluding the local node."
  @spec peers() :: [node()]
  def peers,
    do: GenServer.call(__MODULE__, :peers)

  @impl true
  def init(options) do
    peers = Keyword.get(options, :peers, [])

    connected =
      Enum.filter(
        peers,
        &(Node.connect(&1) == true)
      )

    {:ok, MapSet.new(connected)}
  end

  @impl true
  def handle_call({:connect, peer}, _from, state) do
    case Node.connect(peer) do
      true ->
        case :rpc.call(peer, ServerNode.Cluster, :accept_connection, [node()]) do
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

  def handle_call(
        {:accept_connection, peer},
        _from,
        state
      ) do
    IO.puts(:ok_conn)
    {:reply, :ok, MapSet.put(state, peer)}
  end

  def handle_call(:peers, _from, state) do
    connected =
      Enum.filter(
        MapSet.to_list(state),
        &(&1 in Node.list())
      )

    connected_set = MapSet.new(connected)

    {:reply, connected, connected_set}
  end
end

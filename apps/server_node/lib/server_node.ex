defmodule ServerNode do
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
### Public Api
###-------------------------------------------

  @doc """
  Starts a server node process.

  The `:task` option selects the default task module and `:load_balancer`
  selects the routing strategy. Both default to the built-in implementations.
  """
  @spec start_link() :: :ignore | {:error, any()} | {:ok, pid()}
  @spec start_link(options()) :: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @doc """
  Connects the local BEAM node to a peer node.

  The peer must be addressable by the Erlang distribution system, for example
  as `:worker@host`. The operation is idempotent for already connected nodes.
  """
  @spec connect(node()) :: {:ok, boolean()} | {:error, term()}
  def connect(peer) when is_atom(peer), do: Cluster.connect(peer)

  @doc """
  Returns the currently connected peer nodes.
  """
  @spec peers() :: [node()]
  def peers, do: Cluster.peers()

  @doc """
  Executes a task locally or forwards it to a selected peer.

  The task module must implement `ServerNode.Task`. Pass `key: value` to make
  routing stable for the same key, or `node: node()` to target a peer directly.
  """
  @spec submit(term(), options() | node()) :: {:ok, term()} | {:error, term()}
  def submit(payload, options \\ [])
  def submit(payload, target) when is_atom(target), do: submit(payload, node: target)
  def submit(payload, options) when is_list(options) do
    if Keyword.keyword?(options) do
      GenServer.call(__MODULE__, {:submit, payload, options})
    else
      {:error, {:invalid_options, options}}
    end
  end
  def submit(_payload, options), do: {:error, {:invalid_options, options}}

  @doc """
  Returns the legacy health-check value.
  """
  def ping do
    :pong
  end

  def get_load_balancer, do: GenServer.call(__MODULE__, :get_load_balancer)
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

    with :ok <- validate_task(task),
         :ok <- validate_load_balancer(load_balancer) do
      {:ok, %{task: task, load_balancer: load_balancer}}
    end
  end

  @impl true
  def handle_call({:submit, payload, options}, _from, state) do
    with task = Keyword.get(options, :task, state.task),
         :ok <- validate_task(task),
         {:ok, target} <- target_node(options, state.load_balancer),
         {:ok, result} <- execute(target, task, payload) do
      {:reply, {:ok, result}, state}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end
  def handle_call(:get_load_balancer, _from, state), do:
    {:ok, state.load_balancer}

###-------------------------------------------
### priv functions
###-------------------------------------------

  defp target_node(options, load_balancer) do
    case Keyword.get(options, :node) do
      target when is_atom(target) and not is_nil(target) ->
        {:ok, target}

      _ ->
        nodes = [node() | peers()]
        key = Keyword.get(options, :key, Keyword.get(options, :request_id, make_ref()))
        {:ok, load_balancer.select_node(nodes, key)}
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

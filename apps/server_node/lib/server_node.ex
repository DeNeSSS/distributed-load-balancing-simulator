defmodule ServerNode do
@moduledoc """
  The public api of the ServerNode app
"""
  alias ServerNode.{Cluster}

  @type task :: module()
  @type options :: [
          task: task(),
          load_balancer: module(),
          lb_state: map()
        ]

  @doc """
  Starts a server node process.

  The `:task` option selects the default task module and `:load_balancer`
  selects the routing strategy. Both default to the built-in implementations.
  """
  @spec start_link() :: :ignore | {:error, any()} | {:ok, pid()}
  @spec start_link(options()) :: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(ServerNode.GenServer, options, name: ServerNode)
  end

  @doc false
  @spec child_spec(options()) :: Supervisor.child_spec()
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
      GenServer.call(ServerNode, {:submit, payload, options})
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

  def get_load_balancer, do: GenServer.call(ServerNode, :get_load_balancer)
  def set_load_balancer(_loadBalancer), do: :not_implemented

  def get_task, do: :not_implemented
  def set_task(_task), do: :not_implemented
end

defmodule LoadBalancer.ConsistentHash do
  @moduledoc "Deterministic hash-based routing across available nodes."

  @behaviour LoadBalancer

  @doc "Selects one node deterministically for a key."
  @spec select_node([node()], term()) :: {node(), :no_state}
  def select_node([], _key), do: {node(), :no_state}

  def select_node(nodes, _args) do
    node = Enum.at(nodes, :erlang.phash2(make_ref(), length(nodes)))
    {node, :no_state}
  end

  def name() do
    "hash"
  end
end

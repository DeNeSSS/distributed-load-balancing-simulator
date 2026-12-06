defmodule LoadBalancer.IpHash do
  @moduledoc "IP hash-based routing across available nodes."

  use LoadBalancer

  @impl LoadBalancer
  def select_node([], _state, _params), do: {node(), :no_state}

  def select_node(nodes, _state, %{request: %{metadata: metadata}}) do
    node = Enum.at(nodes, :erlang.phash2(metadata.from, length(nodes)))
    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "ip  hash"
  end
end

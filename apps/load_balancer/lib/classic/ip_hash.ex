defmodule LoadBalancer.IpHash do
  @moduledoc "IP hash-based routing across available nodes."

  use LoadBalancer

  @doc "Selects one node deterministically for a key."
  @impl LoadBalancer
  def select_node(nodes, _state, %{id: request_id, metadata: _metadata}) do
    node = Enum.at(nodes, :erlang.phash2(request_id, length(nodes)))
    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "ip  hash"
  end
end

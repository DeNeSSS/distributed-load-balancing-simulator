defmodule LoadBalancer.IdHash do
  @moduledoc "ID hash-based routing across available nodes."

  use LoadBalancer

  @impl LoadBalancer
  def select_node([], _state, _params), do: {node(), :no_state}

  def select_node(nodes, _state, %{request: %{id: request_id}}) do
    node = Enum.at(nodes, :erlang.phash2(request_id, length(nodes)))
    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "id  hash"
  end
end

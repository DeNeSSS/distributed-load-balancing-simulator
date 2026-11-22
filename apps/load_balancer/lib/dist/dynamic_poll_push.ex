defmodule LoadBalancer.DynamicPollPush do
  @moduledoc "Push-based routing across available nodes."

  use LoadBalancer
  alias LoadBalancer.Util

  @doc "Selects all nodes for a key."
  @impl LoadBalancer
  def select_node(nodes, state, _request) do
    node =
      case Util.route?(state) do
        false ->
          node()

        true ->
          Util.route(nodes)
      end

    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "Dynamic poll push, route by: #{Util.route_by()}"
  end
end

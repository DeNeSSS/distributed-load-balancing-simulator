defmodule LoadBalancer.DynamicPollPush do
  @moduledoc "Push-based routing across available nodes."

  # TODO: Use env variable for max queue size and route by
  @max_queue_size 10
  @route_by :queue # :queue, :avg_response_time, :last_x_response_time

  use LoadBalancer
  alias LoadBalancer.Util

  @doc "Selects all nodes for a key."
  @impl LoadBalancer
  def select_node(nodes, state, _request) do
    node =
      case Util.route?(state, @max_queue_size) do
        false ->
          node()

        true ->
          Util.route(@route_by, nodes)
      end

    {node, :no_state}
  end

  @impl LoadBalancer
  def name() do
    "Dynamic poll push, route by: #{@route_by}"
  end
end

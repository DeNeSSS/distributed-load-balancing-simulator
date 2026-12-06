defmodule LoadBalancer.ClassicDynamicPollPush do
  @moduledoc "Push-based routing across available nodes."

  use LoadBalancer
  alias LoadBalancer.Util

  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(nodes, lb_state, %{state: state}) do
    {Util.route(nodes, state), lb_state}
  end

  @impl LoadBalancer
  def name(), do: "Classic dynamic poll push, route by: #{Util.route_by()}"
end

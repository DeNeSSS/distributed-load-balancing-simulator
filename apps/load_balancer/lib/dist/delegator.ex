defmodule LoadBalancer.Delegator do
  @moduledoc "Delegates saturated-node routing to a classic load-balancer strategy."

  use LoadBalancer
  alias LoadBalancer.Util

  @default_classic_load_balancer LoadBalancer.RoundRobin

  @impl LoadBalancer
  def name(), do: "Delegator"

  @impl LoadBalancer
  def init_state(opts) do
    load_balancer =
      Keyword.get(opts, :classic_load_balancer, @default_classic_load_balancer)

    %{classic_load_balancer: load_balancer, classic_state: load_balancer.init_state(opts)}
  end

  @impl LoadBalancer
  def select_node([], lb_state, _params), do: {node(), lb_state}

  def select_node(nodes, lb_state, %{state: server_state, request: request} = params) do
    case Util.route?(server_state, request) do
      true ->
        {node, classic_state} =
          lb_state.classic_load_balancer.select_node(
            nodes,
            lb_state.classic_state,
            params
          )

        {node, %{lb_state | classic_state: classic_state}}

      false ->
        {node(), lb_state}
    end
  end

  @impl LoadBalancer
  def add_node(node, params, state) do
    classic_state = state.classic_load_balancer.add_node(node, params, state.classic_state)
    %{state | classic_state: classic_state}
  end

  @impl LoadBalancer
  def remove_node(node, state) do
    classic_state = state.classic_load_balancer.remove_node(node, state.classic_state)
    %{state | classic_state: classic_state}
  end
end

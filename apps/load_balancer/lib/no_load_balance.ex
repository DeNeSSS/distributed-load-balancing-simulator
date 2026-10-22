defmodule LoadBalancer.NoLoadBalance do
  use LoadBalancer

  def select_node(_nodes, _loadBalancerState, _params) do
    {node(), :no_state}
  end

  def name() do
    "no load balance"
  end
end

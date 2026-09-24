defmodule LoadBalancer.NoLoadBalance do

  @behaviour LoadBalancer

  def select_node(_nodes, _loadBalancerState) do
    {node(), :no_state}
  end

  def name() do
    "no load balance"
  end
end

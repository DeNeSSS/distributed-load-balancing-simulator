defmodule LoadBalancer.NoLoadBalance do
  @moduledoc """
  This module implements a no load balancing strategy.
  It always selects the current node for processing requests, without considering the load or availability of other nodes.
  """

  use LoadBalancer

  def select_node(_nodes, _loadBalancerState, _params) do
    {node(), :no_state}
  end

  def name() do
    "no load balance"
  end
end

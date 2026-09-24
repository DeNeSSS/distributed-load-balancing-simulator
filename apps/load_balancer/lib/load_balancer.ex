defmodule LoadBalancer do
  @moduledoc "Behaviour for stateless node-selection strategies."

  @callback select_node(nodes :: [node()], loadBalancerState :: term()) ::
              {node(), loadBalancerState :: term()}

  @callback name() :: String.t()
end

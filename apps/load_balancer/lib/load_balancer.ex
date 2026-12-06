defmodule LoadBalancer do
  @moduledoc "Behaviour for stateless node-selection strategies."

  @callback select_node(nodes :: [node()], state :: term(), params :: term()) ::
              {node() | [node()], new_state :: term()}
  @callback add_node(node :: node(), params :: term(), state :: term()) :: state :: term()
  @callback remove_node(node :: node(), state :: term()) :: term()
  @callback init_state(params :: term()) :: term()
  @callback name() :: String.t()

  defmacro __using__(_opts) do
    quote do
      @behaviour LoadBalancer

      @impl LoadBalancer
      def add_node(_node, params, state), do: state

      @impl LoadBalancer
      def remove_node(_node, state), do: state

      @impl LoadBalancer
      def name(), do: Atom.to_string(__MODULE__)

      @impl LoadBalancer
      def init_state(_params), do: :no_state

      defoverridable add_node: 3, remove_node: 2, name: 0, init_state: 1
    end
  end
end

defmodule ServerNode.Task do
  @moduledoc "Behaviour implemented by serializable distributed tasks."

  @callback execute(payload :: term()) :: term()

  # @callback generate(count :: non_neg_integer(), arg :: term()) :: term()
end

defmodule ServerNode.Task.Echo do
  @moduledoc "Small default task used for health checks and examples."

  @behaviour ServerNode.Task

  @doc "Returns the payload unchanged."
  @spec execute(term()) :: term()
  def execute(payload), do: payload
end

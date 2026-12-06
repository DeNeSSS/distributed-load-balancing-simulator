defmodule Request.Task.Echo do
  @moduledoc "Small default task used for health checks and examples."

  @behaviour Request.Task

  @doc "Returns the payload unchanged."
  @spec execute(term()) :: term()
  def execute(payload), do: payload
end

defmodule ServerNode.Task.Timer do
  @moduledoc "Behaviour implemented by serializable distributed tasks with timer."

  @behaviour ServerNode.Task

  @impl ServerNode.Task
  @doc "Returns the payload unchanged."
  @spec execute(time :: non_neg_integer() | float()) :: :ok
  def execute(time) when is_number(time) and time >= 0 do
    :timer.sleep(round(1000 * time))
    :ok
  end
end

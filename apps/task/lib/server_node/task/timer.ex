defmodule ServerNode.Task.Timer do
  @moduledoc "Behaviour implemented by serializable distributed tasks with timer."

  @behaviour ServerNode.Task

  @impl ServerNode.Task
  @doc "Returns the payload unchanged."
  @spec execute(time :: non_neg_integer()) :: :ok
  def execute(time), do:
    :timer.sleep(1000 * time)
    :ok
end

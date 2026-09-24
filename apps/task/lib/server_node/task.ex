defmodule ServerNode.Task do
  @moduledoc "Behaviour implemented by serializable distributed tasks."

  @callback execute(payload :: term()) :: term()
end

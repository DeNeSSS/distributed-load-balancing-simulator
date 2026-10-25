defmodule Generator.Application do
  @moduledoc "Application callback for the data generator."

  use Application

  @impl true
  @spec start(any(), any()) :: {:error, any()} | {:ok, pid()}
  def start(_type, _args) do
    children = [
      {Generator, []}
    ]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: Generator.Supervisor
    )
  end
end

defmodule DataGenerator.Application do
  @moduledoc "Application callback for the data generator."

  use Application

  @impl true
  @spec start(any(), any()) :: {:error, any()} | {:ok, pid()}
  def start(_type, _args) do
    children = [
      {DataGenerator, []}
    ]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: DataGenerator.Supervisor
    )
  end
end

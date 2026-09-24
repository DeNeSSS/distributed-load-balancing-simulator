defmodule DataGenerator do
  @moduledoc "Generates request data for local and distributed load tests."

  @type request :: %{
          required(:id) => pos_integer(),
          required(:key) => String.t(),
          required(:payload) => map()
        }




  @doc "Generates `count` request payloads with unique positive identifiers."
  @spec generate_traffic(list(node()), non_neg_integer()) :: [request()]
  def generate_traffic(_nodes, 0), do: []
  def generate_traffic(nodes, count) when is_integer(count) and count >= 0 do
    Enum.map(
      1..count,
      fn index ->
        :rpc.call(Enum.random(nodes), ServerNode, :submit, index)
      end
    )
  end

  # defp request(index) do
  #   id = :erlang.unique_integer([:positive])

  #   [
  #     id: id,
  #     key: "request-#{index}",
  #     payload: %{sequence: index}
  #   ]
  # end
end

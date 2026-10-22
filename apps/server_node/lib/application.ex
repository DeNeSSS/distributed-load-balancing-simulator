defmodule ServerNode.Application do
  @moduledoc "Supervision tree for the server node application."

  use Application

  @impl true
  @spec start(any(), any()) ::
          {:error, any()} | {:ok, pid()}
  def start(_type, _args) do
    Logger.metadata(node: node())
    :ok = add_file_loggers()

    children = [
      {ServerNode.Cluster, []},
      {Task.Supervisor, name: ServerNode.TaskSupervisor},
      {ServerNode, load_balancer: load_balancer()}
    ]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: ServerNode.Supervisor
    )
  end

  defp add_file_loggers do
    for {:handler, id, module, config} <- [
          Application.fetch_env!(:server_node, :info_file_handler),
          Application.fetch_env!(:server_node, :error_file_handler)
        ] do
      :ok = :logger.add_handler(id, module, config)
    end

    :ok
  end

  defp load_balancer do
    case System.get_env("DISTLB_LOAD_BALANCER", "consistent_hash") do
      "no_load_balance" -> LoadBalancer.NoLoadBalance
      "round_robin" -> LoadBalancer.RoundRobin
      "consistent_hash" -> LoadBalancer.ConsistentHash
      name -> raise "unknown DISTLB_LOAD_BALANCER: #{name}"
    end
  end
end

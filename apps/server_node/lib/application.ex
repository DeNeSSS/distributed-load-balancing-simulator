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
      {ServerNode,
       load_balancer: load_balancer(),
       classic_load_balancer: classic_load_balancer(),
       task: task(),
       max_load: max_load()}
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
    case System.get_env("LOAD_BALANCER", "round_robin") do
      "no_load_balance" -> LoadBalancer.NoLoadBalance
      "round_robin" -> LoadBalancer.RoundRobin
      "weighted_round_robin" -> LoadBalancer.SmoothWeightedRoundRobin
      "ip_hash" -> LoadBalancer.IpHash
      "id_hash" -> LoadBalancer.IdHash
      "classic_periodic_poll_push" -> LoadBalancer.ClassicPeriodicPollPush
      "classic_dynamic_poll_push" -> LoadBalancer.ClassicDynamicPollPush
      "delegator" -> LoadBalancer.Delegator
      "dynamic_poll_pull" -> LoadBalancer.DynamicPollPull
      "dynamic_poll_push" -> LoadBalancer.DynamicPollPush
      "periodic_poll_pull" -> LoadBalancer.PeriodicPollPull
      "periodic_poll_push" -> LoadBalancer.PeriodicPollPush
      name -> raise "unknown DISTLB_LOAD_BALANCER: #{name}"
    end
  end

  defp classic_load_balancer do
    case System.get_env("CLASSIC_LOAD_BALANCER", "round_robin") do
      "round_robin" -> LoadBalancer.RoundRobin
      "weighted_round_robin" -> LoadBalancer.SmoothWeightedRoundRobin
      "ip_hash" -> LoadBalancer.IpHash
      "id_hash" -> LoadBalancer.IdHash
      name -> raise "unknown CLASSIC_LOAD_BALANCER: #{name}"
    end
  end

  defp task do
    case System.get_env("TASK", "default") do
      "default" -> Request.Task.Echo
      "timer" -> Request.Task.Timer
      name -> raise "unknown TASK: #{name}"
    end
  end

  defp max_load do
    case Integer.parse(System.get_env("MAX_LOAD", "1")) do
      {value, ""} when value > 0 ->
        value

      _ ->
        raise "MAX_LOAD must be a positive integer"
    end
  end
end

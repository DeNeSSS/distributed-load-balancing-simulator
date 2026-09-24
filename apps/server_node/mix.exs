defmodule ServerNode.MixProject do
  use Mix.Project

  def project do
    [
      app: :server_node,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :crypto],
      mod: {ServerNode.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # {:dep_from_hexpm, "~> 0.3.0"},
      # {:dep_from_git, git: "https://github.com/elixir-lang/my_dep.git", tag: "0.1.0"},
      {:load_balancer, in_umbrella: true},
      {:task, in_umbrella: true},
      {:exsync, "~> 0.4", only: :dev},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end
end

defmodule Generator.MixProject do
  use Mix.Project

  def project do
    [
      app: :generator,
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

  def application do
    [
      extra_applications: [:logger],
      mod: {Generator.Application, []}
    ]
  end

  def deps do
    [
      {:server_node, in_umbrella: true, runtime: false},
      {:exsync, "~> 0.4", only: :dev},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end
end

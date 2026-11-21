defmodule Distlb.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      consolidate_protocols: Mix.env() != :dev,
      start_permanent: Mix.env() == :prod,
      extra_applications: extra_applications(Mix.env()),
      deps: deps()
    ]
  end

  defp extra_applications(_env), do: [:logger]

  # Dependencies listed here are available only for this
  # project and cannot be accessed from applications inside
  # the apps folder.
  #
  # Run "mix help deps" for examples and options.
  defp deps do
    [
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end
end

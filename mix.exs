defmodule Palace.MixProject do
  use Mix.Project

  def project do
    [
      app: :palace,
      version: "0.4.0",
      elixir: "~> 1.15",
      start_permanent: false,
      escript: escript(),
      deps: deps()
    ]
  end

  defp escript do
    [main_module: Palace.CLI, path: "_build/palace"]
  end

  defp deps do
    [
      {:yaml_elixir, "~> 2.12"}
    ]
  end
end

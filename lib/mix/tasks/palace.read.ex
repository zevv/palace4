defmodule Mix.Tasks.Palace.Read do
  @moduledoc """
  Read a puff by id in full detail.

  ## Usage

      mix palace.read session-lifecycle
      mix palace.read audit-domain
  """

  use Mix.Task

  @shortdoc "Read a puff in full detail"

  @impl Mix.Task
  def run([]) do
    Mix.shell().error("Usage: mix palace.read <puff-id>")
  end

  def run([id]) do
    index = Palace.index()

    case Map.get(index.by_id, id) do
      nil ->
        Mix.shell().error("No puff with id: #{id}")

        # Suggest close matches
        close =
          index.puffs
          |> Enum.filter(&String.contains?(&1.id, id))
          |> Enum.map(& &1.id)

        if close != [] do
          Mix.shell().info("Did you mean: #{Enum.join(close, ", ")}?")
        end

      puff ->
        Mix.shell().info(Palace.format_full(puff))
    end
  end

  def run(_), do: run([])
end

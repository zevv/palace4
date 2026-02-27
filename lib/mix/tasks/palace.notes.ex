defmodule Mix.Tasks.Palace.Notes do
  @moduledoc """
  Collect and display notes from all puffs.

  Notes are observations the keeper made that don't belong in any lens —
  cross-cutting concerns, loose ends, things that seemed off.

  ## Usage

      mix palace.notes
  """

  use Mix.Task

  @shortdoc "Show all keeper notes across puffs"

  @impl Mix.Task
  def run(_args) do
    index = Palace.index()

    puffs_with_notes =
      index.puffs
      |> Enum.filter(& &1.notes)
      |> Enum.sort_by(& &1.id)

    if puffs_with_notes == [] do
      Mix.shell().info("(no notes in any puff)")
    else
      total = length(puffs_with_notes)
      Mix.shell().info("Notes from #{total} puffs:\n")

      Enum.each(puffs_with_notes, fn puff ->
        Mix.shell().info("--- #{puff.id} (#{puff.subject}) ---")
        Mix.shell().info(puff.notes)
        Mix.shell().info("")
      end)
    end
  end
end

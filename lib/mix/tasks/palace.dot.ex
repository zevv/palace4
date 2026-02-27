defmodule Mix.Tasks.Palace.Dot do
  @moduledoc """
  Emit a Graphviz DOT graph of puff parent relationships.

  Visual encoding:
  - Node fill color: conflict count drives red, missing drives yellow, clean is green
  - Node border thickness: number of lenses (thin=1, medium=2, thick=3)
  - Node border color: pass number (gray=1, bright=2+)
  - Edge thickness: child count of parent (thicker = more children)
  - Edge style: dashed if child has fewer lenses than parent

  ## Usage

      mix palace.dot              # print to stdout
      mix palace.dot | dot -Tpng -o palace.png
      mix palace.dot | dot -Tsvg -o palace.svg
  """

  use Mix.Task

  @shortdoc "Show puff parent relationships as DOT graph"

  @impl Mix.Task
  def run(_args) do
    index = Palace.index()

    child_counts =
      Enum.reduce(index.puffs, %{}, fn puff, acc ->
        Enum.reduce(puff.parents, acc, fn parent_id, inner ->
          Map.update(inner, parent_id, 1, &(&1 + 1))
        end)
      end)

    Mix.shell().info("digraph palace {")
    Mix.shell().info("  rankdir=LR;")
    Mix.shell().info("  bgcolor=\"#1a1a2e\";")
    Mix.shell().info("  node [shape=box, fontsize=10, style=filled, fontcolor=\"#e0e0e0\"];")
    Mix.shell().info("  edge [color=\"#555555\"];")

    Enum.each(index.puffs, fn puff ->
      label = String.replace(puff.subject, "\"", "\\\"")
      lens_count = map_size(puff.lenses)

      fill = node_color(puff.conflicts, puff.missing)
      penwidth = lens_penwidth(lens_count)
      border_color = pass_color(puff.pass)

      stats = stats_label(puff)

      Mix.shell().info(
        "  \"#{puff.id}\" [label=\"#{label}\\n#{stats}\", " <>
          "fillcolor=\"#{fill}\", color=\"#{border_color}\", penwidth=#{penwidth}];"
      )
    end)

    Enum.each(index.puffs, fn puff ->
      child_lenses = map_size(puff.lenses)

      Enum.each(puff.parents, fn parent_id ->
        parent_children = Map.get(child_counts, parent_id, 1)
        edge_width = edge_penwidth(parent_children)
        parent_lenses = lens_count_for(index, parent_id)
        style = if child_lenses < parent_lenses, do: "dashed", else: "solid"

        Mix.shell().info(
          "  \"#{puff.id}\" -> \"#{parent_id}\" [penwidth=#{edge_width}, style=#{style}, color=\"#888888\"];"
        )
      end)
    end)

    Mix.shell().info("}")
  end

  defp stats_label(puff) do
    parts =
      [
        "[#{puff.id}]",
        if(puff.conflicts > 0, do: "C:#{puff.conflicts}"),
        if(puff.missing > 0, do: "M:#{puff.missing}"),
        "L:#{map_size(puff.lenses)}",
        "P:#{puff.pass}"
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")

    parts
  end

  # Conflicts are red (architectural smell). Missing is yellow (backlog).
  # Unclassified gaps (legacy puffs not yet re-indexed) show as gray.
  # Clean is green.
  defp node_color(conflicts, _missing) when conflicts >= 3, do: "#6b2020"
  defp node_color(conflicts, _missing) when conflicts >= 1, do: "#5a2d2d"
  defp node_color(0, missing) when missing >= 6, do: "#5a5a2d"
  defp node_color(0, missing) when missing >= 3, do: "#3d5a2d"
  defp node_color(0, missing) when missing >= 1, do: "#2d5a3d"
  defp node_color(0, 0), do: "#2d4a2d"

  defp lens_penwidth(1), do: 1.0
  defp lens_penwidth(2), do: 2.0
  defp lens_penwidth(_), do: 3.0

  defp pass_color(1), do: "#666666"
  defp pass_color(_), do: "#e0e0e0"

  defp edge_penwidth(n) when n <= 2, do: 1.0
  defp edge_penwidth(n) when n <= 5, do: 2.0
  defp edge_penwidth(_), do: 3.0

  defp lens_count_for(index, id) do
    case Map.get(index.by_id, id) do
      nil -> 0
      puff -> map_size(puff.lenses)
    end
  end
end

defmodule Mix.Tasks.Palace.Status do
  @moduledoc """
  Palace status dashboard with coverage metrics and work suggestions.

  ## Usage

      mix palace.status
  """

  use Mix.Task

  @shortdoc "Palace status and work menu"

  @stub_threshold 3

  @impl Mix.Task
  def run(_args) do
    index = Palace.index()
    config = Palace.Config.load!()

    Palace.Trace.log_status()

    print_summary(index)
    print_gaps(index)
    print_quality(index)
    print_source_coverage(index, config)
    print_depth(index)
    print_work_suggestions(index, config)
  end

  # -- summary --

  defp print_summary(index) do
    total = length(index.puffs)
    with_gap = Enum.count(index.puffs, &(not is_nil(&1.gap)))
    by_pass = Enum.frequencies_by(index.puffs, & &1.pass)

    pass_str =
      by_pass
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_join("  ", fn {p, c} -> "pass-#{p}: #{c}" end)

    avg_lenses =
      if total > 0 do
        index.puffs
        |> Enum.map(&map_size(&1.lenses))
        |> then(fn ls -> Enum.sum(ls) / length(ls) end)
        |> Float.round(1)
      else
        0.0
      end

    info("Palace v4: #{total} puffs, #{with_gap} with gaps, #{avg_lenses} lenses/puff avg")
    info("Passes: #{pass_str}")
    info("")
  end

  # -- gaps --

  defp print_gaps(index) do
    total_conflicts = Enum.sum(Enum.map(index.puffs, & &1.conflicts))
    total_missing = Enum.sum(Enum.map(index.puffs, & &1.missing))
    puffs_with_conflicts = Enum.count(index.puffs, &(&1.conflicts > 0))
    puffs_with_missing = Enum.count(index.puffs, &(&1.missing > 0))

    unclassified =
      index.puffs
      |> Enum.filter(&(not is_nil(&1.gap) and &1.conflicts == 0 and &1.missing == 0))
      |> length()

    info(
      "Gaps: #{total_conflicts} conflicts (#{puffs_with_conflicts} puffs), #{total_missing} missing (#{puffs_with_missing} puffs)"
    )

    if unclassified > 0 do
      info("  #{unclassified} puffs have unclassified gaps (need CONFLICT/MISSING prefix)")
    end

    if puffs_with_conflicts > 0 do
      info("")
      info("Conflicts:")

      index.puffs
      |> Enum.filter(&(&1.conflicts > 0))
      |> Enum.sort_by(& &1.conflicts, :desc)
      |> Enum.each(&info("  #{&1.id}: #{&1.conflicts} conflicts"))
    end

    info("")
  end

  # -- puff quality: stubs, attributions --

  defp print_quality(index) do
    stubs = Enum.filter(index.puffs, &Palace.Puff.stub?(&1, @stub_threshold))
    no_sources = Enum.filter(index.puffs, &(Palace.Puff.all_source_paths(&1) == []))
    substantive = length(index.puffs) - length(stubs)

    info(
      "Quality: #{substantive} substantive, #{length(stubs)} stubs (<#{@stub_threshold} lines/lens avg)"
    )

    if stubs != [] do
      stubs
      |> Enum.sort_by(&Palace.Puff.content_size/1)
      |> Enum.each(fn puff ->
        ll = Palace.Puff.lens_lines(puff)

        lens_detail =
          Palace.Puff.known_lenses()
          |> Enum.map(fn l -> "#{l}:#{Map.get(ll, l, 0)}" end)
          |> Enum.join(" ")

        info("  stub  #{puff.id}  #{lens_detail}")
      end)
    end

    if no_sources != [] do
      info("")

      info(
        "Missing @ attributions: #{length(no_sources)}/#{length(index.puffs)} puffs have no source paths"
      )
    end

    info("")
  end

  # -- source file coverage --

  defp print_source_coverage(index, config) do
    manifest = Palace.Config.source_manifest(config)

    # Collect all cited paths from puffs
    cited =
      index.puffs
      |> Enum.flat_map(&Palace.Puff.all_source_paths/1)
      |> MapSet.new()

    info("Source coverage:")

    Enum.each(Palace.Puff.known_lenses(), fn lens ->
      files = Map.get(manifest, lens, [])
      total_files = length(files)
      total_lines = line_count(files, config.project_root)

      covered_files = Enum.filter(files, &MapSet.member?(cited, &1))
      covered_count = length(covered_files)
      covered_lines = line_count(covered_files, config.project_root)

      pct = if total_files > 0, do: Float.round(covered_count / total_files * 100, 0), else: 0.0

      info(
        "  #{String.pad_trailing(lens, 10)} #{covered_count}/#{total_files} files (#{trunc(pct)}%), #{covered_lines}/#{total_lines} lines"
      )
    end)

    info("")
  end

  defp line_count(rel_paths, root) do
    Enum.reduce(rel_paths, 0, fn path, acc ->
      abs = Path.join(root, path)

      case File.read(abs) do
        {:ok, content} -> acc + length(String.split(content, "\n"))
        _ -> acc
      end
    end)
  end

  # -- hierarchy depth --

  defp print_depth(index) do
    depths =
      Enum.map(index.puffs, fn puff ->
        {puff.id, puff_depth(puff, index, MapSet.new())}
      end)

    by_depth = Enum.frequencies_by(depths, &elem(&1, 1))

    depth_str =
      by_depth
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_join("  ", fn {d, c} -> "depth-#{d}: #{c}" end)

    max_depth = depths |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end)
    leaf_count = Enum.count(index.puffs, fn puff -> Map.get(index.by_parent, puff.id) == nil end)

    info("Hierarchy: #{depth_str}  max=#{max_depth}  leaves=#{leaf_count}")

    parentless =
      index.puffs
      |> Enum.filter(&(&1.parents == []))
      |> Enum.map(& &1.id)

    if length(parentless) > 1 do
      info("  roots: #{Enum.join(parentless, ", ")}")
    end

    info("")
  end

  defp puff_depth(puff, index, seen) do
    if puff.parents == [] or MapSet.member?(seen, puff.id) do
      0
    else
      seen = MapSet.put(seen, puff.id)

      puff.parents
      |> Enum.map(fn pid ->
        case Map.get(index.by_id, pid) do
          nil -> 1
          parent -> 1 + puff_depth(parent, index, seen)
        end
      end)
      |> Enum.max()
    end
  end

  # -- work suggestions --

  defp print_work_suggestions(index, config) do
    info("Work suggestions:")
    info("")

    # 1. Dangling references: puffs referencing source files that no longer exist
    dangling =
      index.puffs
      |> Enum.map(fn puff ->
        source_paths = Palace.Puff.all_source_paths(puff)

        missing =
          source_paths
          |> Enum.reject(fn rel ->
            abs = Path.join(config.project_root, rel)
            File.exists?(abs)
          end)

        {puff, missing}
      end)
      |> Enum.reject(fn {_, missing} -> missing == [] end)
      |> Enum.sort_by(fn {_, missing} -> -length(missing) end)

    if dangling != [] do
      total = Enum.reduce(dangling, 0, fn {_, m}, acc -> acc + length(m) end)
      info("  Dangling references (#{total} source files no longer exist):")

      dangling
      |> Enum.take(15)
      |> Enum.each(fn {puff, missing} ->
        info("    #{puff.id} — #{Enum.join(missing, ", ")}")
      end)

      if length(dangling) > 15, do: info("    ... and #{length(dangling) - 15} more")
      info("")
    end

    # 2. Stubs to re-index (have the structure but no content)
    stubs = Enum.filter(index.puffs, &Palace.Puff.stub?(&1, @stub_threshold))

    if stubs != [] do
      info("  Re-index (stubs with no real content, parents first):")

      stubs
      |> Enum.sort_by(fn puff ->
        children = length(Map.get(index.by_parent, puff.id) || [])
        {-children, puff.id}
      end)
      |> Enum.take(15)
      |> Enum.each(fn puff ->
        children = length(Map.get(index.by_parent, puff.id) || [])
        suffix = if children > 0, do: " (#{children} children)", else: ""
        info("    #{puff.id}#{suffix}")
      end)

      if length(stubs) > 15, do: info("    ... and #{length(stubs) - 15} more")
      info("")
    end

    # 3. Missing attributions (have content but no @ paths)
    no_sources =
      index.puffs
      |> Enum.reject(&Palace.Puff.stub?(&1, @stub_threshold))
      |> Enum.filter(&(Palace.Puff.all_source_paths(&1) == []))

    if no_sources != [] do
      info("  Add @ attributions (substantive but no source paths):")
      Enum.each(no_sources, &info("    #{&1.id}"))
      info("")
    end

    # 4. Uncovered source files (no puff cites them), largest first
    manifest = Palace.Config.source_manifest(config)

    cited =
      index.puffs
      |> Enum.flat_map(&Palace.Puff.all_source_paths/1)
      |> MapSet.new()

    uncovered =
      manifest
      |> Enum.flat_map(fn {lens, files} ->
        files
        |> Enum.reject(&MapSet.member?(cited, &1))
        |> Enum.map(fn path ->
          abs = Path.join(config.project_root, path)
          lines = file_lines(abs)
          {path, lens, lines}
        end)
      end)
      |> Enum.sort_by(fn {_, _, lines} -> -lines end)

    if uncovered != [] do
      info("  Uncovered files (#{length(uncovered)} files, largest first):")

      uncovered
      |> Enum.take(15)
      |> Enum.each(fn {path, lens, lines} ->
        info("    #{String.pad_trailing(Integer.to_string(lines), 5)} #{lens}  #{path}")
      end)

      if length(uncovered) > 15, do: info("    ... and #{length(uncovered) - 15} more")
      info("")
    end

    # 4. Leaf puffs with no children (candidates for deeper decomposition)
    large_leaves =
      index.puffs
      |> Enum.filter(fn puff ->
        is_leaf = Map.get(index.by_parent, puff.id) == nil
        is_large = Palace.Puff.content_size(puff) >= 10
        is_leaf and is_large
      end)
      |> Enum.sort_by(&(-Palace.Puff.content_size(&1)))

    if large_leaves != [] do
      info("  Decompose (substantive leaves, candidates for child puffs):")

      large_leaves
      |> Enum.take(5)
      |> Enum.each(fn puff ->
        info("    #{puff.id} (#{Palace.Puff.content_size(puff)} lines)")
      end)

      info("")
    end
  end

  defp file_lines(abs_path) do
    case File.read(abs_path) do
      {:ok, content} -> length(String.split(content, "\n"))
      _ -> 0
    end
  end

  defp info(msg), do: Mix.shell().info(msg)
end

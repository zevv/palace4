defmodule Palace.CLI do
  @moduledoc """
  Escript entry point for palace.

  Dispatches subcommands, supports `+` composability.
  """

  @usage """
  palace v4 — knowledge system

    palace lookup <terms...>           search puffs by keyword
    palace lookup --limit N <terms...> override result limit (default 10)
    palace read <puff-id>              full detail for one puff
    palace notes                       all keeper notes across puffs
    palace review <qid> --useful N --complete N --precise N --noise N
                                       rate a lookup result (1-5 scale)
    palace status                      coverage and work priorities
    palace source <path>[:<from>-<to>] read a source file (keeper)
    palace ingest                      submit a puff from stdin (keeper)
    palace update <id> <field>          update a single field from stdin
    palace which <path>[:<line>]        which puffs cover this file/line
    palace tree                        browse the puff hierarchy
    palace dot                         emit DOT graph of puff hierarchy
    palace init                        initialize .palace/ in current directory
    palace keep                        run the keeper agent

  Commands are composable with +:
    palace review q:ab12 --useful 4 --complete 3 --precise 5 --noise 4 + lookup session audit

  See PALACE.md for full documentation.
  """

  def main([]) do
    IO.puts(@usage)
  end

  def main(["--help"]) do
    IO.puts(@usage)
  end

  def main(argv) do
    argv
    |> split_on_plus()
    |> Enum.each(&run_segment/1)
  end

  defp split_on_plus(argv) do
    argv
    |> Enum.chunk_by(&(&1 == "+"))
    |> Enum.reject(&(&1 == ["+"]))
  end

  defp run_segment([]), do: :ok

  defp run_segment(["--help"]) do
    IO.puts(@usage)
  end

  defp run_segment([command | args]) do
    case command do
      "lookup" ->
        cmd_lookup(args)

      "read" ->
        cmd_read(args)

      "notes" ->
        cmd_notes(args)

      "gaps" ->
        cmd_gaps(args)

      "review" ->
        cmd_review(args)

      "status" ->
        cmd_status(args)

      "source" ->
        cmd_source(args)

      "ingest" ->
        cmd_ingest(args)

      "update" ->
        cmd_update(args)

      "which" ->
        cmd_which(args)

      "tree" ->
        cmd_tree(args)

      "glossary" ->
        IO.write(Palace.Glossary.render(Palace.index()))

      "dot" ->
        cmd_dot(args)

      "init" ->
        cmd_init(args)

      "keep" ->
        cmd_keep(args)

      other ->
        IO.puts(:stderr, "Unknown command: #{other}")
    end
  end

  # -- lookup --

  defp cmd_lookup([]) do
    IO.puts(:stderr, "Usage: palace lookup [--limit N] [--session ID] <term> [term...]")
  end

  defp cmd_lookup(args) do
    {opts, terms} = parse_lookup_args(args)

    if terms == [] do
      cmd_lookup([])
    else
      index = Palace.index()
      session_id = Keyword.get(opts, :session)

      {exclude, new_session?} =
        if session_id do
          loaded = Palace.Trace.load_session(session_id)
          {loaded, MapSet.size(loaded) == 0}
        else
          {MapSet.new(), false}
        end

      if new_session? do
        IO.puts("new session — run palace tree to orient\n")
      end

      lookup_opts = [
        limit: Keyword.get(opts, :limit, 10),
        exclude: exclude
      ]

      result = Palace.lookup(index, terms, lookup_opts)
      qid = Palace.Trace.gen_qid()

      Palace.Trace.log_lookup(qid, terms, result.total)

      if result.matches == [] and result.ancestors == [] do
        IO.puts("(no matches for: #{Enum.join(terms, ", ")})")
        IO.puts("\nleave a review: palace review #{qid} --note \"your feedback\"")
      else
        n_matches = length(result.matches)
        n_related = length(result.related)
        terms_str = Enum.join(terms, ", ")

        match_part =
          if result.limited do
            "#{n_matches} of #{result.total} matches"
          else
            "#{n_matches} matches"
          end

        related_part = if n_related > 0, do: " + #{n_related} related", else: ""
        limit_hint = if result.limited, do: " (--limit to see more)", else: ""

        IO.puts("#{match_part} for: #{terms_str}#{related_part}#{limit_hint} [q:#{qid}]\n")

        if session_id do
          IO.puts(Palace.format_result(result))

          served_ids = Palace.Query.served_ids(result)
          Palace.Trace.record_served(session_id, served_ids)
        else
          IO.puts(Palace.format_compact(result))
        end

        if result.matches == [] do
          IO.puts("\nleave a review: palace review #{qid} --note \"your feedback\"")
        end
      end
    end
  end

  defp parse_lookup_args(args), do: parse_lookup_args(args, [], [])

  defp parse_lookup_args(["--limit", n | rest], opts, terms),
    do: parse_lookup_args(rest, [{:limit, String.to_integer(n)} | opts], terms)

  defp parse_lookup_args(["--session", id | rest], opts, terms),
    do: parse_lookup_args(rest, [{:session, id} | opts], terms)

  defp parse_lookup_args([arg | rest], opts, terms),
    do: parse_lookup_args(rest, opts, terms ++ [arg])

  defp parse_lookup_args([], opts, terms), do: {opts, terms}

  # -- read --

  defp cmd_read([]) do
    IO.puts(:stderr, "Usage: palace read <puff-id>")
  end

  defp cmd_read([id]) do
    index = Palace.index()

    case Map.get(index.by_id, id) do
      nil ->
        IO.puts(:stderr, "No puff with id: #{id}")

        close =
          index.puffs
          |> Enum.filter(&String.contains?(&1.id, id))
          |> Enum.map(& &1.id)

        if close != [] do
          IO.puts("Did you mean: #{Enum.join(close, ", ")}?")
        end

      puff ->
        IO.puts(Palace.format_full(puff))
    end
  end

  defp cmd_read(_), do: cmd_read([])

  # -- notes --

  defp cmd_notes(_args) do
    index = Palace.index()

    puffs_with_notes =
      index.puffs
      |> Enum.filter(& &1.notes)
      |> Enum.sort_by(& &1.id)

    if puffs_with_notes == [] do
      IO.puts("(no notes in any puff)")
    else
      total = length(puffs_with_notes)
      IO.puts("Notes from #{total} puffs:\n")

      Enum.each(puffs_with_notes, fn puff ->
        IO.puts("--- #{puff.id} (#{puff.subject}) ---")
        IO.puts(puff.notes)
        IO.puts("")
      end)
    end
  end

  # -- gaps --

  defp cmd_gaps(_args) do
    index = Palace.index()

    puffs_with_gaps =
      index.puffs
      |> Enum.filter(&(&1.gap != nil and String.trim(&1.gap) != ""))
      |> Enum.sort_by(fn puff -> {-puff.conflicts, -puff.missing, puff.id} end)

    if puffs_with_gaps == [] do
      IO.puts("(no gaps found)")
    else
      conflicts = Enum.sum(Enum.map(puffs_with_gaps, & &1.conflicts))
      missing = Enum.sum(Enum.map(puffs_with_gaps, & &1.missing))

      IO.puts(
        "#{conflicts} conflicts, #{missing} missing across #{length(puffs_with_gaps)} puffs:\n"
      )

      Enum.each(puffs_with_gaps, fn puff ->
        IO.puts("=== #{puff.subject} ===")
        IO.puts("  [id: #{puff.id}]")
        IO.puts(String.replace(puff.gap, ~r/^/m, "  "))
        IO.puts("")
      end)
    end
  end

  # -- review --

  defp cmd_review([]) do
    IO.puts(:stderr, "Usage: palace review <qid> --note \"what was wrong\" [--as ROLE]")
  end

  defp cmd_review([qid | rest]) do
    review = parse_ratings(rest, %{})

    if not Map.has_key?(review, :note) or String.trim(review[:note]) == "" do
      IO.puts(:stderr, "Missing --note (tell us what was wrong)")
    else
      Palace.Trace.log_review(qid, review)
      IO.puts("Noted on q:#{qid}")
    end
  end

  defp parse_ratings([], acc), do: acc

  defp parse_ratings(["--useful", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :useful, parse_int(n)))

  defp parse_ratings(["--complete", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :complete, parse_int(n)))

  defp parse_ratings(["--precise", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :precise, parse_int(n)))

  defp parse_ratings(["--noise", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :noise, parse_int(n)))

  defp parse_ratings(["--as", role | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :as, role))

  defp parse_ratings(["--note" | rest], acc),
    do: Map.put(acc, :note, Enum.join(rest, " "))

  defp parse_ratings([_ | rest], acc), do: parse_ratings(rest, acc)

  defp parse_int(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _ -> nil
    end
  end

  # -- status --

  @stub_threshold 3

  defp cmd_status(_args) do
    index = Palace.index()
    config = Palace.Config.load!()

    Palace.Trace.log_status()

    status_summary(index)
    status_gaps(index)
    status_quality(index)
    status_lens_coverage(index)
    status_source_coverage(index, config)
    status_depth(index)
    status_work_suggestions(index, config)
  end

  defp status_summary(index) do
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

    by_model = Enum.frequencies_by(index.puffs, fn p -> p.model || "unknown" end)

    model_str =
      by_model
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.map_join("  ", fn {m, c} -> "#{m}: #{c}" end)

    IO.puts("Palace v4: #{total} puffs, #{with_gap} with gaps, #{avg_lenses} lenses/puff avg")
    IO.puts("Passes: #{pass_str}")
    IO.puts("Models: #{model_str}")
    IO.puts("")
  end

  defp status_gaps(index) do
    total_conflicts = Enum.sum(Enum.map(index.puffs, & &1.conflicts))
    total_missing = Enum.sum(Enum.map(index.puffs, & &1.missing))
    puffs_with_conflicts = Enum.count(index.puffs, &(&1.conflicts > 0))
    puffs_with_missing = Enum.count(index.puffs, &(&1.missing > 0))

    unclassified =
      index.puffs
      |> Enum.filter(&(not is_nil(&1.gap) and &1.conflicts == 0 and &1.missing == 0))
      |> length()

    IO.puts(
      "Gaps: #{total_conflicts} conflicts (#{puffs_with_conflicts} puffs), #{total_missing} missing (#{puffs_with_missing} puffs)"
    )

    if unclassified > 0 do
      IO.puts("  #{unclassified} puffs have unclassified gaps (need CONFLICT/MISSING prefix)")
    end

    if puffs_with_conflicts > 0 do
      IO.puts("")
      IO.puts("Conflicts:")

      index.puffs
      |> Enum.filter(&(&1.conflicts > 0))
      |> Enum.sort_by(& &1.conflicts, :desc)
      |> Enum.each(&IO.puts("  #{&1.id}: #{&1.conflicts} conflicts"))
    end

    IO.puts("")
  end

  defp status_quality(index) do
    stubs = Enum.filter(index.puffs, &Palace.Puff.stub?(&1, @stub_threshold))
    no_sources = Enum.filter(index.puffs, &(Palace.Puff.all_source_paths(&1) == []))
    substantive = length(index.puffs) - length(stubs)

    IO.puts(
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

        IO.puts("  stub  #{puff.id}  #{lens_detail}")
      end)
    end

    if no_sources != [] do
      IO.puts("")

      IO.puts(
        "Missing @ attributions: #{length(no_sources)}/#{length(index.puffs)} puffs have no source paths"
      )
    end

    IO.puts("")
  end

  defp status_lens_coverage(index) do
    total = length(index.puffs)

    IO.puts("Lens coverage:")

    Palace.Puff.known_lenses()
    |> Enum.each(fn lens ->
      with_lens = Enum.count(index.puffs, fn puff -> Map.has_key?(puff.lenses, lens) end)
      pct = if total > 0, do: Float.round(with_lens / total * 100, 0), else: 0.0

      IO.puts("  #{String.pad_trailing(lens, 10)} #{with_lens}/#{total} puffs (#{trunc(pct)}%)")
    end)

    IO.puts("")
  end

  defp status_source_coverage(index, config) do
    manifest = Palace.Config.source_manifest(config)

    cited =
      index.puffs
      |> Enum.flat_map(&Palace.Puff.all_source_paths/1)
      |> MapSet.new()

    IO.puts("Source coverage:")

    # Only show lenses that have source file globs in config
    # (flow is synthetic, written by keepers, not sourced from files)
    Enum.each(Palace.Puff.known_lenses() -- ["flow"], fn lens ->
      files = Map.get(manifest, lens, [])
      total_files = length(files)
      total_lines = status_line_count(files, config.project_root)

      covered_files = Enum.filter(files, &MapSet.member?(cited, &1))
      covered_count = length(covered_files)
      covered_lines = status_line_count(covered_files, config.project_root)

      pct = if total_files > 0, do: Float.round(covered_count / total_files * 100, 0), else: 0.0

      IO.puts(
        "  #{String.pad_trailing(lens, 10)} #{covered_count}/#{total_files} files (#{trunc(pct)}%), #{covered_lines}/#{total_lines} lines"
      )
    end)

    IO.puts("")
  end

  defp status_line_count(rel_paths, root) do
    Enum.reduce(rel_paths, 0, fn path, acc ->
      abs = Path.join(root, path)

      case File.read(abs) do
        {:ok, content} -> acc + length(String.split(content, "\n"))
        _ -> acc
      end
    end)
  end

  defp status_depth(index) do
    depths =
      Enum.map(index.puffs, fn puff ->
        {puff.id, status_puff_depth(puff, index, MapSet.new())}
      end)

    by_depth = Enum.frequencies_by(depths, &elem(&1, 1))

    depth_str =
      by_depth
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_join("  ", fn {d, c} -> "depth-#{d}: #{c}" end)

    max_depth = depths |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end)
    leaf_count = Enum.count(index.puffs, fn puff -> Map.get(index.by_parent, puff.id) == nil end)

    IO.puts("Hierarchy: #{depth_str}  max=#{max_depth}  leaves=#{leaf_count}")

    parentless =
      index.puffs
      |> Enum.filter(&(&1.parents == []))
      |> Enum.map(& &1.id)

    if length(parentless) > 1 do
      IO.puts("  roots: #{Enum.join(parentless, ", ")}")
    end

    IO.puts("")
  end

  defp status_puff_depth(puff, index, seen) do
    if puff.parents == [] or MapSet.member?(seen, puff.id) do
      0
    else
      seen = MapSet.put(seen, puff.id)

      puff.parents
      |> Enum.map(fn pid ->
        case Map.get(index.by_id, pid) do
          nil -> 1
          parent -> 1 + status_puff_depth(parent, index, seen)
        end
      end)
      |> Enum.max()
    end
  end

  defp status_work_suggestions(index, config) do
    IO.puts("Work suggestions:")
    IO.puts("")

    # Build attachment scores: how many puffs reference each puff (as parent or relates)
    attachment_scores =
      index.puffs
      |> Enum.reduce(%{}, fn puff, acc ->
        # Count children
        children = length(Map.get(index.by_parent, puff.id, []))

        # Count relates references (reverse lookup)
        related_by =
          index.puffs
          |> Enum.count(fn other -> puff.id in other.relates end)

        Map.put(acc, puff.id, children + related_by)
      end)

    # Missing puffs: referenced as parent/relates but don't exist
    missing_ids =
      index.puffs
      |> Enum.flat_map(fn puff -> puff.parents ++ puff.relates end)
      |> Enum.reject(&Map.has_key?(index.by_id, &1))
      |> Enum.frequencies()
      |> Enum.sort_by(fn {_, count} -> -count end)

    if missing_ids != [] do
      IO.puts("  Missing puffs (referenced but don't exist, build these first):")

      Enum.each(missing_ids, fn {id, count} ->
        IO.puts("    #{id} (referenced #{count}x)")
      end)

      IO.puts("")
    end

    # Stale sources: files that changed since the puffs covering them were written.
    # Grouped by file to avoid noise — one changed file may affect many puffs.
    stale_files =
      index.puffs
      |> Enum.flat_map(fn puff ->
        puff_mtime = puff_file_mtime(puff)

        puff
        |> Palace.Puff.all_source_paths()
        |> Enum.flat_map(fn rel ->
          abs = Path.join(config.project_root, rel)

          case File.stat(abs) do
            {:ok, %{mtime: mtime}} ->
              src_mtime = NaiveDateTime.from_erl!(mtime)

              if NaiveDateTime.compare(src_mtime, puff_mtime) == :gt,
                do: [{rel, puff.id}],
                else: []

            _ ->
              []
          end
        end)
      end)
      |> Enum.group_by(fn {rel, _} -> rel end, fn {_, id} -> id end)
      |> Enum.map(fn {rel, ids} -> {rel, Enum.uniq(ids)} end)
      |> Enum.sort_by(fn {_, ids} -> -length(ids) end)

    if stale_files != [] do
      IO.puts("  Changed files with puff coverage:")

      stale_files
      |> Enum.take(15)
      |> Enum.each(fn {rel, ids} ->
        IO.puts("    #{rel} — #{length(ids)} puffs")
      end)

      if length(stale_files) > 15, do: IO.puts("    ... and #{length(stale_files) - 15} more")
      IO.puts("")
    end

    # Dangling references: puffs referencing source files that no longer exist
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
      IO.puts("  Dangling references (#{total} source files no longer exist):")

      dangling
      |> Enum.take(15)
      |> Enum.each(fn {puff, missing} ->
        IO.puts("    #{puff.id} — #{Enum.join(missing, ", ")}")
      end)

      if length(dangling) > 15, do: IO.puts("    ... and #{length(dangling) - 15} more")
      IO.puts("")
    end

    stubs = Enum.filter(index.puffs, &Palace.Puff.stub?(&1, @stub_threshold))

    if stubs != [] do
      IO.puts("  Re-index (stubs with no real content, highest-attachment first):")

      stubs
      |> Enum.sort_by(fn puff -> -Map.get(attachment_scores, puff.id, 0) end)
      |> Enum.take(15)
      |> Enum.each(fn puff ->
        refs = Map.get(attachment_scores, puff.id, 0)
        suffix = if refs > 0, do: " (#{refs} refs)", else: ""
        IO.puts("    #{puff.id}#{suffix}")
      end)

      if length(stubs) > 15, do: IO.puts("    ... and #{length(stubs) - 15} more")
      IO.puts("")
    end

    no_sources =
      index.puffs
      |> Enum.reject(&Palace.Puff.stub?(&1, @stub_threshold))
      |> Enum.filter(&(Palace.Puff.all_source_paths(&1) == []))

    if no_sources != [] do
      IO.puts("  Add @ attributions (substantive but no source paths, highest-attachment first):")

      no_sources
      |> Enum.sort_by(fn puff -> -Map.get(attachment_scores, puff.id, 0) end)
      |> Enum.each(fn puff ->
        refs = Map.get(attachment_scores, puff.id, 0)
        suffix = if refs > 0, do: " (#{refs} refs)", else: ""
        IO.puts("    #{puff.id}#{suffix}")
      end)

      IO.puts("")
    end

    # Missing lenses: puffs that lack common lenses (prioritize flow and test)
    priority_lenses = ["flow", "test", "contract"]

    missing_lenses =
      priority_lenses
      |> Enum.map(fn lens ->
        without =
          index.puffs
          |> Enum.reject(fn puff -> Map.has_key?(puff.lenses, lens) end)
          |> Enum.reject(&Palace.Puff.stub?(&1, @stub_threshold))

        {lens, without}
      end)
      |> Enum.reject(fn {_, without} -> without == [] end)

    if missing_lenses != [] do
      Enum.each(missing_lenses, fn {lens, without} ->
        IO.puts(
          "  Add #{lens} lens (#{length(without)} puffs without, highest-attachment first):"
        )

        without
        |> Enum.sort_by(fn puff -> -Map.get(attachment_scores, puff.id, 0) end)
        |> Enum.take(10)
        |> Enum.each(fn puff ->
          refs = Map.get(attachment_scores, puff.id, 0)
          suffix = if refs > 0, do: " (#{refs} refs)", else: ""
          IO.puts("    #{puff.id}#{suffix}")
        end)

        if length(without) > 10, do: IO.puts("    ... and #{length(without) - 10} more")
      end)

      IO.puts("")
    end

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
          lines = status_file_lines(abs)
          mtime = status_file_mtime(abs)
          {path, lens, lines, mtime}
        end)
      end)
      |> Enum.sort_by(fn {_, _, _, mtime} -> mtime end, {:desc, NaiveDateTime})

    if uncovered != [] do
      IO.puts("  Uncovered files (#{length(uncovered)} files, most recent first):")

      uncovered
      |> Enum.take(15)
      |> Enum.each(fn {path, lens, lines, _mtime} ->
        IO.puts("    #{String.pad_trailing(Integer.to_string(lines), 5)} #{lens}  #{path}")
      end)

      if length(uncovered) > 15, do: IO.puts("    ... and #{length(uncovered) - 15} more")
      IO.puts("")
    end

    large_leaves =
      index.puffs
      |> Enum.filter(fn puff ->
        is_leaf = Map.get(index.by_parent, puff.id) == nil
        is_large = Palace.Puff.content_size(puff) >= 10
        is_leaf and is_large
      end)
      |> Enum.sort_by(&(-Palace.Puff.content_size(&1)))

    if large_leaves != [] do
      IO.puts("  Decompose (substantive leaves, candidates for child puffs):")

      large_leaves
      |> Enum.take(5)
      |> Enum.each(fn puff ->
        IO.puts("    #{puff.id} (#{Palace.Puff.content_size(puff)} lines)")
      end)

      IO.puts("")
    end
  end

  defp status_file_lines(abs_path) do
    case File.read(abs_path) do
      {:ok, content} -> length(String.split(content, "\n"))
      _ -> 0
    end
  end

  defp status_file_mtime(abs_path) do
    case File.stat(abs_path) do
      {:ok, %{mtime: mtime}} -> NaiveDateTime.from_erl!(mtime)
      _ -> ~N[1970-01-01 00:00:00]
    end
  end

  defp puff_file_mtime(puff) do
    path = Path.join(Palace.puffs_dir(), Palace.Puff.filename(puff))
    status_file_mtime(path)
  end

  # -- source --

  defp cmd_source([]) do
    IO.puts(:stderr, "Usage: palace source <path>[:<from>-<to>]")
  end

  defp cmd_source([spec]) do
    config = Palace.Config.load!()
    {rel_path, line_range} = parse_source_spec(spec)
    abs_path = Path.join(config.project_root, rel_path)

    Palace.Trace.log_source(spec)

    case File.read(abs_path) do
      {:ok, content} ->
        lines = String.split(content, "\n")
        total = length(lines)

        output =
          case line_range do
            nil ->
              lines
              |> Enum.with_index(1)
              |> Enum.map_join("\n", fn {line, num} -> "#{num}: #{line}" end)

            {from, to} ->
              clamped_to = min(to, total)

              lines
              |> Enum.slice((from - 1)..(clamped_to - 1)//1)
              |> Enum.with_index(from)
              |> Enum.map_join("\n", fn {line, num} -> "#{num}: #{line}" end)
          end

        lens = Palace.Config.lens_for(config, rel_path)
        header = "[#{rel_path}] #{total} lines, lens: #{lens || "unknown"}"

        IO.puts(header)
        IO.puts(output)

      {:error, reason} ->
        IO.puts(:stderr, "Cannot read #{abs_path}: #{reason}")
    end
  end

  defp cmd_source(_), do: IO.puts(:stderr, "Usage: palace source <path>[:<from>-<to>]")

  defp parse_source_spec(spec) do
    case Regex.run(~r/^(.+):(\d+)-(\d+)$/, spec) do
      [_, path, from, to] -> {path, {String.to_integer(from), String.to_integer(to)}}
      nil -> {spec, nil}
    end
  end

  # -- ingest --

  defp cmd_ingest(_args) do
    content = IO.read(:stdio, :eof)

    case Palace.Puff.parse_string(content) do
      {:ok, puff} -> ingest_validate_and_write(puff)
      {:error, reason} -> IO.puts(:stderr, "Invalid puff: #{reason}")
    end
  end

  @min_lines_per_lens 3

  defp ingest_validate_and_write(puff) do
    errors = ingest_validate(puff)

    if errors != [] do
      Enum.each(errors, &IO.puts(:stderr, "  error: #{&1}"))
      IO.puts(:stderr, "Puff rejected.")
      Palace.Trace.log_reject(Palace.Puff.filename(puff), errors)
    else
      filename = Palace.Puff.filename(puff)
      path = Path.join(Palace.puffs_dir(), filename)
      File.mkdir_p!(Palace.puffs_dir())

      # Archive existing puff to history/ before overwriting
      if File.exists?(path) do
        history_dir = Path.join(Palace.puffs_dir(), "history")
        File.mkdir_p!(history_dir)
        version = next_history_version(history_dir, puff.id)
        history_path = Path.join(history_dir, "#{puff.id}.#{version}.puff")
        File.rename!(path, history_path)
        IO.puts("archived #{filename} → history/#{puff.id}.#{version}.puff")
      end

      File.write!(path, Palace.Puff.to_string(puff))

      Palace.Trace.log_ingest(filename, puff.concepts)

      IO.puts("ok #{filename}")
    end
  end

  defp next_history_version(history_dir, id) do
    history_dir
    |> File.ls!()
    |> Enum.filter(&String.starts_with?(&1, "#{id}."))
    |> Enum.map(fn name ->
      case Regex.run(~r/\.(\d+)\.puff$/, name) do
        [_, n] -> String.to_integer(n)
        _ -> 0
      end
    end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  defp ingest_validate(puff) do
    []
    |> ingest_check(is_nil(puff.id) or puff.id == "", "no id")
    |> ingest_check(is_nil(puff.subject) or puff.subject == "", "no subject")
    |> ingest_check(puff.concepts == [], "no concepts")
    |> ingest_check(puff.pass < 1, "pass must be >= 1")
    |> ingest_check(is_nil(puff.model) or puff.model == "", "no model (required for provenance)")
    |> ingest_check_model_honesty(puff)
    |> ingest_check(
      map_size(puff.lenses) == 0,
      "no lenses (need at least one of: spec, impl, contract)"
    )
    |> ingest_check_lens_depth(puff)
    |> ingest_check_attributions(puff)
  end

  defp ingest_check_lens_depth(errors, puff) do
    ll = Palace.Puff.lens_lines(puff)

    Enum.reduce(ll, errors, fn {name, count}, acc ->
      if count < @min_lines_per_lens do
        [
          "#{name}: only #{count} lines (minimum #{@min_lines_per_lens}). " <>
            "Write a real summary or omit the lens entirely"
          | acc
        ]
      else
        acc
      end
    end)
  end

  defp ingest_check_attributions(errors, puff) do
    lenses_without_sources =
      puff.lenses
      |> Enum.filter(fn {_name, lens} -> lens.sources == [] end)
      |> Enum.map(&elem(&1, 0))

    errors =
      if lenses_without_sources != [] do
        names = Enum.join(lenses_without_sources, ", ")

        [
          "missing @ source attribution in: #{names}. " <>
            "Every lens needs at least one @ path:lines"
          | errors
        ]
      else
        errors
      end

    # Check that all source attributions are valid file paths
    invalid_sources =
      Enum.flat_map(puff.lenses, fn {name, lens} ->
        Enum.flat_map(lens.sources, fn src ->
          if Palace.Puff.normalize_source_path(src) == nil do
            [{"#{name}: #{src}"}]
          else
            []
          end
        end)
      end)

    if invalid_sources != [] do
      details = Enum.map_join(invalid_sources, ", ", &elem(&1, 0))

      [
        "invalid @ source attribution (not a file path): #{details}"
        | errors
      ]
    else
      errors
    end
  end

  defp ingest_check_model_honesty(errors, puff) do
    case System.get_env("PALACE_KEEPER_MODEL") do
      nil ->
        # Not running under palace keep — skip check
        errors

      expected when expected == puff.model ->
        errors

      expected ->
        [
          "model field says '#{puff.model}' but you are '#{expected}'. " <>
            "Do not copy headers from other puffs. Set model: to YOUR model identifier."
          | errors
        ]
    end
  end

  defp ingest_check(errors, true, msg), do: [msg | errors]
  defp ingest_check(errors, false, _msg), do: errors

  # -- update --

  @header_fields ~w(subject parent relates pass model concepts)
  @lens_fields ~w(spec impl contract test flow)
  @section_fields @lens_fields ++ ~w(gap notes)
  @updatable_fields @header_fields ++ @section_fields

  defp cmd_update([]) do
    IO.puts(:stderr, "Usage: palace update <puff-id> <field> < content")
    IO.puts(:stderr, "Fields: #{Enum.join(@updatable_fields, ", ")}")
  end

  defp cmd_update([_id]) do
    cmd_update([])
  end

  defp cmd_update([id, field | _]) do
    cond do
      field not in @updatable_fields ->
        IO.puts(:stderr, "Unknown field: #{field}")
        IO.puts(:stderr, "Updatable fields: #{Enum.join(@updatable_fields, ", ")}")

      field == "id" ->
        IO.puts(:stderr, "Cannot update id (use a new puff instead)")

      true ->
        path = Path.join(Palace.puffs_dir(), "#{id}.puff")

        case Palace.Puff.parse(path) do
          {:ok, puff} ->
            content = IO.read(:stdio, :eof) |> String.trim()
            update_puff_field(puff, field, content, path)

          {:error, _} ->
            IO.puts(:stderr, "Puff not found: #{id}")
        end
    end
  end

  defp update_puff_field(puff, field, content, path) do
    updated = apply_field_update(puff, field, content)
    errors = update_validate(updated, field)

    if errors != [] do
      Enum.each(errors, &IO.puts(:stderr, "  error: #{&1}"))
      IO.puts(:stderr, "Update rejected.")
    else
      # Archive before overwriting
      if File.exists?(path) do
        history_dir = Path.join(Palace.puffs_dir(), "history")
        File.mkdir_p!(history_dir)
        version = next_history_version(history_dir, puff.id)
        history_path = Path.join(history_dir, "#{puff.id}.#{version}.puff")
        File.cp!(path, history_path)
        IO.puts("archived → history/#{puff.id}.#{version}.puff")
      end

      File.write!(path, Palace.Puff.to_string(updated))
      Palace.Trace.log_update(Palace.Puff.filename(puff), field)
      IO.puts("ok #{Palace.Puff.filename(puff)} [#{field}]")
    end
  end

  defp apply_field_update(puff, field, content) when field in @header_fields do
    case field do
      "subject" -> %{puff | subject: content}
      "parent" -> %{puff | parents: parse_csv(content)}
      "relates" -> %{puff | relates: parse_csv(content)}
      "pass" -> %{puff | pass: parse_int_or(content, puff.pass)}
      "model" -> %{puff | model: content}
      "concepts" -> %{puff | concepts: parse_csv(content)}
    end
  end

  defp apply_field_update(puff, "gap", content) do
    {conflicts, missing} = Palace.Puff.classify_gaps(content)
    %{puff | gap: content, conflicts: conflicts, missing: missing}
  end

  defp apply_field_update(puff, "notes", content) do
    %{puff | notes: content}
  end

  defp apply_field_update(puff, field, content) when field in @lens_fields do
    # Parse the lens content: text lines + @ attributions
    lines = String.split(content, "\n")

    {text_lines, sources} =
      Enum.reduce(lines, {[], []}, fn line, {text, srcs} ->
        trimmed = String.trim(line)

        if String.starts_with?(trimmed, "@ ") do
          src = String.trim_leading(trimmed, "@ ")
          {text, srcs ++ [src]}
        else
          {text ++ [String.trim(line)], srcs}
        end
      end)

    text = text_lines |> Enum.join("\n") |> String.trim()
    lens = %{text: text, sources: sources}
    %{puff | lenses: Map.put(puff.lenses, field, lens)}
  end

  defp update_validate(puff, field) when field in @lens_fields do
    lens = Map.get(puff.lenses, field)
    errors = []

    lines =
      lens.text |> String.split("\n") |> Enum.count(&(String.trim(&1) != ""))

    errors =
      if lines < @min_lines_per_lens do
        [
          "#{field}: only #{lines} lines (minimum #{@min_lines_per_lens}). " <>
            "Write a real summary or omit the lens entirely"
          | errors
        ]
      else
        errors
      end

    errors =
      if lens.sources == [] do
        ["#{field}: missing @ source attribution" | errors]
      else
        errors
      end

    invalid =
      Enum.filter(lens.sources, &(Palace.Puff.normalize_source_path(&1) == nil))

    if invalid != [] do
      ["#{field}: invalid @ source (not a file path): #{Enum.join(invalid, ", ")}" | errors]
    else
      errors
    end
  end

  defp update_validate(puff, "subject") do
    if puff.subject == "", do: ["subject cannot be empty"], else: []
  end

  defp update_validate(puff, "concepts") do
    if puff.concepts == [], do: ["concepts cannot be empty"], else: []
  end

  defp update_validate(_puff, _field), do: []

  defp parse_csv(str) do
    str |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end

  defp parse_int_or(str, default) do
    case Integer.parse(str) do
      {n, _} -> n
      :error -> default
    end
  end

  # -- dot --

  # -- which --

  defp cmd_which([]) do
    IO.puts(:stderr, "Usage: palace which <path>[:<line>]")
  end

  defp cmd_which([spec | _]) do
    {path, line} = parse_which_spec(spec)
    index = Palace.index()

    matches =
      index.puffs
      |> Enum.filter(fn puff ->
        Palace.Puff.all_sources(puff)
        |> Enum.any?(fn src -> source_covers?(src, path, line) end)
      end)
      |> Enum.sort_by(& &1.id)

    if matches == [] do
      IO.puts("(no puffs cover #{spec})")
    else
      Enum.each(matches, fn puff ->
        sources =
          Palace.Puff.all_sources(puff)
          |> Enum.filter(fn src -> source_covers?(src, path, line) end)
          |> Enum.join(", ")

        IO.puts("#{puff.id} — #{puff.subject}")
        IO.puts("  #{sources}")
      end)
    end
  end

  defp parse_which_spec(spec) do
    case Regex.run(~r/^(.+):(\d+)$/, spec) do
      [_, path, line] -> {path, String.to_integer(line)}
      _ -> {spec, nil}
    end
  end

  defp source_covers?(src, query_path, query_line) do
    # Extract path and optional range from source like "lib/foo.ex:10-50"
    {src_path, src_from, src_to} = parse_source_range(src)

    path_matches?(src_path, query_path) and line_in_range?(query_line, src_from, src_to)
  end

  defp parse_source_range(src) do
    case Regex.run(~r/^(.+):(\d+)-(\d+)/, src) do
      [_, path, from, to] ->
        {path, String.to_integer(from), String.to_integer(to)}

      _ ->
        # No range — covers entire file
        bare = src |> String.split(":") |> hd()
        {bare, nil, nil}
    end
  end

  defp path_matches?(src_path, query_path) do
    # Match if src_path ends with query_path (allows partial paths)
    src_path == query_path or String.ends_with?(src_path, "/" <> query_path)
  end

  defp line_in_range?(nil, _from, _to), do: true
  defp line_in_range?(_line, nil, nil), do: true
  defp line_in_range?(line, from, to), do: line >= from and line <= to

  # -- tree --

  defp cmd_tree(_args) do
    index = Palace.index()

    # Primary parent = first in list; puff appears under primary only
    primary = Map.new(index.puffs, fn puff -> {puff.id, List.first(puff.parents)} end)

    roots =
      index.puffs
      |> Enum.filter(&(&1.parents == []))
      |> Enum.sort_by(& &1.id)

    if roots == [] do
      IO.puts("(no puffs)")
    else
      Enum.each(roots, &print_tree_node(&1, index, primary, ""))
    end
  end

  defp print_tree_node(puff, index, primary, prefix) do
    # Only children whose primary parent is this puff
    children =
      Map.get(index.by_parent, puff.id, [])
      |> Enum.filter(fn child -> Map.get(primary, child.id) == puff.id end)

    n_children = length(children)
    child_hint = if n_children > 0, do: " (#{n_children})", else: ""
    lens_keys = puff.lenses |> Map.keys() |> Enum.sort() |> Enum.join(",")
    lens_hint = if lens_keys != "", do: " [#{lens_keys}]", else: ""
    gap_hint = if puff.conflicts > 0 or puff.missing > 0, do: " !", else: ""

    also =
      case Enum.drop(puff.parents, 1) do
        [] -> ""
        others -> " → also: #{Enum.join(others, ", ")}"
      end

    IO.puts("#{prefix}#{puff.id} — #{puff.subject}#{child_hint}#{lens_hint}#{gap_hint}#{also}")

    children
    |> Enum.sort_by(& &1.id)
    |> Enum.each(&print_tree_node(&1, index, primary, prefix <> "  "))
  end

  # -- dot --

  defp cmd_dot(_args) do
    index = Palace.index()

    child_counts =
      Enum.reduce(index.puffs, %{}, fn puff, acc ->
        Enum.reduce(puff.parents, acc, fn parent_id, inner ->
          Map.update(inner, parent_id, 1, &(&1 + 1))
        end)
      end)

    IO.puts("digraph palace {")
    IO.puts("  rankdir=LR;")
    IO.puts("  bgcolor=\"#1a1a2e\";")
    IO.puts("  node [shape=box, fontsize=10, style=filled, fontcolor=\"#e0e0e0\"];")
    IO.puts("  edge [color=\"#555555\"];")

    Enum.each(index.puffs, fn puff ->
      label = String.replace(puff.subject, "\"", "\\\"")
      lens_count = map_size(puff.lenses)

      fill = dot_node_color(puff.conflicts, puff.missing)
      penwidth = dot_lens_penwidth(lens_count)
      border_color = dot_pass_color(puff.pass)

      stats = dot_stats_label(puff)

      IO.puts(
        "  \"#{puff.id}\" [label=\"#{label}\\n#{stats}\", " <>
          "fillcolor=\"#{fill}\", color=\"#{border_color}\", penwidth=#{penwidth}];"
      )
    end)

    Enum.each(index.puffs, fn puff ->
      child_lenses = map_size(puff.lenses)

      Enum.each(puff.parents, fn parent_id ->
        parent_children = Map.get(child_counts, parent_id, 1)
        edge_width = dot_edge_penwidth(parent_children)
        parent_lenses = dot_lens_count_for(index, parent_id)
        style = if child_lenses < parent_lenses, do: "dashed", else: "solid"

        IO.puts(
          "  \"#{puff.id}\" -> \"#{parent_id}\" [penwidth=#{edge_width}, style=#{style}, color=\"#888888\"];"
        )
      end)
    end)

    IO.puts("}")
  end

  defp dot_stats_label(puff) do
    [
      "[#{puff.id}]",
      if(puff.conflicts > 0, do: "C:#{puff.conflicts}"),
      if(puff.missing > 0, do: "M:#{puff.missing}"),
      "L:#{map_size(puff.lenses)}",
      "P:#{puff.pass}",
      if(puff.model, do: puff.model)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp dot_node_color(conflicts, _missing) when conflicts >= 3, do: "#6b2020"
  defp dot_node_color(conflicts, _missing) when conflicts >= 1, do: "#5a2d2d"
  defp dot_node_color(0, missing) when missing >= 6, do: "#5a5a2d"
  defp dot_node_color(0, missing) when missing >= 3, do: "#3d5a2d"
  defp dot_node_color(0, missing) when missing >= 1, do: "#2d5a3d"
  defp dot_node_color(0, 0), do: "#2d4a2d"

  defp dot_lens_penwidth(1), do: 1.0
  defp dot_lens_penwidth(2), do: 2.0
  defp dot_lens_penwidth(_), do: 3.0

  defp dot_pass_color(1), do: "#666666"
  defp dot_pass_color(_), do: "#e0e0e0"

  defp dot_edge_penwidth(n) when n <= 2, do: 1.0
  defp dot_edge_penwidth(n) when n <= 5, do: 2.0
  defp dot_edge_penwidth(_), do: 3.0

  defp dot_lens_count_for(index, id) do
    case Map.get(index.by_id, id) do
      nil -> 0
      puff -> map_size(puff.lenses)
    end
  end

  # -- keep --

  @default_keeper_model "anthropic/claude-haiku-4-5"
  @default_idle_timeout 120

  defp cmd_keep(_args) do
    keeper_config = load_keeper_config()
    model = keeper_config[:model] || @default_keeper_model
    idle_timeout = keeper_config[:idle_timeout] || @default_idle_timeout

    IO.puts("keeper: model=#{model} idle_timeout=#{idle_timeout}s")

    keep_loop(model, idle_timeout)
  end

  defp keep_loop(model, idle_timeout) do
    timestamp = DateTime.utc_now() |> DateTime.to_iso8601()
    Palace.Trace.log_restart(model)
    IO.puts("\n--- keeper restart #{timestamp} ---")

    args = ["--agent", "keeper", "--model", model, "run", "."]
    IO.puts("running: opencode #{Enum.join(args, " ")}")

    # Inherit stdio directly — no pipe buffering, raw output to terminal
    {_, exit_code} =
      System.cmd("/usr/local/bin/opencode", args,
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    IO.puts("keeper exited with status #{exit_code}")
    Process.sleep(2_000)
    keep_loop(model, idle_timeout)
  end

  defp load_keeper_config do
    config_path = Path.join(Palace.palace_dir(), "config.yaml")

    case YamlElixir.read_from_file(config_path) do
      {:ok, data} ->
        keeper = data["keeper"] || %{}

        [
          model: keeper["model"],
          idle_timeout: keeper["idle_timeout"]
        ]

      _ ->
        []
    end
  end

  # -- init --

  defp cmd_init(_args) do
    palace_dir = Palace.palace_dir()

    if File.dir?(palace_dir) do
      IO.puts(:stderr, "already initialized")
    else
      config_content = """
      # Palace configuration
      # Globs are resolved relative to CWD (the project root)

      lenses:
        spec:
          - doc/**/*.md
        impl:
          - lib/**/*.ex
          - lib/**/*.exs
        contract:
          - priv/**/*.yaml
      """

      File.mkdir_p!(Path.join(palace_dir, "puffs"))
      File.mkdir_p!(Path.join(palace_dir, "log"))
      File.write!(Path.join(palace_dir, "config.yaml"), config_content)

      IO.puts("initialized .palace/")
    end
  end
end

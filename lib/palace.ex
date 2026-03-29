defmodule Palace do
  @moduledoc """
  Palace v4 — knowledge system over a codebase.

  Not a source of truth. A pointer to truth. The palace stores
  puffs — lossy, fallible summaries that point back to source
  files. Always doubt the palace. Follow the pointers.
  """

  defdelegate index(), to: Palace.Index, as: :build

  @doc """
  Lookup puffs matching the given terms.

  Options:
    - `:limit` — max puffs to return (default 10)
    - `:exclude` — MapSet of puff IDs to exclude from ancestor context

  Returns a result map with `:matches`, `:ancestors`, and `:total`.
  """
  @spec lookup(Palace.Index.t(), [String.t()], keyword()) :: Palace.Query.result()
  def lookup(index, terms, opts \\ []) do
    Palace.Query.lookup(index, terms, opts)
  end

  def palace_dir do
    find_palace_dir(File.cwd!())
  end

  defp find_palace_dir(dir) do
    candidate = Path.join(dir, ".palace")

    cond do
      File.dir?(candidate) ->
        candidate

      dir == "/" ->
        # Fallback to cwd if no .palace found
        Path.join(File.cwd!(), ".palace")

      true ->
        find_palace_dir(Path.dirname(dir))
    end
  end

  def puffs_dir, do: Path.join(palace_dir(), "puffs")
  def log_dir, do: Path.join(palace_dir(), "log")

  @doc """
  Format a lookup result with context (ancestors) then matches.

  Ancestors are rendered in full detail (all lenses, gaps, notes).
  Matches are rendered in compact mode (one-liner per lens).
  """
  @spec format_result(Palace.Query.result()) :: String.t()
  def format_result(%{ancestors: ancestors, matches: matches, related: related, scores: scores}) do
    context_block =
      case ancestors do
        [] ->
          ""

        _ ->
          header = "--- context ---\n\n"
          bodies = Enum.map_join(ancestors, "\n\n", &full_puff/1)
          header <> bodies <> "\n\n"
      end

    matches_block =
      case matches do
        [] ->
          ""

        _ ->
          header = "--- results ---\n\n"
          bodies = Enum.map_join(matches, "\n\n", &compact_puff(&1, scores[&1.id]))
          header <> bodies
      end

    related_block =
      case related do
        [] ->
          ""

        _ ->
          header = "\n\n--- related ---\n\n"
          bodies = Enum.map_join(related, "\n\n", &compact_puff/1)
          header <> bodies
      end

    (context_block <> matches_block <> related_block)
    |> String.trim()
  end

  @doc """
  Format puffs in compact mode (for lookup results without session).
  Shows subject, ancestry, lenses as one-liners, gap, and id for follow-up.
  Accepts a result map (with scores) or a bare puff list.
  """
  @spec format_compact(Palace.Query.result() | [Palace.Puff.t()]) :: String.t()
  def format_compact(%{matches: matches, scores: scores}) do
    matches
    |> Enum.map_join("\n\n", &compact_puff(&1, scores[&1.id]))
  end

  def format_compact(puffs) when is_list(puffs) do
    puffs
    |> Enum.map_join("\n\n", &compact_puff/1)
  end

  @doc """
  Format a single puff in full detail (for `palace read`).
  """
  @spec format_full(Palace.Puff.t()) :: String.t()
  def format_full(puff), do: full_puff(puff)

  # -- compact: one-liner per lens, gap shown, full text omitted --

  defp compact_puff(puff, score \\ nil) do
    lens_lines =
      Palace.Puff.known_lenses()
      |> Enum.map(fn name -> {name, Map.get(puff.lenses, name)} end)
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Enum.map(fn {name, lens} ->
        first_line = lens.text |> String.split("\n") |> hd() |> String.trim()

        truncated =
          if String.length(first_line) > 120,
            do: String.slice(first_line, 0, 117) <> "...",
            else: first_line

        "  #{String.upcase(name)}: #{truncated}"
      end)
      |> Enum.join("\n")

    sources =
      Palace.Puff.all_sources(puff)
      |> Enum.uniq()
      |> case do
        [] -> ""
        srcs -> "\n" <> Enum.map_join(srcs, "\n", &("    @ " <> &1))
      end

    gap_line =
      case puff.gap do
        nil ->
          ""

        gap ->
          first = gap |> String.split("\n") |> hd() |> String.trim()
          lines = gap |> String.split("\n") |> length()
          suffix = if lines > 1, do: " (+#{lines - 1} more)", else: ""
          "\n  GAP: #{first}#{suffix}"
      end

    parent_line = parents_line(puff.parents)
    relates_line = relates_line(puff.relates)
    score_tag = if score, do: " s:#{score}", else: ""

    """
    === #{puff.subject} ===
    #{parent_line}#{relates_line}#{lens_lines}#{sources}#{gap_line}
      [id: #{puff.id}#{score_tag}]\
    """
    |> String.trim()
  end

  # -- full: everything, for `palace read <id>` and context blocks --

  defp full_puff(puff) do
    lens_sections =
      Palace.Puff.known_lenses()
      |> Enum.map(fn name -> {name, Map.get(puff.lenses, name)} end)
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Enum.map(fn {name, lens} ->
        sources = Enum.map_join(lens.sources, "\n    ", &("@ " <> &1))
        "  [#{String.upcase(name)}]\n  #{lens.text}\n    #{sources}"
      end)
      |> Enum.join("\n\n")

    gap_section =
      case puff.gap do
        nil -> ""
        gap -> "\n\n  [GAP]\n  #{gap}"
      end

    notes_section =
      case puff.notes do
        nil -> ""
        notes -> "\n\n  [NOTES]\n  #{notes}"
      end

    concepts = Enum.join(puff.concepts, ", ")
    parent_line = parents_line(puff.parents)
    relates_line = relates_line(puff.relates)

    model_part = if puff.model, do: ", model: #{puff.model}", else: ""

    """
    === #{puff.subject} ===
    #{parent_line}#{relates_line}  id: #{puff.id}, pass: #{puff.pass}#{model_part}
      concepts: #{concepts}

    #{lens_sections}#{gap_section}#{notes_section}\
    """
    |> String.trim()
  end

  defp parents_line([]), do: ""
  defp parents_line(parents), do: "  parent: #{Enum.join(parents, ", ")}\n"

  defp relates_line([]), do: ""
  defp relates_line(relates), do: "  relates: #{Enum.join(relates, ", ")}\n"
end

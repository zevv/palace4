defmodule Palace.Query do
  @moduledoc """
  Query engine over the palace puff index.

  Matches terms against concepts, subject, lenses, and sources.
  Sorts by relevance score, broad-to-narrow tiebreaker.
  Resolves parent ancestry for context serving.
  """

  @type result :: %{
          matches: [Palace.Puff.t()],
          ancestors: [Palace.Puff.t()],
          related: [Palace.Puff.t()],
          scores: %{String.t() => non_neg_integer()},
          total: non_neg_integer(),
          limited: boolean()
        }

  @default_limit 10

  @doc """
  Lookup puffs matching the given terms.

  Options:
    - `:limit` — max puffs to return (default 10)
    - `:exclude` — MapSet of puff IDs to exclude from ancestor context

  Returns a map with:
    - `matches` — the matched puffs (scored, limited)
    - `ancestors` — full ancestor puffs not in exclude set, outermost first
    - `total` — total matching puffs before limit
  """
  @spec lookup(Palace.Index.t(), [String.t()], keyword()) :: result()
  def lookup(index, terms, opts \\ []) do
    limit = Keyword.get(opts, :limit, @default_limit)
    exclude = Keyword.get(opts, :exclude, MapSet.new())
    terms = Enum.map(terms, &String.downcase/1)

    scored =
      index.puffs
      |> Enum.map(fn puff ->
        base = score(puff, terms)
        parent_boost = if Map.has_key?(index.by_parent, puff.id), do: 5, else: 0
        {puff, base + parent_boost}
      end)
      |> Enum.filter(fn {_puff, score} -> score >= 3 end)
      |> Enum.sort_by(fn {puff, score} -> {-score, resolution_rank(puff)} end)

    total = length(scored)

    limited = total > limit
    taken = Enum.take(scored, limit)
    scores = Map.new(taken, fn {puff, s} -> {puff.id, s} end)
    matches = Enum.map(taken, fn {puff, _score} -> puff end)

    # Collect all ancestors of all matched puffs, deduplicated,
    # outermost first, excluding only already-served IDs from prior lookups.
    ancestors =
      collect_ancestors(matches, index, exclude)

    # Matches that are also ancestors get promoted to the context block.
    # Remove them from matches to avoid duplication.
    ancestor_ids = MapSet.new(ancestors, & &1.id)
    matches = Enum.reject(matches, &MapSet.member?(ancestor_ids, &1.id))

    # Collect related puffs for all matches.
    # For each match: gather its declared relates targets + any puffs that declare
    # a relation TO it (reverse lookup). Deduplicate. Exclude anything already
    # in matches or ancestors (no duplication across blocks).
    all_served_ids = MapSet.new(Enum.map(matches, & &1.id) ++ Enum.map(ancestors, & &1.id))

    related =
      collect_related(matches, index, all_served_ids)

    %{
      matches: matches,
      ancestors: ancestors,
      related: related,
      scores: scores,
      total: total,
      limited: limited
    }
  end

  @doc """
  All puff IDs that would be served by a lookup result (ancestors + matches + related).
  """
  @spec served_ids(result()) :: [String.t()]
  def served_ids(%{matches: matches, ancestors: ancestors, related: related}) do
    Enum.map(ancestors, & &1.id) ++ Enum.map(matches, & &1.id) ++ Enum.map(related, & &1.id)
  end

  # -- ancestry collection --

  # Collect all ancestor puffs for a list of matched puffs.
  # Returns deduplicated list, outermost (broadest) first.
  defp collect_ancestors(matches, index, exclude) do
    # Walk all ancestor chains, collecting puffs in order
    {ancestors, _seen} =
      Enum.reduce(matches, {[], exclude}, fn puff, {acc, seen} ->
        {chain, new_seen} = walk_ancestor_chain(puff, index, seen)
        {acc ++ chain, new_seen}
      end)

    # Deduplicate preserving order (first occurrence wins)
    ancestors
    |> Enum.uniq_by(& &1.id)
  end

  # Walk from a puff up through its parents, returning ancestor puffs
  # outermost first. Skips already-seen IDs.
  defp walk_ancestor_chain(puff, index, seen) do
    puff.parents
    |> Enum.reduce({[], seen}, fn parent_id, {acc, seen_acc} ->
      walk_up(parent_id, index, seen_acc, acc)
    end)
  end

  defp walk_up(id, index, seen, acc) do
    case Map.get(index.by_id, id) do
      nil ->
        {acc, seen}

      puff ->
        if MapSet.member?(seen, puff.id) do
          {acc, seen}
        else
          seen = MapSet.put(seen, puff.id)

          # Recurse to grandparents first (outermost first)
          {parent_acc, seen} =
            puff.parents
            |> Enum.reduce({acc, seen}, fn pid, {a, s} -> walk_up(pid, index, s, a) end)

          # Then append this puff
          {parent_acc ++ [puff], seen}
        end
    end
  end

  # -- related collection --

  # Collect related puffs for a list of matched puffs.
  # Bidirectional: follows declared relates AND reverse index.
  # Returns deduplicated list, excludes anything in `exclude_ids`.
  @max_related 5

  defp collect_related(matches, index, exclude_ids) do
    Enum.flat_map(matches, fn puff ->
      # Forward: puffs this match declares as related
      forward =
        puff.relates
        |> Enum.map(&Map.get(index.by_id, &1))
        |> Enum.reject(&is_nil/1)

      # Reverse: puffs that declare a relation to this match
      reverse = Map.get(index.by_related, puff.id, [])

      forward ++ reverse
    end)
    |> Enum.uniq_by(& &1.id)
    |> Enum.reject(&MapSet.member?(exclude_ids, &1.id))
    |> Enum.take(@max_related)
  end

  # -- scoring --

  # Broad puffs (no line ranges in any source) sort before narrow at equal score.
  defp resolution_rank(puff) do
    sources = Palace.Puff.all_sources(puff)

    if Enum.any?(sources, &String.contains?(&1, ":")) do
      1
    else
      0
    end
  end

  defp score(puff, terms) do
    Enum.reduce(terms, 0, fn term, acc ->
      concept_score = concept_match(puff.concepts, term)
      subject_score = if word_match?(puff.subject, term), do: 3, else: 0
      id_score = if word_match?(puff.id, term), do: 5, else: 0
      source_score = source_path_match(Palace.Puff.all_sources(puff), term)
      text_score = if word_match?(Palace.Puff.all_text(puff), term), do: 1, else: 0

      acc + concept_score + subject_score + id_score + source_score + text_score
    end)
  end

  defp concept_match(concepts, term) do
    Enum.reduce(concepts, 0, fn concept, acc ->
      c = String.downcase(concept)

      cond do
        c == term -> acc + 10
        # concept is multi-word and one segment starts with term
        concept_segment_match?(c, term) -> acc + 5
        # term is multi-word and one segment starts with concept
        concept_segment_match?(term, c) -> acc + 3
        true -> acc
      end
    end)
  end

  # Check if any hyphen/space/underscore-delimited segment of `haystack`
  # starts with `needle`.
  defp concept_segment_match?(haystack, needle) do
    haystack
    |> String.split(~r/[\s\-_]+/, trim: true)
    |> Enum.any?(&String.starts_with?(&1, needle))
  end

  defp source_path_match(sources, term) do
    if Enum.any?(sources, fn src ->
         path = src |> String.split(":") |> hd()
         segments = String.split(path, ~r"[/.]")
         Enum.any?(segments, &String.starts_with?(String.downcase(&1), term))
       end) do
      6
    else
      0
    end
  end

  # Checks if any word in `text` starts with `term`.
  # Words are split on whitespace, hyphens, underscores, slashes, dots,
  # commas, colons, semicolons, parens, brackets.
  defp word_match?(text, term) do
    text
    |> String.downcase()
    |> String.split(~r/[\s\-_\/\.,:;()\[\]]+/, trim: true)
    |> Enum.any?(&String.starts_with?(&1, term))
  end
end

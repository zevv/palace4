defmodule Palace.Query.RelatedTest do
  use ExUnit.Case, async: true

  alias Palace.{Index, Puff, Query}

  defp make_puff(id, opts \\ []) do
    %Puff{
      id: id,
      subject: Keyword.get(opts, :subject, "Subject for #{id}"),
      parents: Keyword.get(opts, :parents, []),
      relates: Keyword.get(opts, :relates, []),
      pass: Keyword.get(opts, :pass, 1),
      concepts: Keyword.get(opts, :concepts, []),
      lenses: Keyword.get(opts, :lenses, %{}),
      gap: Keyword.get(opts, :gap, nil),
      conflicts: 0,
      missing: 0,
      notes: nil,
      context: []
    }
  end

  defp build_index(puffs) do
    %Index{
      puffs: puffs,
      by_id: Map.new(puffs, &{&1.id, &1}),
      by_concept: %{},
      by_source: %{},
      by_parent: %{},
      by_related:
        Enum.reduce(puffs, %{}, fn puff, acc ->
          Enum.reduce(puff.relates, acc, fn rel_id, inner ->
            Map.update(inner, rel_id, [puff], &[puff | &1])
          end)
        end)
    }
  end

  describe "forward relates" do
    test "match's declared relates targets appear in related block" do
      target = make_puff("target", concepts: ["unique_target"], relates: ["other"])
      other = make_puff("other", concepts: ["unique_other"])
      index = build_index([target, other])

      result = Query.lookup(index, ["unique_target"])

      assert [%{id: "target"}] = result.matches
      related_ids = Enum.map(result.related, & &1.id)
      assert "other" in related_ids
    end
  end

  describe "reverse relates" do
    test "puffs that declare a relation to the match appear in related block" do
      target = make_puff("target", concepts: ["unique_target"])
      referrer = make_puff("referrer", concepts: ["unique_referrer"], relates: ["target"])
      index = build_index([target, referrer])

      result = Query.lookup(index, ["unique_target"])

      assert [%{id: "target"}] = result.matches
      related_ids = Enum.map(result.related, & &1.id)
      assert "referrer" in related_ids
    end
  end

  describe "bidirectional" do
    test "relation declared on one side surfaces both directions" do
      a = make_puff("puff-a", concepts: ["unique_a"], relates: ["puff-b"])
      b = make_puff("puff-b", concepts: ["unique_b"])
      index = build_index([a, b])

      # Query for A: B should appear as related (forward)
      result_a = Query.lookup(index, ["unique_a"])
      assert [%{id: "puff-a"}] = result_a.matches
      assert Enum.any?(result_a.related, &(&1.id == "puff-b"))

      # Query for B: A should appear as related (reverse)
      result_b = Query.lookup(index, ["unique_b"])
      assert [%{id: "puff-b"}] = result_b.matches
      assert Enum.any?(result_b.related, &(&1.id == "puff-a"))
    end
  end

  describe "deduplication" do
    test "related puffs that are already in matches are excluded" do
      a = make_puff("puff-a", concepts: ["shared"], relates: ["puff-b"])
      b = make_puff("puff-b", concepts: ["shared"])
      index = build_index([a, b])

      # Both match "shared", so B is in matches. B should NOT also appear in related.
      result = Query.lookup(index, ["shared"])
      match_ids = Enum.map(result.matches, & &1.id)
      related_ids = Enum.map(result.related, & &1.id)

      # Both should be in matches (or ancestors), not duplicated in related
      refute "puff-b" in related_ids or ("puff-b" in match_ids and "puff-b" in related_ids)
    end

    test "related puffs that are already in ancestors are excluded" do
      root = make_puff("root", concepts: ["unique_root"])
      child = make_puff("child", parents: ["root"], concepts: ["unique_child"], relates: ["root"])
      index = build_index([root, child])

      result = Query.lookup(index, ["unique_child"])

      # root is an ancestor of child, so it's in the ancestors block
      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert "root" in ancestor_ids

      # root should NOT also appear in related
      related_ids = Enum.map(result.related, & &1.id)
      refute "root" in related_ids
    end
  end

  describe "missing relates target" do
    test "nonexistent relates target is silently skipped" do
      puff = make_puff("lonely", concepts: ["unique_lonely"], relates: ["nonexistent"])
      index = build_index([puff])

      result = Query.lookup(index, ["unique_lonely"])

      assert [%{id: "lonely"}] = result.matches
      assert result.related == []
    end
  end

  describe "no relates" do
    test "puff with no relates has empty related block" do
      puff = make_puff("plain", concepts: ["unique_plain"])
      index = build_index([puff])

      result = Query.lookup(index, ["unique_plain"])

      assert [%{id: "plain"}] = result.matches
      assert result.related == []
    end
  end
end

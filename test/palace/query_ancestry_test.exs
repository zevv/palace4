defmodule Palace.Query.AncestryTest do
  use ExUnit.Case, async: true

  alias Palace.Query

  defp make_puff(id, opts \\ []) do
    %Palace.Puff{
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
    %Palace.Index{
      puffs: puffs,
      by_id: Map.new(puffs, &{&1.id, &1}),
      by_concept: %{},
      by_source: %{},
      by_parent: %{},
      by_related: %{}
    }
  end

  describe "single parent chain" do
    test "ancestors are outermost first, matches contain only the leaf" do
      root = make_puff("root", concepts: ["unique_root"])
      domain = make_puff("domain", parents: ["root"], concepts: ["unique_domain"])
      leaf = make_puff("leaf", parents: ["domain"], concepts: ["unique_leaf"])
      index = build_index([root, domain, leaf])

      result = Query.lookup(index, ["unique_leaf"])

      assert [%{id: "leaf"}] = result.matches
      assert [%{id: "root"}, %{id: "domain"}] = result.ancestors
    end
  end

  describe "multi-parent" do
    test "ancestors contain both parents" do
      a = make_puff("A", concepts: ["unique_a"])
      b = make_puff("B", concepts: ["unique_b"])
      c = make_puff("C", parents: ["A", "B"], concepts: ["unique_c"])
      index = build_index([a, b, c])

      result = Query.lookup(index, ["unique_c"])

      assert [%{id: "C"}] = result.matches
      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert "A" in ancestor_ids
      assert "B" in ancestor_ids
    end
  end

  describe "diamond dedup" do
    test "shared ancestor appears exactly once" do
      root = make_puff("root", concepts: ["unique_root"])
      a = make_puff("A", parents: ["root"], concepts: ["unique_a"])
      b = make_puff("B", parents: ["root"], concepts: ["unique_b"])
      c = make_puff("C", parents: ["A", "B"], concepts: ["unique_c"])
      index = build_index([root, a, b, c])

      result = Query.lookup(index, ["unique_c"])

      assert [%{id: "C"}] = result.matches
      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert Enum.count(ancestor_ids, &(&1 == "root")) == 1
    end
  end

  describe "ancestor promotion" do
    test "matches that are ancestors get promoted out of matches into ancestors" do
      root = make_puff("root", parents: [], concepts: ["shared"])
      domain = make_puff("domain", parents: ["root"], concepts: ["shared"])
      leaf = make_puff("leaf", parents: ["domain"], concepts: ["shared"])
      index = build_index([root, domain, leaf])

      result = Query.lookup(index, ["shared"])

      match_ids = Enum.map(result.matches, & &1.id)
      ancestor_ids = Enum.map(result.ancestors, & &1.id)

      # root and domain are ancestors of leaf, so promoted
      assert "root" in ancestor_ids
      assert "domain" in ancestor_ids

      # leaf remains in matches
      assert "leaf" in match_ids

      # promoted puffs must NOT also appear in matches
      refute "root" in match_ids
      refute "domain" in match_ids
    end
  end

  describe "cycle protection" do
    test "mutual parent cycle does not infinite loop" do
      a = make_puff("A", parents: ["B"], concepts: ["unique_cycle_a"])
      b = make_puff("B", parents: ["A"], concepts: ["unique_cycle_b"])
      index = build_index([a, b])

      # Must terminate (no infinite loop). A matches the query.
      # B is A's parent, so B is an ancestor. B's parent is A, but
      # A is already seen during the walk, so recursion stops.
      # A gets promoted out of matches into ancestors (it's an ancestor
      # of itself via the cycle B→A).
      result = Query.lookup(index, ["unique_cycle_a"])

      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert "B" in ancestor_ids
      assert "A" in ancestor_ids
      assert result.matches == []
      assert result.total == 1
    end
  end

  describe "missing parent" do
    test "nonexistent parent is silently skipped" do
      orphan = make_puff("orphan", parents: ["nonexistent"], concepts: ["unique_orphan"])
      index = build_index([orphan])

      result = Query.lookup(index, ["unique_orphan"])

      assert [%{id: "orphan"}] = result.matches
      assert result.ancestors == []
    end
  end

  describe "exclude set" do
    test "excluded ancestor IDs are omitted from ancestors" do
      root = make_puff("root", concepts: ["unique_root"])
      domain = make_puff("domain", parents: ["root"], concepts: ["unique_domain"])
      leaf = make_puff("leaf", parents: ["domain"], concepts: ["unique_leaf"])
      index = build_index([root, domain, leaf])

      result = Query.lookup(index, ["unique_leaf"], exclude: MapSet.new(["root"]))

      assert [%{id: "leaf"}] = result.matches
      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert ancestor_ids == ["domain"]
    end
  end

  describe "no ancestors for root puffs" do
    test "puff with no parents has empty ancestors" do
      root = make_puff("root", concepts: ["unique_root"])
      index = build_index([root])

      result = Query.lookup(index, ["unique_root"])

      assert [%{id: "root"}] = result.matches
      assert result.ancestors == []
    end
  end

  describe "multiple matches share ancestors" do
    test "shared ancestors are deduplicated across matches" do
      root = make_puff("root", concepts: ["unique_root"])
      domain = make_puff("domain", parents: ["root"], concepts: ["unique_domain"])
      leaf_a = make_puff("leaf_a", parents: ["domain"], concepts: ["shared_leaf"])
      leaf_b = make_puff("leaf_b", parents: ["domain"], concepts: ["shared_leaf"])
      index = build_index([root, domain, leaf_a, leaf_b])

      result = Query.lookup(index, ["shared_leaf"])

      match_ids = Enum.map(result.matches, & &1.id)
      assert "leaf_a" in match_ids
      assert "leaf_b" in match_ids

      ancestor_ids = Enum.map(result.ancestors, & &1.id)
      assert ancestor_ids == ["root", "domain"]
    end
  end
end

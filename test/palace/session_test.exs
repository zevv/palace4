defmodule Palace.SessionTest do
  use ExUnit.Case, async: true

  alias Palace.{Index, Puff, Query, Trace}

  setup do
    prefix = :crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)
    session_id = "test-#{prefix}"

    on_exit(fn ->
      path = Path.join(Palace.log_dir(), "session-#{session_id}.ids")
      File.rm(path)
    end)

    %{session_id: session_id}
  end

  defp make_puff(id, opts \\ []) do
    %Puff{
      id: id,
      subject: Keyword.get(opts, :subject, "Subject for #{id}"),
      parents: Keyword.get(opts, :parents, []),
      relates: Keyword.get(opts, :relates, []),
      pass: Keyword.get(opts, :pass, 1),
      concepts: Keyword.get(opts, :concepts, []),
      lenses: Keyword.get(opts, :lenses, %{}),
      gap: nil,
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
      by_related: %{}
    }
  end

  describe "load_session/1" do
    test "nonexistent session returns empty MapSet" do
      assert Trace.load_session("nonexistent-xyz") == MapSet.new()
    end
  end

  describe "record_served/2" do
    test "record and reload returns stored IDs", %{session_id: sid} do
      :ok = Trace.record_served(sid, ["puff-a", "puff-b"])

      loaded = Trace.load_session(sid)
      assert MapSet.equal?(loaded, MapSet.new(["puff-a", "puff-b"]))
    end

    test "append accumulates across calls", %{session_id: sid} do
      :ok = Trace.record_served(sid, ["a"])
      :ok = Trace.record_served(sid, ["b", "c"])

      loaded = Trace.load_session(sid)
      assert MapSet.equal?(loaded, MapSet.new(["a", "b", "c"]))
    end

    test "empty list is no-op, file not created", %{session_id: sid} do
      assert :ok = Trace.record_served(sid, [])

      path = Path.join(Palace.log_dir(), "session-#{sid}.ids")
      refute File.exists?(path)

      assert Trace.load_session(sid) == MapSet.new()
    end
  end

  describe "served_ids/1" do
    test "extracts IDs from ancestors then matches then related" do
      ancestor = make_puff("anc-1")
      match_a = make_puff("match-a")
      match_b = make_puff("match-b")
      related = make_puff("rel-1")

      result = %{ancestors: [ancestor], matches: [match_a, match_b], related: [related], total: 2}
      ids = Query.served_ids(result)

      assert ids == ["anc-1", "match-a", "match-b", "rel-1"]
    end
  end

  describe "session dedup in lookup" do
    test "exclude filters out already-served ancestors" do
      root = make_puff("root", concepts: ["project"])
      domain = make_puff("domain", parents: ["root"], concepts: ["domain"])
      leaf = make_puff("leaf", parents: ["domain"], concepts: ["leaf", "target"])

      index = build_index([root, domain, leaf])

      # First lookup — no exclusions
      result1 = Query.lookup(index, ["target"], exclude: MapSet.new())

      ancestor_ids_1 = Enum.map(result1.ancestors, & &1.id)
      assert "root" in ancestor_ids_1
      assert "domain" in ancestor_ids_1

      # Build exclude set from first lookup
      served = MapSet.new(Query.served_ids(result1))

      # Second lookup — previously served ancestors excluded
      result2 = Query.lookup(index, ["target"], exclude: served)

      ancestor_ids_2 = Enum.map(result2.ancestors, & &1.id)
      refute "root" in ancestor_ids_2
      refute "domain" in ancestor_ids_2
    end
  end
end

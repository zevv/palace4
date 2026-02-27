defmodule Palace.QueryScoringTest do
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
      by_related: %{}
    }
  end

  describe "concept scoring" do
    test "exact concept match scores higher than substring match" do
      a = make_puff("puff-a", concepts: ["session"])
      b = make_puff("puff-b", concepts: ["session-lifecycle"])
      index = build_index([a, b])

      %{matches: matches} = Query.lookup(index, ["session"])

      ids = Enum.map(matches, & &1.id)
      assert "puff-a" in ids
      assert "puff-b" in ids

      a_pos = Enum.find_index(ids, &(&1 == "puff-a"))
      b_pos = Enum.find_index(ids, &(&1 == "puff-b"))
      assert a_pos < b_pos
    end

    test "case insensitive concept matching" do
      puff = make_puff("dut-puff", concepts: ["DUT"])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["dut"])
      assert [%Puff{id: "dut-puff"}] = matches
    end
  end

  describe "id scoring" do
    test "id containing term matches" do
      puff = make_puff("chronicle-domain", concepts: [])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["chronicle"])
      assert [%Puff{id: "chronicle-domain"}] = matches
    end
  end

  describe "subject scoring" do
    test "subject containing term matches" do
      puff = make_puff("session-lc", subject: "Session lifecycle state machine", concepts: [])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["lifecycle"])
      assert [%Puff{id: "session-lc"}] = matches
    end
  end

  describe "text body scoring" do
    test "lens text containing term adds to score" do
      puff =
        make_puff("ecto-puff",
          concepts: ["ecto"],
          lenses: %{
            "impl" => %{text: "Uses Ecto changeset for validation", sources: []}
          }
        )

      index = build_index([puff])

      # "ecto" matches concept (10) + body text (1) = 11, qualifies
      %{matches: matches} = Query.lookup(index, ["ecto"])
      assert [%Puff{id: "ecto-puff"}] = matches
    end
  end

  describe "multi-term scoring" do
    test "multiple matching terms score additively" do
      both = make_puff("both", concepts: ["session", "lifecycle"])
      one = make_puff("one", concepts: ["session"])
      index = build_index([both, one])

      %{matches: matches} = Query.lookup(index, ["session", "lifecycle"])

      ids = Enum.map(matches, & &1.id)
      assert hd(ids) == "both"
    end
  end

  describe "filtering" do
    test "zero-score puffs are excluded" do
      matching = make_puff("match", concepts: ["session"])
      irrelevant = make_puff("nope", concepts: ["unrelated"])
      index = build_index([matching, irrelevant])

      %{matches: matches} = Query.lookup(index, ["session"])

      ids = Enum.map(matches, & &1.id)
      assert "match" in ids
      refute "nope" in ids
    end
  end

  describe "limit" do
    test "limit restricts returned matches, total reflects all" do
      puffs =
        for i <- 1..5 do
          make_puff("p#{i}", concepts: ["common"])
        end

      index = build_index(puffs)

      %{matches: matches, total: total} = Query.lookup(index, ["common"], limit: 2)

      assert length(matches) == 2
      assert total == 5
    end
  end

  describe "resolution tiebreaker" do
    test "broad puff sorts before narrow puff at equal score" do
      broad =
        make_puff("broad",
          concepts: ["foo"],
          lenses: %{"impl" => %{text: "broad impl", sources: ["lib/foo.ex"]}}
        )

      narrow =
        make_puff("narrow",
          concepts: ["foo"],
          lenses: %{"impl" => %{text: "narrow impl", sources: ["lib/foo.ex:10-20"]}}
        )

      # Put narrow first in puffs list to prove sorting overrides insertion order
      index = build_index([narrow, broad])

      %{matches: matches} = Query.lookup(index, ["foo"])

      ids = Enum.map(matches, & &1.id)
      broad_pos = Enum.find_index(ids, &(&1 == "broad"))
      narrow_pos = Enum.find_index(ids, &(&1 == "narrow"))
      assert broad_pos < narrow_pos
    end
  end

  describe "source path scoring" do
    test "source path segment containing term matches" do
      puff =
        make_puff("session-impl",
          concepts: [],
          lenses: %{
            "impl" => %{
              text: "Schema with status enum",
              sources: ["lib/juice_hub/sessions/session.ex:12-65"]
            }
          }
        )

      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["sessions"])
      assert [%Puff{id: "session-impl"}] = matches
    end
  end

  describe "word boundary matching" do
    test "term does not match as substring of longer word in subject" do
      puff = make_puff("perf-puff", subject: "System performance analysis", concepts: [])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["form"])
      assert matches == []
    end

    test "term matches as word prefix in subject" do
      puff = make_puff("session-puff", subject: "Session lifecycle management", concepts: [])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["session"])
      assert [%Puff{id: "session-puff"}] = matches
    end

    test "term does not match substring in concept" do
      puff = make_puff("transform-puff", concepts: ["data transformation"])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["form"])
      assert matches == []
    end

    test "term matches hyphenated concept segment" do
      puff = make_puff("lc-puff", concepts: ["session-lifecycle"])
      index = build_index([puff])

      %{matches: matches} = Query.lookup(index, ["session"])
      assert [%Puff{id: "lc-puff"}] = matches
    end

    test "body text hit alone does not qualify (below threshold)" do
      puff =
        make_puff("weak-puff",
          concepts: ["unrelated"],
          lenses: %{"impl" => %{text: "mentions session in passing", sources: ["lib/foo.ex"]}}
        )

      index = build_index([puff])

      # "session" matches in body text (1 point) but threshold is 3
      %{matches: matches} = Query.lookup(index, ["session"])
      assert matches == []
    end
  end
end

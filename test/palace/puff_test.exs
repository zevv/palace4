defmodule Palace.PuffTest do
  use ExUnit.Case, async: true

  alias Palace.Puff

  describe "basic parsing" do
    test "parses a complete puff with all sections" do
      puff_str = """
      id: session-lifecycle
      subject: Session lifecycle state machine
      parent: session-domain
      pass: 2
      concepts: session, lifecycle, state machine

      spec:
        Three states: active, paused, ended.
        Transitions are guarded by role checks.
        @ doc/design/session.md:15-80

      impl:
        Session schema has status enum [:active, :paused, :ended].
        GenServer handles state transitions.
        @ lib/juice_hub/sessions/session.ex:12-65

      contract:
        system.enums.session_status: [active, paused, ended].
        @ priv/contract/contract.yaml

      gap:
        - CONFLICT :crashed exists in impl but not in spec
        - MISSING pause timeout not implemented

      notes:
        The lifecycle might need a :crashed state eventually.
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.id == "session-lifecycle"
      assert puff.subject == "Session lifecycle state machine"
      assert puff.parents == ["session-domain"]
      assert puff.pass == 2
      assert puff.concepts == ["session", "lifecycle", "state machine"]
      assert puff.path == nil

      assert Map.has_key?(puff.lenses, "spec")
      assert Map.has_key?(puff.lenses, "impl")
      assert Map.has_key?(puff.lenses, "contract")

      assert puff.lenses["spec"].sources == ["doc/design/session.md:15-80"]
      assert puff.lenses["impl"].sources == ["lib/juice_hub/sessions/session.ex:12-65"]
      assert puff.lenses["contract"].sources == ["priv/contract/contract.yaml"]

      assert puff.lenses["spec"].text =~ "Three states"
      assert puff.lenses["impl"].text =~ "GenServer handles"
      assert puff.lenses["contract"].text =~ "session_status"

      assert puff.conflicts == 1
      assert puff.missing == 1
      assert puff.gap =~ "CONFLICT"
      assert puff.notes =~ "crashed state"
    end
  end

  describe "roundtrip" do
    test "parse → to_string → parse produces equal structs" do
      puff_str = """
      id: roundtrip-test
      subject: Roundtrip test puff
      parent: test-domain
      pass: 1
      concepts: roundtrip, parsing

      spec:
        Spec content line one.
        Spec content line two.
        @ doc/design/test.md:1-50

      impl:
        Impl content line one.
        Impl content line two.
        @ lib/test.ex:1-30
      """

      assert {:ok, puff1} = Puff.parse_string(puff_str)
      serialized = Puff.to_string(puff1)
      assert {:ok, puff2} = Puff.parse_string(serialized)

      assert puff1.id == puff2.id
      assert puff1.subject == puff2.subject
      assert puff1.parents == puff2.parents
      assert puff1.pass == puff2.pass
      assert puff1.concepts == puff2.concepts
      assert puff1.lenses == puff2.lenses
      assert puff1.gap == puff2.gap
      assert puff1.notes == puff2.notes
      assert puff1.conflicts == puff2.conflicts
      assert puff1.missing == puff2.missing
    end
  end

  describe "multi-parent parsing" do
    test "comma-separated parents parse into list" do
      puff_str = """
      id: multi-parent
      subject: Multi parent test
      parent: session-domain, audit-domain
      pass: 1
      concepts: parents

      spec:
        Some spec content here.
        @ doc/test.md:1-10
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.parents == ["session-domain", "audit-domain"]
    end
  end

  describe "relates parsing" do
    test "comma-separated relates parse into list" do
      puff_str = """
      id: relates-test
      subject: Relates test
      parent: some-domain
      relates: session-show-live-view, audit-index-live-view
      pass: 1
      concepts: relates

      spec:
        Some spec content here.
        Another line of content.
        And a third line.
        @ doc/test.md:1-10
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.relates == ["session-show-live-view", "audit-index-live-view"]
    end

    test "no relates field defaults to empty list" do
      puff_str = """
      id: no-relates
      subject: No relates
      pass: 1
      concepts: minimal

      spec:
        Just some spec content.
        Second line of spec.
        Third line here.
        @ doc/minimal.md:1-20
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.relates == []
    end
  end

  describe "relates roundtrip" do
    test "roundtrip preserves relates field" do
      puff_str = """
      id: relates-roundtrip
      subject: Relates roundtrip test
      parent: test-domain
      relates: foo-puff, bar-puff
      pass: 1
      concepts: roundtrip

      spec:
        Spec content line one.
        Spec content line two.
        Spec content line three.
        @ doc/design/test.md:1-50

      impl:
        Impl content line one.
        Impl content line two.
        Impl content line three.
        @ lib/test.ex:1-30
      """

      assert {:ok, puff1} = Puff.parse_string(puff_str)
      assert puff1.relates == ["foo-puff", "bar-puff"]
      serialized = Puff.to_string(puff1)
      assert {:ok, puff2} = Puff.parse_string(serialized)
      assert puff1.relates == puff2.relates
    end
  end

  describe "missing optional sections" do
    test "puff with only spec lens, no gap, no notes, no parent" do
      puff_str = """
      id: minimal-puff
      subject: Minimal puff
      pass: 1
      concepts: minimal

      spec:
        Just some spec content.
        Second line of spec.
        @ doc/minimal.md:1-20
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.parents == []
      assert puff.gap == nil
      assert puff.notes == nil
      assert Map.keys(puff.lenses) == ["spec"]
    end
  end

  describe "gap classification" do
    test "counts CONFLICT and MISSING lines correctly" do
      puff_str = """
      id: gap-test
      subject: Gap classification test
      pass: 1
      concepts: gaps

      spec:
        Some spec.
        @ doc/test.md:1-5

      gap:
        - CONFLICT field :status has different values in spec vs impl
        - CONFLICT timeout semantics differ between lenses
        - MISSING pause timeout not implemented
        - MISSING error handling for edge case
        - MISSING recovery logic absent from impl
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.conflicts == 2
      assert puff.missing == 3
    end
  end

  describe "source extraction" do
    test "lens sources are extracted and all_sources/1 aggregates them" do
      puff_str = """
      id: source-test
      subject: Source extraction test
      pass: 1
      concepts: sources

      spec:
        Spec content about sessions.
        More spec content.
        @ doc/design/session.md:15-80

      impl:
        Impl content about sessions.
        More impl content.
        @ lib/juice_hub/sessions.ex:1-65
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert puff.lenses["spec"].sources == ["doc/design/session.md:15-80"]
      assert puff.lenses["impl"].sources == ["lib/juice_hub/sessions.ex:1-65"]

      all = Puff.all_sources(puff)
      assert "doc/design/session.md:15-80" in all
      assert "lib/juice_hub/sessions.ex:1-65" in all
      assert length(all) == 2
    end
  end

  describe "all_source_paths/1" do
    test "normalizes raw attributions to bare file paths" do
      puff_str = """
      id: paths-test
      subject: Path normalization test
      pass: 1
      concepts: paths

      spec:
        Spec content.
        @ doc/design/session.md:15-80

      impl:
        Impl content.
        @ lib/juice_hub/sessions.ex:1-65

      contract:
        Contract content.
        @ priv/contract/contract.yaml (TBD)
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      paths = Puff.all_source_paths(puff)

      assert "doc/design/session.md" in paths
      assert "lib/juice_hub/sessions.ex" in paths
      assert "priv/contract/contract.yaml" in paths
    end

    test "filters out non-path attributions" do
      puff_str = """
      id: nonpath-test
      subject: Non-path attribution test
      pass: 1
      concepts: paths

      spec:
        Spec content.
        @ doc/design/session.md:15-80

      contract:
        No contract for this.
        @ (no contract entry; internal only)
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      paths = Puff.all_source_paths(puff)

      assert "doc/design/session.md" in paths
      refute Enum.any?(paths, &String.contains?(&1, "no contract entry"))
    end
  end

  describe "lens_lines/1" do
    test "counts non-blank lines per lens" do
      puff_str = """
      id: lines-test
      subject: Lens lines test
      pass: 1
      concepts: lines

      spec:
        Line one.
        Line two.
        Line three.
        Line four.
        Line five.
        @ doc/test.md:1-50

      impl:
        Impl line one.
        Impl line two.
        @ lib/test.ex:1-20
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      ll = Puff.lens_lines(puff)
      assert ll["spec"] == 5
      assert ll["impl"] == 2
    end
  end

  describe "content_size/1" do
    test "returns sum of lens_lines values" do
      puff_str = """
      id: size-test
      subject: Content size test
      pass: 1
      concepts: size

      spec:
        Line one.
        Line two.
        Line three.
        @ doc/test.md:1-30

      impl:
        Impl one.
        Impl two.
        @ lib/test.ex:1-20
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert Puff.content_size(puff) == 5
    end
  end

  describe "stub?/1" do
    test "puff with 1 line per lens is a stub" do
      puff_str = """
      id: stub-test
      subject: Stub test
      pass: 1
      concepts: stub

      spec:
        One line.
        @ doc/test.md:1-5

      impl:
        One line.
        @ lib/test.ex:1-5
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      assert Puff.stub?(puff)
    end

    test "puff with 5 lines per lens is not a stub" do
      puff_str = """
      id: notstub-test
      subject: Not stub test
      pass: 1
      concepts: notstub

      spec:
        Line one.
        Line two.
        Line three.
        Line four.
        Line five.
        @ doc/test.md:1-50

      impl:
        Line one.
        Line two.
        Line three.
        Line four.
        Line five.
        @ lib/test.ex:1-50
      """

      assert {:ok, puff} = Puff.parse_string(puff_str)
      refute Puff.stub?(puff)
    end
  end

  describe "error cases" do
    test "empty string returns error" do
      assert {:error, _} = Puff.parse_string("")
    end

    test "puff with no id returns error" do
      puff_str = """
      subject: No id puff
      pass: 1
      concepts: error

      spec:
        Some content.
        @ doc/test.md:1-5
      """

      assert {:error, _} = Puff.parse_string(puff_str)
    end
  end
end

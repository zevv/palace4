defmodule Palace.Puff do
  @moduledoc """
  A puff is the atomic unit of palace knowledge.

  One subject, one resolution, multiple lenses. Each lens reports
  what was found in a different plane of truth (spec, impl, contract).
  A puff may also note gaps — observable divergences between lenses.

  Identity is the `id` slug. Same id = same file = replacement on
  refinement.
  """

  defstruct [
    :path,
    :id,
    :subject,
    :pass,
    :model,
    parents: [],
    relates: [],
    concepts: [],
    lenses: %{},
    gap: nil,
    conflicts: 0,
    missing: 0,
    notes: nil,
    context: []
  ]

  @type lens :: %{text: String.t(), sources: [String.t()]}

  @type t :: %__MODULE__{
          path: String.t() | nil,
          id: String.t(),
          subject: String.t(),
          parents: [String.t()],
          relates: [String.t()],
          pass: non_neg_integer(),
          model: String.t() | nil,
          concepts: [String.t()],
          lenses: %{String.t() => lens()},
          gap: String.t() | nil,
          conflicts: non_neg_integer(),
          missing: non_neg_integer(),
          notes: String.t() | nil,
          context: [String.t()]
        }

  @known_lenses ~w(spec impl contract test flow)

  @doc "Ordered list of recognized lens names."
  @spec known_lenses() :: [String.t()]
  def known_lenses, do: @known_lenses

  @doc """
  Parse a .puff file into a Puff struct.

  Format:
      id: session-lifecycle
      subject: Session lifecycle state machine
      parent: session-domain
      pass: 1
      concepts: session, lifecycle, state machine

      spec:
        Three states: active, paused, ended.
        @ doc/design/session.md:15-80

      impl:
        Session schema has status enum [:active, :paused, :ended].
        @ lib/juice_hub/sessions/session.ex:12-65

      contract:
        system.enums.session_status: [active, paused, ended].
        @ priv/contract/contract.yaml

      gap:
        - :crashed exists in impl but not in spec or contract
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(path) do
    case File.read(path) do
      {:ok, content} -> parse_content(content, path)
      {:error, reason} -> {:error, "cannot read #{path}: #{reason}"}
    end
  end

  @doc """
  Parse puff content from a string (e.g. stdin).
  """
  @spec parse_string(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse_string(content) do
    parse_content(content, nil)
  end

  @doc """
  Filename for this puff. Identity is the id slug.
  """
  @spec filename(t()) :: String.t()
  def filename(%__MODULE__{id: id}), do: "#{id}.puff"

  @doc """
  Serialize a puff to the on-disk text format.
  """
  @spec to_string(t()) :: String.t()
  def to_string(%__MODULE__{} = puff) do
    header =
      [
        "id: #{puff.id}",
        "subject: #{puff.subject}",
        if(puff.parents != [], do: "parent: #{Enum.join(puff.parents, ", ")}"),
        if(puff.relates != [], do: "relates: #{Enum.join(puff.relates, ", ")}"),
        "pass: #{puff.pass}",
        if(puff.model, do: "model: #{puff.model}"),
        "concepts: #{Enum.join(puff.concepts, ", ")}"
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")

    lens_sections =
      @known_lenses
      |> Enum.map(fn name -> {name, Map.get(puff.lenses, name)} end)
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Enum.map(fn {name, lens} ->
        source_lines = Enum.map_join(lens.sources, "\n  ", &("@ " <> &1))
        body = indent(lens.text, "  ")
        "\n#{name}:\n#{body}\n  #{source_lines}"
      end)
      |> Enum.join("\n")

    gap_section =
      if puff.gap do
        "\n\ngap:\n#{indent(puff.gap, "  ")}"
      else
        ""
      end

    notes_section =
      if puff.notes do
        "\n\nnotes:\n#{indent(puff.notes, "  ")}"
      else
        ""
      end

    (header <> lens_sections <> gap_section <> notes_section <> "\n")
    |> String.trim_trailing()
    |> Kernel.<>("\n")
  end

  @doc """
  All sources across all lenses.
  """
  @spec all_sources(t()) :: [String.t()]
  def all_sources(%__MODULE__{lenses: lenses}) do
    lenses
    |> Map.values()
    |> Enum.flat_map(& &1.sources)
  end

  @doc """
  All source paths across all lenses, normalized to bare file paths.
  Strips line ranges (`:from-to`), parenthetical notes, and rejects
  non-path attributions like `(no contract entry; ...)`.
  """
  @spec all_source_paths(t()) :: [String.t()]
  def all_source_paths(%__MODULE__{} = puff) do
    puff
    |> all_sources()
    |> Enum.map(&normalize_source_path/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  @doc """
  Number of non-blank content lines per lens. Returns map of lens name → count.
  """
  @spec lens_lines(t()) :: %{String.t() => non_neg_integer()}
  def lens_lines(%__MODULE__{lenses: lenses}) do
    Map.new(lenses, fn {name, lens} ->
      lines =
        lens.text
        |> String.split("\n")
        |> Enum.count(&(String.trim(&1) != ""))

      {name, lines}
    end)
  end

  @doc """
  Total non-blank content lines across all lenses.
  """
  @spec content_size(t()) :: non_neg_integer()
  def content_size(%__MODULE__{} = puff) do
    puff |> lens_lines() |> Map.values() |> Enum.sum()
  end

  @doc """
  Whether this puff is a stub (fewer than `threshold` content lines per lens on average).
  """
  @spec stub?(t(), non_neg_integer()) :: boolean()
  def stub?(%__MODULE__{} = puff, threshold \\ 3) do
    ll = lens_lines(puff)
    count = map_size(ll)
    count > 0 and Enum.sum(Map.values(ll)) / count < threshold
  end

  @doc """
  All text across all lenses (for full-text search).
  """
  @spec all_text(t()) :: String.t()
  def all_text(%__MODULE__{lenses: lenses, gap: gap, notes: notes}) do
    lens_text =
      lenses
      |> Map.values()
      |> Enum.map_join("\n", & &1.text)

    parts = [lens_text]
    parts = if gap, do: parts ++ [gap], else: parts
    parts = if notes, do: parts ++ [notes], else: parts
    Enum.join(parts, "\n")
  end

  @doc """
  All source references across all lenses, parsed into `{path, ranges}` tuples.
  Each range is `{from, to}` (1-indexed, inclusive). Sources without line ranges
  return an empty range list. Non-path attributions are rejected.
  """
  @spec all_source_refs(t()) :: [{String.t(), [{pos_integer(), pos_integer()}]}]
  def all_source_refs(%__MODULE__{} = puff) do
    puff
    |> all_sources()
    |> Enum.map(&parse_source_ref/1)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Parse a raw `@ ...` attribution into `{path, ranges}`.
  Returns nil for non-path attributions.

  ## Examples

      iex> Palace.Puff.parse_source_ref("lib/foo.ex:15-80")
      {"lib/foo.ex", [{15, 80}]}

      iex> Palace.Puff.parse_source_ref("lib/foo.ex:1-70, 100-399")
      {"lib/foo.ex", [{1, 70}, {100, 399}]}

      iex> Palace.Puff.parse_source_ref("lib/foo.ex")
      {"lib/foo.ex", []}
  """
  @spec parse_source_ref(String.t()) :: {String.t(), [{pos_integer(), pos_integer()}]} | nil
  def parse_source_ref(raw) do
    cleaned = raw |> String.replace(~r/\s*\(.*\)\s*$/, "") |> String.trim()

    {path, ranges} =
      case Regex.run(~r/^(.+?):([\d,\s-]+)$/, cleaned) do
        [_, path, range_str] ->
          ranges =
            Regex.scan(~r/(\d+)-(\d+)/, range_str)
            |> Enum.map(fn [_, from, to] ->
              {String.to_integer(from), String.to_integer(to)}
            end)

          {path, ranges}

        nil ->
          {cleaned, []}
      end

    if valid_source_path?(path), do: {path, ranges}
  end

  @doc """
  Normalize a raw `@ ...` attribution to a bare file path.
  Returns nil for non-path attributions.
  """
  @spec normalize_source_path(String.t()) :: String.t() | nil
  def normalize_source_path(raw) do
    cleaned =
      raw
      # strip parenthetical suffixes: "contract.yaml (TBD)" → "contract.yaml"
      |> String.replace(~r/\s*\(.*\)\s*$/, "")
      # strip line ranges: "file.ex:12-65" or "file.ex:1-70, 100-399" → "file.ex"
      |> String.replace(~r/:[\d,\s-]+$/, "")
      |> String.trim()

    if valid_source_path?(cleaned), do: cleaned
  end

  defp valid_source_path?(path) do
    String.contains?(path, "/") or
      Regex.match?(~r/\.(ex|exs|md|yaml|yml|json|toml|heex|leex|eex|livemd|txt)$/, path)
  end

  # -- parsing --

  defp parse_content(content, path) do
    # Split into header (before first lens) and body (lens sections)
    {header_lines, body_lines} = split_header_body(String.split(content, "\n"))
    fields = parse_header(header_lines)
    lenses = parse_lenses(body_lines)
    gap = parse_section(body_lines, "gap")
    notes = parse_section(body_lines, "notes")

    id = fields["id"]
    {conflicts, missing} = classify_gaps(gap)

    if is_nil(id) or id == "" do
      {:error, "no id in #{path || "input"}"}
    else
      {:ok,
       %__MODULE__{
         path: path,
         id: id,
         subject: fields["subject"] || "",
         parents: parse_parents(fields["parent"]),
         relates: parse_parents(fields["relates"]),
         pass: parse_int(fields["pass"], 1),
         model: fields["model"],
         concepts: parse_list(fields["concepts"]),
         lenses: lenses,
         gap: gap,
         conflicts: conflicts,
         missing: missing,
         notes: notes
       }}
    end
  end

  defp split_header_body(lines) do
    # Header is everything before the first lens section or gap/notes section
    section_names = @known_lenses ++ ["gap", "notes"]

    idx =
      Enum.find_index(lines, fn line ->
        trimmed = String.trim_trailing(line)
        Enum.any?(section_names, &(trimmed == &1 <> ":"))
      end)

    if idx do
      {Enum.take(lines, idx), Enum.drop(lines, idx)}
    else
      {lines, []}
    end
  end

  defp parse_header(lines) do
    Enum.reduce(lines, %{}, fn line, acc ->
      case String.split(line, ": ", parts: 2) do
        [key, value] -> Map.put(acc, String.trim(key), String.trim(value))
        _ -> acc
      end
    end)
  end

  defp parse_lenses(lines) do
    sections = extract_sections(lines, @known_lenses)

    Map.new(sections, fn {name, section_lines} ->
      {text_lines, sources} = extract_sources(section_lines)
      text = text_lines |> Enum.join("\n") |> String.trim()
      {name, %{text: text, sources: sources}}
    end)
  end

  defp parse_section(lines, name) do
    sections = extract_sections(lines, [name])

    case Map.get(sections, name) do
      nil ->
        nil

      section_lines ->
        section_lines
        |> Enum.join("\n")
        |> String.trim()
        |> then(fn s -> if s == "", do: nil, else: s end)
    end
  end

  # Extract named sections from indented block format.
  # A section starts with "name:" at column 0 and includes all
  # following lines that are indented (or blank).
  defp extract_sections(lines, section_names) do
    {sections, _current} =
      Enum.reduce(lines, {%{}, nil}, fn line, {sections, current} ->
        trimmed = String.trim_trailing(line)

        cond do
          # New section header
          Enum.any?(section_names, &(trimmed == &1 <> ":")) ->
            name = String.trim_trailing(trimmed, ":")
            {Map.put(sections, name, []), name}

          # Content line within a section (indented or blank)
          current != nil and (String.starts_with?(line, "  ") or trimmed == "") ->
            content = String.slice(line, 2, String.length(line))
            updated = Map.update!(sections, current, &(&1 ++ [content || ""]))
            {updated, current}

          # Non-section header at column 0 while in a section — end section
          current != nil ->
            {sections, nil}

          true ->
            {sections, current}
        end
      end)

    sections
  end

  defp extract_sources(lines) do
    {text_lines, sources} =
      Enum.reduce(lines, {[], []}, fn line, {text, srcs} ->
        trimmed = String.trim(line)

        if String.starts_with?(trimmed, "@ ") do
          src = String.trim_leading(trimmed, "@ ")
          {text, srcs ++ [src]}
        else
          {text ++ [line], srcs}
        end
      end)

    {text_lines, sources}
  end

  @doc """
  Count CONFLICT and MISSING lines in a gap string.
  Returns `{conflicts, missing}`.
  """
  @spec classify_gaps(String.t() | nil) :: {non_neg_integer(), non_neg_integer()}
  def classify_gaps(nil), do: {0, 0}

  def classify_gaps(gap) do
    lines = String.split(gap, "\n")

    Enum.reduce(lines, {0, 0}, fn line, {c, m} ->
      trimmed = String.trim(line)

      cond do
        String.starts_with?(trimmed, "- CONFLICT") -> {c + 1, m}
        String.starts_with?(trimmed, "CONFLICT") -> {c + 1, m}
        String.starts_with?(trimmed, "- MISSING") -> {c, m + 1}
        String.starts_with?(trimmed, "MISSING") -> {c, m + 1}
        true -> {c, m}
      end
    end)
  end

  defp parse_parents(nil), do: []
  defp parse_parents("null"), do: []

  defp parse_parents(str) do
    str |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 in ["", "null"]))
  end

  defp parse_list(nil), do: []

  defp parse_list(str) do
    str |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end

  defp parse_int(nil, default), do: default

  defp parse_int(str, default) do
    case Integer.parse(str) do
      {n, _} -> n
      :error -> default
    end
  end

  defp indent(text, prefix) do
    text
    |> String.split("\n")
    |> Enum.map_join("\n", &(prefix <> &1))
  end
end

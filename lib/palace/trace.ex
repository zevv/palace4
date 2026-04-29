defmodule Palace.Trace do
  @moduledoc """
  Append-only trace log for palace commands.

  Every command invocation is logged with timestamp, command type,
  and arguments. The trace log is the diagnostic record for keeper
  sessions. One line per event. Human-readable, greppable.
  Not sacred — delete at will. The puffs are the asset.

  Also manages session files for ancestry dedup: tracks which puff IDs
  have been served in a named session so subsequent lookups can skip
  already-served ancestors.
  """

  @trace_file "trace.log"

  @spec log_source(String.t()) :: :ok
  def log_source(path), do: write("SOURCE #{path}")

  @spec gen_qid() :: String.t()
  def gen_qid, do: :crypto.strong_rand_bytes(2) |> Base.encode16(case: :lower)

  @spec log_lookup(String.t(), [String.t()], non_neg_integer()) :: :ok
  def log_lookup(qid, terms, result_count) do
    write("LOOKUP q:#{qid} #{Enum.join(terms, " ")} (#{result_count} results)")
  end

  @spec log_review(String.t(), map()) :: :ok
  def log_review(qid, review) do
    as = if review[:as], do: " as=#{review[:as]}", else: ""
    note = if review[:note], do: " #{inspect(review[:note])}", else: ""

    axes =
      [:useful, :complete, :precise, :noise]
      |> Enum.filter(&Map.has_key?(review, &1))
      |> Enum.map_join(" ", fn key -> "#{key}=#{review[key]}" end)

    axes_part = if axes != "", do: " #{axes}", else: ""
    line = "REVIEW q:#{qid}#{as}#{axes_part}#{note}"
    write(line)
    write_to("reviews.log", line)
  end

  @spec log_ingest(String.t(), [String.t()]) :: :ok
  def log_ingest(filename, concepts) do
    write("INGEST #{filename} concepts=#{Enum.join(concepts, ",")}")
  end

  @spec log_reject(String.t(), [String.t()]) :: :ok
  def log_reject(filename, errors) do
    reasons = Enum.join(errors, "; ")
    write("REJECT #{filename} #{reasons}")
  end

  @spec log_update(String.t(), String.t()) :: :ok
  def log_update(filename, field) do
    write("UPDATE #{filename} field=#{field}")
  end

  @spec log_restart(String.t()) :: :ok
  def log_restart(model), do: write("RESTART model=#{model}")

  @spec log_status() :: :ok
  def log_status, do: write("STATUS")

  # -- session tracking --

  @doc """
  Load the set of already-served puff IDs for a named session.
  Returns empty MapSet if session doesn't exist yet.
  """
  @spec load_session(String.t()) :: MapSet.t()
  def load_session(session_id) do
    path = session_path(session_id)

    case File.read(path) do
      {:ok, content} ->
        content
        |> String.split("\n", trim: true)
        |> MapSet.new()

      {:error, _} ->
        MapSet.new()
    end
  end

  @doc """
  Append newly served puff IDs to a session file.
  """
  @spec record_served(String.t(), [String.t()]) :: :ok
  def record_served(_session_id, []), do: :ok

  def record_served(session_id, ids) do
    log_dir = Palace.log_dir()
    File.mkdir_p!(log_dir)
    path = session_path(session_id)
    content = Enum.join(ids, "\n") <> "\n"
    File.write!(path, content, [:append])
    :ok
  end

  defp session_path(session_id) do
    Path.join(Palace.log_dir(), "session-#{session_id}.ids")
  end

  @doc """
  Returns the set of file paths that have been read via `palace source`
  in the current trace log. Used by ingest to verify source attributions
  were actually read, not fabricated.
  """
  @spec sourced_paths() :: MapSet.t()
  def sourced_paths do
    path = Path.join(Palace.log_dir(), @trace_file)

    case File.read(path) do
      {:ok, content} ->
        content
        |> String.split("\n", trim: true)
        |> Enum.flat_map(fn line ->
          case Regex.run(~r/ SOURCE (.+)$/, line) do
            [_, source_spec] ->
              # Strip line range: "foo.ex:1-50" → "foo.ex"
              bare = String.replace(source_spec, ~r/:[\d,\s-]+$/, "")
              [bare]

            _ ->
              []
          end
        end)
        |> MapSet.new()

      {:error, _} ->
        MapSet.new()
    end
  end

  defp write(message), do: write_to(@trace_file, message)

  defp write_to(filename, message) do
    log_dir = Palace.log_dir()
    File.mkdir_p!(log_dir)
    path = Path.join(log_dir, filename)
    timestamp = DateTime.utc_now() |> DateTime.to_iso8601()
    File.write!(path, "#{timestamp} #{message}\n", [:append])
    :ok
  end
end

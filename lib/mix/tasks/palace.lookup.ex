defmodule Mix.Tasks.Palace.Lookup do
  @moduledoc """
  Look up puffs in the palace.

  ## Usage

      mix palace.lookup session lifecycle
      mix palace.lookup --limit 20 audit
      mix palace.lookup --session abc123 chronicle graph overlay
  """

  use Mix.Task

  @shortdoc "Query the palace knowledge system"

  @impl Mix.Task
  def run([]) do
    Mix.shell().error("Usage: mix palace.lookup [--limit N] [--session ID] <term> [term...]")
  end

  def run(args) do
    {opts, terms} = parse_args(args)

    if terms == [] do
      run([])
    else
      index = Palace.index()
      session_id = Keyword.get(opts, :session)

      # Load already-served IDs if session is active
      exclude =
        if session_id do
          Palace.Trace.load_session(session_id)
        else
          MapSet.new()
        end

      lookup_opts = [
        limit: Keyword.get(opts, :limit, 10),
        exclude: exclude
      ]

      result = Palace.lookup(index, terms, lookup_opts)
      qid = Palace.Trace.gen_qid()

      Palace.Trace.log_lookup(qid, terms, result.total)

      if result.matches == [] and result.ancestors == [] do
        Mix.shell().info("(no matches for: #{Enum.join(terms, ", ")})")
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

        Mix.shell().info(
          "#{match_part} for: #{terms_str}#{related_part}#{limit_hint} [q:#{qid}]\n"
        )

        if session_id do
          Mix.shell().info(Palace.format_result(result))

          served_ids = Palace.Query.served_ids(result)
          Palace.Trace.record_served(session_id, served_ids)
        else
          Mix.shell().info(Palace.format_compact(result))
        end

        Mix.shell().info("\nresults not useful? palace review #{qid} --note \"what was wrong\"")
      end
    end
  end

  defp parse_args(args), do: parse_args(args, [], [])

  defp parse_args(["--limit", n | rest], opts, terms),
    do: parse_args(rest, [{:limit, String.to_integer(n)} | opts], terms)

  defp parse_args(["--session", id | rest], opts, terms),
    do: parse_args(rest, [{:session, id} | opts], terms)

  defp parse_args([arg | rest], opts, terms), do: parse_args(rest, opts, terms ++ [arg])
  defp parse_args([], opts, terms), do: {opts, terms}
end

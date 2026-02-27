defmodule Mix.Tasks.Palace.Review do
  @moduledoc """
  Flag a palace lookup result that didn't serve you well.

  ## Usage

      mix palace.review <qid> --note "couldn't find session lifecycle"
      mix palace.review <qid> --as architect --note "missed the channel handler"
  """

  use Mix.Task

  @shortdoc "Flag a palace lookup that missed the mark"

  @impl Mix.Task
  def run([]) do
    Mix.shell().error("Usage: mix palace.review <qid> --note \"what was wrong\" [--as ROLE]")
  end

  def run([qid | rest]) do
    review = parse_ratings(rest, %{})

    if not Map.has_key?(review, :note) or String.trim(review[:note]) == "" do
      Mix.shell().error("Missing --note (tell us what was wrong)")
    else
      Palace.Trace.log_review(qid, review)
      Mix.shell().info("Noted on q:#{qid}")
    end
  end

  defp parse_ratings([], acc), do: acc

  defp parse_ratings(["--useful", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :useful, parse_int(n)))

  defp parse_ratings(["--complete", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :complete, parse_int(n)))

  defp parse_ratings(["--precise", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :precise, parse_int(n)))

  defp parse_ratings(["--noise", n | rest], acc),
    do: parse_ratings(rest, Map.put(acc, :noise, parse_int(n)))

  defp parse_ratings(["--as", role | rest], acc), do: parse_ratings(rest, Map.put(acc, :as, role))
  defp parse_ratings(["--note" | rest], acc), do: Map.put(acc, :note, Enum.join(rest, " "))
  defp parse_ratings([_ | rest], acc), do: parse_ratings(rest, acc)

  defp parse_int(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _ -> nil
    end
  end
end

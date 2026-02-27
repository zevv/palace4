defmodule Mix.Tasks.Palace.Ingest do
  @moduledoc """
  Submit a puff to the palace. Reads from stdin.

  Identity is the `id` field. Submitting a puff with an existing id
  overwrites it — automatic replacement on refinement.

  ## Usage

      mix palace.ingest <<'EOF'
      id: session-lifecycle
      subject: Session lifecycle state machine
      parent: session-domain
      pass: 1
      concepts: session, lifecycle, state machine

      spec:
        Three states: active, paused, ended.
        @ doc/design/session.md:15-80

      impl:
        Session schema has status enum.
        @ lib/juice_hub/sessions/session.ex:12-65
      EOF
  """

  use Mix.Task

  @shortdoc "Submit a puff (reads from stdin)"

  @impl Mix.Task
  def run(_args) do
    content = IO.read(:stdio, :eof)

    case Palace.Puff.parse_string(content) do
      {:ok, puff} -> validate_and_write(puff)
      {:error, reason} -> Mix.shell().error("Invalid puff: #{reason}")
    end
  end

  defp validate_and_write(puff) do
    errors = validate(puff)

    if errors != [] do
      Enum.each(errors, &Mix.shell().error("  error: #{&1}"))
      Mix.shell().error("Puff rejected.")
    else
      filename = Palace.Puff.filename(puff)
      path = Path.join(Palace.puffs_dir(), filename)
      File.mkdir_p!(Palace.puffs_dir())
      File.write!(path, Palace.Puff.to_string(puff))

      Palace.Trace.log_ingest(filename, puff.concepts)

      Mix.shell().info("ok #{filename}")
    end
  end

  @min_lines_per_lens 3

  defp validate(puff) do
    []
    |> check(is_nil(puff.id) or puff.id == "", "no id")
    |> check(is_nil(puff.subject) or puff.subject == "", "no subject")
    |> check(puff.concepts == [], "no concepts")
    |> check(puff.pass < 1, "pass must be >= 1")
    |> check(map_size(puff.lenses) == 0, "no lenses (need at least one of: spec, impl, contract)")
    |> check_lens_depth(puff)
    |> check_attributions(puff)
  end

  # Every lens present must have real content, not a one-liner stub.
  defp check_lens_depth(errors, puff) do
    ll = Palace.Puff.lens_lines(puff)

    Enum.reduce(ll, errors, fn {name, count}, acc ->
      if count < @min_lines_per_lens do
        [
          "#{name}: only #{count} lines (minimum #{@min_lines_per_lens}). " <>
            "Write a real summary or omit the lens entirely"
          | acc
        ]
      else
        acc
      end
    end)
  end

  # Every lens present must have at least one @ attribution with a real path.
  defp check_attributions(errors, puff) do
    lenses_without_sources =
      puff.lenses
      |> Enum.filter(fn {_name, lens} -> lens.sources == [] end)
      |> Enum.map(&elem(&1, 0))

    if lenses_without_sources != [] do
      names = Enum.join(lenses_without_sources, ", ")

      [
        "missing @ source attribution in: #{names}. " <>
          "Every lens needs at least one @ path:lines"
        | errors
      ]
    else
      errors
    end
  end

  defp check(errors, true, msg), do: [msg | errors]
  defp check(errors, false, _msg), do: errors
end

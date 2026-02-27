defmodule Mix.Tasks.Palace.Source do
  @moduledoc """
  Read a source file from the host project.

  ## Usage

      mix palace.source lib/juice_hub/audit.ex
      mix palace.source lib/juice_hub/audit.ex:50-120
  """

  use Mix.Task

  @shortdoc "Read a source file"

  @impl Mix.Task
  def run([]) do
    Mix.shell().error("Usage: mix palace.source <path>[:<from>-<to>]")
  end

  def run([spec]) do
    config = Palace.Config.load!()
    {rel_path, line_range} = parse_spec(spec)
    abs_path = Path.join(config.project_root, rel_path)

    Palace.Trace.log_source(spec)

    case File.read(abs_path) do
      {:ok, content} ->
        lines = String.split(content, "\n")
        total = length(lines)

        output =
          case line_range do
            nil ->
              lines
              |> Enum.with_index(1)
              |> Enum.map_join("\n", fn {line, num} -> "#{num}: #{line}" end)

            {from, to} ->
              clamped_to = min(to, total)

              lines
              |> Enum.slice((from - 1)..(clamped_to - 1)//1)
              |> Enum.with_index(from)
              |> Enum.map_join("\n", fn {line, num} -> "#{num}: #{line}" end)
          end

        lens = Palace.Config.lens_for(config, rel_path)
        header = "[#{rel_path}] #{total} lines, lens: #{lens || "unknown"}"

        Mix.shell().info(header)
        Mix.shell().info(output)

      {:error, reason} ->
        Mix.shell().error("Cannot read #{abs_path}: #{reason}")
    end
  end

  def run(_), do: Mix.shell().error("Usage: mix palace.source <path>[:<from>-<to>]")

  defp parse_spec(spec) do
    case Regex.run(~r/^(.+):(\d+)-(\d+)$/, spec) do
      [_, path, from, to] -> {path, {String.to_integer(from), String.to_integer(to)}}
      nil -> {spec, nil}
    end
  end
end

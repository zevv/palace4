defmodule Palace.Index do
  @moduledoc """
  Volatile in-memory index over puff files.

  Reads all .puff files from the puffs directory, parses them,
  builds lookup maps. Rebuilt on demand — this is cheap, the
  puff files are the asset.
  """

  defstruct [
    :puffs,
    :by_id,
    :by_concept,
    :by_source,
    :by_parent,
    :by_related
  ]

  @type t :: %__MODULE__{
          puffs: [Palace.Puff.t()],
          by_id: %{String.t() => Palace.Puff.t()},
          by_concept: %{String.t() => [Palace.Puff.t()]},
          by_source: %{String.t() => [Palace.Puff.t()]},
          by_parent: %{String.t() => [Palace.Puff.t()]},
          by_related: %{String.t() => [Palace.Puff.t()]}
        }

  @spec build() :: t()
  def build do
    build(Palace.puffs_dir())
  end

  @spec build(String.t()) :: t()
  def build(dir) do
    puffs =
      dir
      |> Path.join("*.puff")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.reduce([], fn path, acc ->
        case Palace.Puff.parse(path) do
          {:ok, puff} ->
            [puff | acc]

          {:error, reason} ->
            IO.warn("skipping #{path}: #{reason}")
            acc
        end
      end)
      |> Enum.reverse()

    %__MODULE__{
      puffs: puffs,
      by_id: Map.new(puffs, &{&1.id, &1}),
      by_concept: group_by_list(puffs, :concepts),
      by_source: group_by_sources(puffs),
      by_parent: group_by_list(puffs, :parents),
      by_related: group_by_list(puffs, :relates)
    }
  end

  defp group_by_list(puffs, field) do
    Enum.reduce(puffs, %{}, fn puff, acc ->
      values = Map.get(puff, field, [])

      Enum.reduce(values, acc, fn val, inner ->
        Map.update(inner, val, [puff], &[puff | &1])
      end)
    end)
    |> Map.new(fn {k, v} -> {k, Enum.reverse(v)} end)
  end

  defp group_by_sources(puffs) do
    Enum.reduce(puffs, %{}, fn puff, acc ->
      sources = Palace.Puff.all_sources(puff)

      Enum.reduce(sources, acc, fn src, inner ->
        Map.update(inner, src, [puff], &[puff | &1])
      end)
    end)
    |> Map.new(fn {k, v} -> {k, Enum.reverse(v)} end)
  end
end

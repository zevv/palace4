defmodule Palace.Config do
  @moduledoc """
  Loads .palace/config.yaml and resolves project file layout.

  Project root is always CWD — palace runs from the project root.
  The config defines lenses: map of lens name → list of glob patterns.
  """

  @type t :: %__MODULE__{
          project_root: String.t(),
          lenses: %{String.t() => [String.t()]}
        }

  defstruct [:project_root, :lenses]

  @config_file "config.yaml"

  @spec load() :: {:ok, t()} | {:error, String.t()}
  def load do
    config_path = Path.join(Palace.palace_dir(), @config_file)

    case YamlElixir.read_from_file(config_path) do
      {:ok, data} ->
        project_root = File.cwd!()

        lenses =
          (data["lenses"] || %{})
          |> Map.new(fn {k, v} -> {to_string(k), List.wrap(v)} end)

        {:ok, %__MODULE__{project_root: project_root, lenses: lenses}}

      {:error, reason} ->
        {:error, "cannot load #{config_path}: #{inspect(reason)}"}
    end
  end

  @spec load!() :: t()
  def load! do
    case load() do
      {:ok, config} -> config
      {:error, reason} -> raise reason
    end
  end

  @doc """
  Determine the lens for a source file path (relative to project root).
  """
  @spec lens_for(t(), String.t()) :: String.t() | nil
  def lens_for(%__MODULE__{lenses: lenses, project_root: root}, rel_path) do
    Enum.find_value(lenses, fn {lens, globs} ->
      if Enum.any?(globs, fn glob ->
           Path.wildcard(Path.join(root, glob))
           |> Enum.any?(fn abs -> Path.relative_to(abs, root) == rel_path end)
         end) do
        lens
      end
    end)
  end

  @doc """
  List all source files grouped by lens.
  """
  @spec source_manifest(t()) :: %{String.t() => [String.t()]}
  def source_manifest(%__MODULE__{lenses: lenses, project_root: root}) do
    Map.new(lenses, fn {lens, globs} ->
      files =
        globs
        |> Enum.flat_map(fn glob -> Path.wildcard(Path.join(root, glob)) end)
        |> Enum.map(&Path.relative_to(&1, root))
        |> Enum.sort()
        |> Enum.uniq()

      {lens, files}
    end)
  end

  @doc """
  All source files as flat sorted list of {path, lens} tuples.
  """
  @spec all_sources(t()) :: [{String.t(), String.t()}]
  def all_sources(config) do
    config
    |> source_manifest()
    |> Enum.flat_map(fn {lens, files} -> Enum.map(files, &{&1, lens}) end)
    |> Enum.sort_by(&elem(&1, 0))
  end
end

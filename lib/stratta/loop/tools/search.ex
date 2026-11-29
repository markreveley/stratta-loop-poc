defmodule Stratta.Loop.Tools.Search do
  @moduledoc "Searches the text files of the thread's workspace for a regular expression."

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Files, Gate, Tool, Workspace}

  @max_file_bytes 1_000_000

  use Jido.Action,
    name: "search",
    description: "Search files for a regular expression. Returns matching lines with their file and line number.",
    schema:
      Joi.object(%{
        pattern: Joi.string(description: "Regular expression to look for"),
        path: Joi.string(description: "Folder or file to search, relative to the workspace root") |> Joi.default("."),
        max_results: Joi.integer(gte: 1, lte: 200, description: "Most matches to return") |> Joi.default(50)
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    resolved = Workspace.resolve(cwd, Map.get(params, :path, "."))
    Tool.effect(:search, "Search #{resolved.relative} for #{inspect(params.pattern)}", paths: [resolved])
  end

  @impl Jido.Action
  def run(params, context) do
    cwd = Gate.cwd(context)
    resolved = Workspace.resolve(cwd, Map.get(params, :path, "."))

    with true <- resolved.inside? || Tool.outside(resolved),
         {:ok, regex} <- compile(params.pattern) do
      root = Workspace.resolve(cwd, ".").path
      files = if File.dir?(resolved.path), do: Files.walk(resolved.path), else: [resolved.path]

      matches =
        files |> Stream.flat_map(&matches_in(&1, regex, root)) |> Enum.take(Map.get(params, :max_results, 50) + 1)

      limit = Map.get(params, :max_results, 50)

      {:ok,
       %{matches: Enum.take(matches, limit), count: min(length(matches), limit), truncated: length(matches) > limit}}
    end
  end

  defp compile(pattern) do
    case Regex.compile(pattern) do
      {:ok, regex} -> {:ok, regex}
      {:error, {reason, at}} -> Tool.failure("not a valid regular expression: #{reason} at #{at}")
    end
  end

  defp matches_in(file, regex, root) do
    with {:ok, %File.Stat{size: size}} when size <= @max_file_bytes <- File.stat(file),
         {:ok, text} <- File.read(file),
         true <- String.valid?(text) do
      path = Path.relative_to(file, root)

      for {line, number} <- Enum.with_index(String.split(text, "\n"), 1), Regex.match?(regex, line) do
        %{path: path, line: number, text: String.slice(line, 0, 240)}
      end
    else
      _skip -> []
    end
  end
end

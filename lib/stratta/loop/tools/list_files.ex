defmodule Stratta.Loop.Tools.ListFiles do
  @moduledoc "Lists the files under a folder of the thread's workspace."

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Files, Gate, Tool, Workspace}

  @limit 400

  use Jido.Action,
    name: "list_files",
    description:
      "List files under a folder, as paths relative to the workspace root. Skips .git, _build, deps and node_modules.",
    schema:
      Joi.object(%{
        path: Joi.string(description: "Folder to list, relative to the workspace root") |> Joi.default(".")
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    resolved = Workspace.resolve(cwd, Map.get(params, :path, "."))
    Tool.effect(:search, "List files in #{resolved.relative}", paths: [resolved])
  end

  @impl Jido.Action
  def run(params, context) do
    cwd = Gate.cwd(context)
    resolved = Workspace.resolve(cwd, Map.get(params, :path, "."))

    cond do
      not resolved.inside? -> Tool.outside(resolved)
      not File.dir?(resolved.path) -> Tool.failure("#{resolved.relative} is not a folder")
      true -> {:ok, listing(resolved.path, Workspace.resolve(cwd, ".").path)}
    end
  end

  defp listing(dir, root) do
    files = dir |> Files.walk() |> Enum.map(&Path.relative_to(&1, root))
    %{files: Enum.take(files, @limit), count: length(files), truncated: length(files) > @limit}
  end
end

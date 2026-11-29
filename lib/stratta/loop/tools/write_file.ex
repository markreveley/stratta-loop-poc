defmodule Stratta.Loop.Tools.WriteFile do
  @moduledoc "Creates a file in the thread's workspace, or replaces the whole of one."

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Gate, Tool, Workspace}

  use Jido.Action,
    name: "write_file",
    description: "Create a file, or replace all of an existing file, with the given content.",
    schema:
      Joi.object(%{
        path: Joi.string(description: "File to write, relative to the workspace root"),
        content: Joi.string(description: "The whole new content of the file")
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    resolved = Workspace.resolve(cwd, params.path)
    old = current(resolved.path)
    verb = if old == nil, do: "Create", else: "Write"

    Tool.effect(:edit, "#{verb} #{resolved.relative}",
      paths: [resolved],
      diffs: [%{path: resolved.path, old: old || "", new: params.content}]
    )
  end

  @impl Jido.Action
  def run(params, context) do
    resolved = Workspace.resolve(Gate.cwd(context), params.path)

    if resolved.inside? do
      created = not File.exists?(resolved.path)

      with :ok <- File.mkdir_p(Path.dirname(resolved.path)),
           :ok <- File.write(resolved.path, params.content) do
        {:ok, %{path: resolved.relative, bytes: byte_size(params.content), created: created}}
      else
        {:error, reason} -> Tool.failure("could not write #{resolved.relative}: #{:file.format_error(reason)}")
      end
    else
      Tool.outside(resolved)
    end
  end

  defp current(path) do
    case File.read(path) do
      {:ok, text} -> text
      {:error, _reason} -> nil
    end
  end
end

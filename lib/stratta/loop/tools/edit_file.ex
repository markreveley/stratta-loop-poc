defmodule Stratta.Loop.Tools.EditFile do
  @moduledoc "Replaces one exact piece of text in a file of the thread's workspace."

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Gate, Tool, Workspace}

  use Jido.Action,
    name: "edit_file",
    description:
      "Replace an exact piece of text in a file. old_text must occur exactly once; include enough surrounding text to make it unique.",
    schema:
      Joi.object(%{
        path: Joi.string(description: "File to edit, relative to the workspace root"),
        old_text: Joi.string(description: "The exact text to replace"),
        new_text: Joi.string(description: "The text to put in its place")
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    resolved = Workspace.resolve(cwd, params.path)

    case replaced(resolved.path, params) do
      {:ok, old, new} ->
        Tool.effect(:edit, "Edit #{resolved.relative}",
          paths: [resolved],
          diffs: [%{path: resolved.path, old: old, new: new}]
        )

      {:error, _why} ->
        Tool.effect(:edit, "Edit #{resolved.relative}", paths: [resolved])
    end
  end

  @impl Jido.Action
  def run(params, context) do
    resolved = Workspace.resolve(Gate.cwd(context), params.path)

    with true <- resolved.inside? || Tool.outside(resolved),
         {:ok, _old, new} <- replaced(resolved.path, params),
         :ok <- File.write(resolved.path, new) do
      {:ok, %{path: resolved.relative, replaced: 1}}
    else
      {:error, why} when is_binary(why) ->
        Tool.failure("#{resolved.relative}: #{why}")

      {:error, reason} when is_atom(reason) ->
        Tool.failure("could not write #{resolved.relative}: #{:file.format_error(reason)}")

      {:error, _exception} = error ->
        error
    end
  end

  defp replaced(path, %{old_text: old_text, new_text: new_text}) do
    with {:ok, text} <- read(path) do
      case length(String.split(text, old_text)) - 1 do
        _any when old_text == "" -> {:error, "old_text is empty"}
        0 -> {:error, "old_text was not found"}
        1 -> {:ok, text, String.replace(text, old_text, new_text)}
        count -> {:error, "old_text occurs #{count} times; include more of the surrounding text"}
      end
    end
  end

  defp read(path) do
    case File.read(path) do
      {:ok, text} -> {:ok, text}
      {:error, _reason} -> {:error, "the file could not be read"}
    end
  end
end

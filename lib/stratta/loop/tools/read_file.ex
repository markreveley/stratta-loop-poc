defmodule Stratta.Loop.Tools.ReadFile do
  @moduledoc "Reads a text file of the thread's workspace, whole or by a range of lines."

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Gate, Tool, Workspace}

  @max_bytes 24_000

  use Jido.Action,
    name: "read_file",
    description:
      "Read a text file. Returns its text, the lines returned and the total number of lines. At most 24,000 bytes come back in one call; when last_line is less than total_lines, call again with a larger offset.",
    schema:
      Joi.object(%{
        path: Joi.string(description: "File to read, relative to the workspace root"),
        offset: Joi.integer(gte: 1, description: "First line to return, counting from 1") |> Joi.default(1),
        limit: Joi.integer(gte: 1, lte: 5_000, description: "Most lines to return") |> Joi.default(1_000)
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    resolved = Workspace.resolve(cwd, params.path)
    Tool.effect(:read, "Read #{resolved.relative}", paths: [resolved])
  end

  @impl Jido.Action
  def run(params, context) do
    resolved = Workspace.resolve(Gate.cwd(context), params.path)

    cond do
      not resolved.inside? ->
        Tool.outside(resolved)

      not File.regular?(resolved.path) ->
        Tool.failure("#{resolved.relative} is not a file")

      true ->
        case File.read(resolved.path) do
          {:ok, text} -> slice(resolved.relative, text, Map.get(params, :offset, 1), Map.get(params, :limit, 1_000))
          {:error, reason} -> Tool.failure("could not read #{resolved.relative}: #{:file.format_error(reason)}")
        end
    end
  end

  defp slice(path, text, offset, limit) do
    if String.valid?(text) do
      lines = String.split(text, "\n")
      shown = lines |> Enum.drop(offset - 1) |> Enum.take(limit) |> within(@max_bytes)

      {:ok,
       %{
         path: path,
         text: Enum.join(shown, "\n"),
         first_line: offset,
         last_line: offset + length(shown) - 1,
         total_lines: length(lines)
       }}
    else
      Tool.failure("#{path} is not a text file")
    end
  end

  defp within(lines, max_bytes) do
    {kept, _size} =
      Enum.reduce_while(lines, {[], 0}, fn line, {kept, size} ->
        size = size + byte_size(line) + 1
        if size > max_bytes and kept != [], do: {:halt, {kept, size}}, else: {:cont, {[line | kept], size}}
      end)

    Enum.reverse(kept)
  end
end

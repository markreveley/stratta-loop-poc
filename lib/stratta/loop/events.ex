defmodule Stratta.Loop.Events do
  @moduledoc """
  The payloads of the events a loop thread reports.

  They are written in the shape `Stratta.Timeline` already folds: the keys a
  coding agent's protocol uses for a tool call (`toolCallId`, `title`, `kind`,
  `status`, `rawInput`, `locations`, `content`), a diff as old and new text,
  and a permission request as a tool call with the options offered. A thread
  run by this loop therefore draws in Stratta's app and terminal client the
  way a thread run by any other agent does.
  """

  @display_bytes 4_000

  @doc "A tool call as it starts, waits or runs."
  @spec tool_call(map(), map(), String.t()) :: map()
  def tool_call(resolved, effect, status) do
    %{
      "toolCallId" => resolved.id,
      "title" => effect.title,
      "kind" => Atom.to_string(effect.kind),
      "status" => status,
      "rawInput" => resolved.arguments,
      "locations" => Enum.map(effect.paths, &%{"path" => &1.path}),
      "content" => Enum.map(effect.diffs, &diff/1)
    }
  end

  @doc "A tool call as it ended, with what it returned."
  @spec tool_result(map(), map(), map()) :: map()
  def tool_result(resolved, effect, %{status: :ok, value: observation}) do
    case observation.outcome do
      %{status: :ok, value: value} -> finished(resolved, effect, "completed", display(value))
      %{status: :error, error: error} -> finished(resolved, effect, "failed", message(error))
    end
  end

  def tool_result(resolved, effect, %{status: :error, error: error}) do
    finished(resolved, effect, "failed", message(error))
  end

  @doc "A permission request: the tool call it is about and the answers offered."
  @spec approval_requested(map(), String.t()) :: map()
  def approval_requested(request, rule) do
    %{
      "tool_call" => %{
        "toolCallId" => request.tool_call_id,
        "title" => request.effect.title,
        "kind" => Atom.to_string(request.kind),
        "content" => Enum.map(request.effect.diffs, &diff/1)
      },
      "options" => [
        %{"optionId" => "allow-once", "name" => "Allow once", "kind" => "allow_once"},
        %{"optionId" => "allow-always", "name" => "Always allow", "kind" => "allow_always"},
        %{"optionId" => "reject-once", "name" => "Reject", "kind" => "reject_once"}
      ],
      "rule" => rule
    }
  end

  @doc "How a permission request was answered, and by whom."
  @spec approval_resolved(:approve | :deny, String.t(), String.t() | nil) :: map()
  def approval_resolved(decision, by, reason \\ nil) do
    %{"decision" => Atom.to_string(decision), "by" => by, "reason" => reason}
  end

  @doc "Text for a person to read from whatever a tool returned."
  @spec display(term()) :: String.t()
  def display(%{text: text}) when is_binary(text), do: clip(text)
  def display(%{output: output} = value) when is_binary(output), do: clip(exit_line(value) <> output)
  def display(%{files: files}) when is_list(files), do: clip(Enum.join(files, "\n"))
  def display(%{matches: matches}) when is_list(matches), do: clip(Enum.map_join(matches, "\n", &match_line/1))
  def display(%{summary: summary}) when is_binary(summary), do: clip(summary)
  def display(value) when is_binary(value), do: clip(value)

  def display(value) do
    clip(JSON.encode!(value))
  rescue
    _error -> clip(inspect(value))
  end

  defp finished(resolved, effect, status, text) do
    %{
      "toolCallId" => resolved.id,
      "status" => status,
      "content" =>
        [%{"type" => "content", "content" => %{"type" => "text", "text" => text}}] ++ shown_diffs(effect, status)
    }
  end

  defp shown_diffs(effect, "completed"), do: Enum.map(effect.diffs, &diff/1)
  defp shown_diffs(_effect, _status), do: []

  defp diff(%{path: path, old: old, new: new}),
    do: %{"type" => "diff", "path" => path, "oldText" => old, "newText" => new}

  defp message(%{message: message}) when is_binary(message), do: message
  defp message(%{"message" => message}) when is_binary(message), do: message
  defp message(other), do: inspect(other)

  defp exit_line(%{exit_status: status}), do: "exit status #{status}\n"
  defp exit_line(_value), do: ""

  defp match_line(%{path: path, line: line, text: text}), do: "#{path}:#{line}: #{text}"
  defp match_line(other), do: inspect(other)

  defp clip(text) when byte_size(text) <= @display_bytes, do: text

  defp clip(text) do
    kept = binary_part(text, 0, @display_bytes)
    kept = if String.valid?(kept), do: kept, else: String.slice(text, 0, div(@display_bytes, 4))
    kept <> "\n… (#{byte_size(text) - byte_size(kept)} more bytes)"
  end
end

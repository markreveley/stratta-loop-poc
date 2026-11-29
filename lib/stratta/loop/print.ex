defmodule Stratta.Loop.Print do
  @moduledoc "Turns a thread's events, decisions and context records into lines for a terminal."

  alias Stratta.Loop.Event

  @doc "One or more lines for an event, or none for an event that is not worth a line."
  @spec event(Event.t()) :: [String.t()]
  def event(%Event{type: type, payload: payload} = event) do
    case {type, payload} do
      {:input_accepted, %{"text" => text}} ->
        [line(event, "operator", text)]

      {:output_text_delta, %{"text" => text}} ->
        [line(event, "model", text)]

      {:tool_call, %{"status" => "pending"} = call} ->
        [line(event, "tool", "#{call["title"]}")] ++ Enum.flat_map(call["content"] || [], &diff/1)

      {:tool_result, %{"status" => status, "content" => content}} ->
        [line(event, "result", status <> result_text(content))]

      {:approval_requested, %{"tool_call" => call, "rule" => rule}} ->
        [line(event, "ASK", "#{call["title"]}  (#{event.request_id}, rule #{rule})")]

      {:approval_resolved, %{"decision" => decision, "by" => by}} ->
        [line(event, "answer", "#{decision} by #{by}")]

      {:provider_event, %{"kind" => "decision"} = decision} ->
        [line(event, "rule", "#{decision["answer"]} #{decision["tool"]} by #{decision["by"]}")]

      {:provider_event, %{"kind" => "context_assembly"} = assembly} ->
        [line(event, "context", assembly_text(assembly))]

      {:provider_event, %{"kind" => "instructions"} = instructions} ->
        parts = Enum.map_join(instructions["parts"], ", ", &"#{&1["name"]} #{&1["bytes"]}b")
        [line(event, "system", "instructions #{instructions["digest"]}: #{parts}")]

      {:provider_event, %{"kind" => "rule_added", "rule" => rule}} ->
        [line(event, "rule", "added #{rule}")]

      {:provider_event, %{"kind" => "model_error", "reason" => reason}} ->
        [line(event, "model", "error: #{reason}")]

      {ending, summary} when ending in [:turn_completed, :turn_interrupted, :turn_failed] ->
        [line(event, "end", "#{ending}#{end_text(summary)}")]

      _quiet ->
        []
    end
  end

  @doc "One line for a decision record."
  @spec decision(map()) :: String.t()
  def decision(decision) do
    "#{String.pad_trailing(to_string(decision.answer), 5)} #{String.pad_trailing(decision.tool, 12)} " <>
      "by #{String.pad_trailing(decision.by, 26)} waited #{decision.waited_ms} ms, " <>
      "evidence: events #{decision.evidence.from} to #{decision.evidence.to}"
  end

  defp assembly_text(assembly) do
    steps =
      case assembly["steps"] do
        [] ->
          ""

        steps ->
          "; " <>
            Enum.map_join(steps, ", ", &"#{&1["id"]} stubbed #{inspect(&1["stubbed"])} saving #{&1["saved_bytes"]}b")
      end

    excluded = if assembly["excluded"] == [], do: "", else: "; left out #{length(assembly["excluded"])}"

    "call #{assembly["model_call"]}: #{assembly["messages"]} messages, #{assembly["bytes"]} bytes, entries #{inspect(assembly["included"], charlists: :as_lists)}#{excluded}#{steps}"
  end

  defp end_text(%{"error" => error}), do: " (#{error})"
  defp end_text(%{"model_calls" => calls, "tool_calls" => tools}), do: " (#{calls} model calls, #{tools} tool calls)"
  defp end_text(_summary), do: ""

  defp result_text([%{"content" => %{"text" => text}} | _rest]) when text != "" do
    first = text |> String.split("\n") |> hd() |> String.slice(0, 100)
    ": " <> first
  end

  defp result_text(_content), do: ""

  defp diff(%{"type" => "diff", "path" => path, "oldText" => old, "newText" => new}) do
    changes =
      List.myers_difference(String.split(old, "\n"), String.split(new, "\n"))
      |> Enum.flat_map(fn
        {:eq, _lines} -> []
        {:del, lines} -> Enum.map(lines, &("          - " <> &1))
        {:ins, lines} -> Enum.map(lines, &("          + " <> &1))
      end)

    ["          " <> Path.basename(path)] ++ Enum.take(changes, 12)
  end

  defp diff(_other), do: []

  defp line(event, tag, text) do
    text = text |> String.replace("\n", " ") |> String.slice(0, 160)
    "[#{String.pad_leading(Integer.to_string(event.sequence), 3)}] #{String.pad_trailing(tag, 8)} #{text}"
  end
end

defmodule Stratta.Loop.Graph do
  @moduledoc """
  A thread's record as a graph: what was said, what was looked at, what was
  changed, what was decided, and what each of those rests on.

  The graph is built from the Thread and the thread's decisions. No model
  writes any part of it, and every line points from a later thing to an
  earlier one, so it has no cycles.

  Points:

  - `{:entry, seq}`: a message in the Thread: the operator's, the model's, or
    a tool result.
  - `{:file, path}`: a file a tool read or changed.
  - `{:decision, n}`: an answer to "may this call run?", by a rule or by the
    operator.

  Lines, each from a point to something it rests on:

  - `:answers`: a model message to the operator's message that opened its turn.
  - `:follows`: a model message to the tool results it was written after.
  - `:result_of`: a tool result to the model message that asked for it.
  - `:reads` and `:writes`: a tool result to the file it touched.
  - `:supersedes`: a later read or change of a file to an earlier read of it.
  - `:about`: a decision to the model message whose request it answered.
  - `:ruled`: a tool result to the decision that let it run or refused it.
  """

  @type vertex :: {:entry, non_neg_integer()} | {:file, String.t()} | {:decision, non_neg_integer()}

  @doc "Builds the graph of a Session, with the thread's decisions if given."
  @spec build(struct(), [map()]) :: Multigraph.t()
  def build(session, decisions \\ []) do
    messages = for entry <- session.thread.entries, entry.kind == :ai_message, do: entry
    requests = requests(messages)

    Multigraph.new(type: :directed)
    |> add_messages(messages)
    |> add_turn_lines(messages)
    |> add_tool_lines(messages, requests)
    |> add_file_lines(messages, requests)
    |> add_decisions(decisions, messages, requests)
  end

  @doc "Every point that `vertex` rests on, directly or through other points."
  @spec rests_on(Multigraph.t(), vertex()) :: [vertex()]
  def rests_on(graph, vertex), do: graph |> Multigraph.reachable([vertex]) |> List.delete(vertex)

  @doc "The lines leaving `vertex`, as `{label, target}`."
  @spec lines_from(Multigraph.t(), vertex()) :: [{atom(), vertex()}]
  def lines_from(graph, vertex), do: for(edge <- Multigraph.out_edges(graph, vertex), do: {edge.label, edge.v2})

  @doc "Reads of files that a later read or change has made stale, as entry numbers."
  @spec superseded(Multigraph.t()) :: [non_neg_integer()]
  def superseded(graph) do
    for(%{label: :supersedes, v2: {:entry, seq}} <- Multigraph.edges(graph), do: seq) |> Enum.uniq() |> Enum.sort()
  end

  @doc "Whether the graph has no cycles, which it has by construction."
  @spec acyclic?(Multigraph.t()) :: boolean()
  def acyclic?(graph), do: Multigraph.is_acyclic?(graph)

  @doc "The graph as a Mermaid diagram, later points above the points they rest on."
  @spec to_mermaid(Multigraph.t()) :: String.t()
  def to_mermaid(graph) do
    vertices = Enum.sort_by(Multigraph.vertices(graph), &order/1)

    nodes = for vertex <- vertices, do: "  #{node_id(vertex)}#{shape(vertex, label(graph, vertex))}"

    edges =
      for edge <- Enum.sort_by(Multigraph.edges(graph), &{order(&1.v1), order(&1.v2)}) do
        "  #{node_id(edge.v1)} -->|#{edge.label}| #{node_id(edge.v2)}"
      end

    Enum.join(["graph BT"] ++ nodes ++ edges, "\n")
  end

  defp add_messages(graph, messages) do
    Enum.reduce(messages, graph, fn entry, acc ->
      Multigraph.add_vertex(acc, {:entry, entry.seq}, describe(entry))
    end)
  end

  defp add_turn_lines(graph, messages) do
    messages
    |> Enum.group_by(& &1.refs[:run_id])
    |> Enum.reduce(graph, fn {_run, entries}, acc ->
      user = Enum.find(entries, &(&1.payload["role"] == "user"))

      {acc, _since} =
        Enum.reduce(entries, {acc, []}, fn entry, {acc, since} ->
          case entry.payload["role"] do
            "assistant" ->
              acc = if user, do: line(acc, entry, user, :answers), else: acc
              {Enum.reduce(since, acc, &line(&2, entry, &1, :follows)), []}

            "tool" ->
              {acc, [entry | since]}

            _other ->
              {acc, since}
          end
        end)

      acc
    end)
  end

  defp add_tool_lines(graph, messages, requests) do
    Enum.reduce(messages, graph, fn entry, acc ->
      with "tool" <- entry.payload["role"],
           %{entry: asked} <- requests[entry.payload["tool_call_id"]] do
        line(acc, entry, asked, :result_of)
      else
        _none -> acc
      end
    end)
  end

  defp add_file_lines(graph, messages, requests) do
    touches =
      for entry <- messages,
          entry.payload["role"] == "tool",
          kind = touch(entry.payload["name"]),
          path = touched_path(entry, requests),
          is_binary(path) and kind != nil do
        %{entry: entry, kind: kind, path: path, ok?: get_in(entry.payload, ["metadata", "status"]) != "error"}
      end

    graph =
      Enum.reduce(touches, graph, fn touch, acc ->
        acc
        |> Multigraph.add_vertex({:file, touch.path}, touch.path)
        |> Multigraph.add_edge({:entry, touch.entry.seq}, {:file, touch.path}, label: touch.kind)
      end)

    touches
    |> Enum.filter(& &1.ok?)
    |> Enum.group_by(& &1.path)
    |> Enum.reduce(graph, fn {_path, list}, acc ->
      for later <- list, earlier <- list, earlier.kind == :reads, earlier.entry.seq < later.entry.seq, reduce: acc do
        acc -> line(acc, later.entry, earlier.entry, :supersedes)
      end
    end)
  end

  defp add_decisions(graph, decisions, messages, requests) do
    results =
      for entry <- messages, entry.payload["role"] == "tool", into: %{}, do: {entry.payload["tool_call_id"], entry}

    decisions
    |> Enum.with_index(1)
    |> Enum.reduce(graph, fn {decision, n}, acc ->
      vertex = {:decision, n}
      acc = Multigraph.add_vertex(acc, vertex, "#{decision.answer} #{decision.tool} by #{decision.by}")

      acc =
        case requests[decision.tool_call_id] do
          %{entry: asked} -> Multigraph.add_edge(acc, vertex, {:entry, asked.seq}, label: :about)
          nil -> acc
        end

      case results[decision.tool_call_id] do
        nil -> acc
        result -> Multigraph.add_edge(acc, {:entry, result.seq}, vertex, label: :ruled)
      end
    end)
  end

  defp requests(messages) do
    for entry <- messages, call <- entry.payload["tool_calls"] || [], into: %{} do
      {call["id"], %{entry: entry, name: call["name"], arguments: call["arguments"] || %{}}}
    end
  end

  defp touched_path(entry, requests) do
    from_result = get_in(entry.payload, ["output", "path"])
    from_request = get_in(requests, [entry.payload["tool_call_id"], :arguments, "path"])
    normalize(from_result || from_request)
  end

  defp normalize(path) when is_binary(path), do: Path.relative_to(Path.expand(path, "/"), "/")
  defp normalize(_other), do: nil

  defp touch("read_file"), do: :reads
  defp touch(name) when name in ["write_file", "edit_file"], do: :writes
  defp touch(_other), do: nil

  defp line(graph, from, to, label), do: Multigraph.add_edge(graph, {:entry, from.seq}, {:entry, to.seq}, label: label)

  defp describe(entry) do
    case entry.payload["role"] do
      "user" -> "operator: " <> clip(text(entry))
      "assistant" -> "model: " <> clip(assistant_text(entry))
      "tool" -> "#{entry.payload["name"]}: " <> clip(result_text(entry))
      other -> to_string(other)
    end
  end

  defp assistant_text(entry) do
    calls = Enum.map_join(entry.payload["tool_calls"] || [], ", ", &"asks #{&1["name"]}")
    [text(entry), calls] |> Enum.reject(&(&1 == "")) |> Enum.join(" / ")
  end

  defp result_text(entry) do
    case entry.payload["output"] do
      %{"path" => path} -> path
      %{"error" => %{"message" => message}} -> "refused or failed: " <> message
      %{"command" => command} -> command
      _other -> "result"
    end
  end

  defp text(entry) do
    case entry.payload["content"] do
      text when is_binary(text) -> text
      parts when is_list(parts) -> Enum.map_join(parts, " ", &to_string(&1["text"] || ""))
      _other -> ""
    end
  end

  defp clip(text), do: text |> String.replace(~r/\s+/, " ") |> String.slice(0, 48)

  defp label(graph, vertex) do
    case Multigraph.vertex_labels(graph, vertex) do
      [label | _rest] -> to_string(label)
      _none -> inspect(vertex)
    end
  end

  defp order({:entry, seq}), do: {0, seq}
  defp order({:decision, n}), do: {1, n}
  defp order({:file, path}), do: {2, path}

  defp node_id({:entry, seq}), do: "e#{seq}"
  defp node_id({:decision, n}), do: "d#{n}"

  defp node_id({:file, path}),
    do: "f" <> (:crypto.hash(:sha256, path) |> Base.encode16(case: :lower) |> binary_part(0, 6))

  defp shape({:entry, seq}, label), do: "[\"#{seq} #{escape(label)}\"]"
  defp shape({:decision, _n}, label), do: "{{\"#{escape(label)}\"}}"
  defp shape({:file, _path}, label), do: "[(\"#{escape(label)}\")]"

  defp escape(text), do: text |> String.replace("\"", "'") |> String.replace(~r/[\[\]{}|<>]/, " ")
end

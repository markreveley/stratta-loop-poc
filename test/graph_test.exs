defmodule Stratta.Loop.GraphTest do
  use Stratta.Loop.Case

  alias Stratta.Loop.{Graph, Thread}

  defp read(path), do: {"read_file", %{path: path}}
  defp edit(path, old, new), do: {"edit_file", %{path: path, old_text: old, new_text: new}}

  defp entries(graph, speaker) do
    for {:entry, seq} = vertex <- Multigraph.vertices(graph),
        Enum.any?(Multigraph.vertex_labels(graph, vertex), &String.starts_with?(&1, speaker <> ": ")),
        do: seq
  end

  setup %{dir: dir, key: key} do
    File.write!(Path.join(dir, "notes.txt"), "first line\n")

    script = [
      {:tools, "Reading.", [read("notes.txt")]},
      {:tools, "Changing.", [edit("notes.txt", "first", "second")]},
      {:tools, "Checking.", [read("notes.txt")]},
      "It now says second line."
    ]

    id = start_thread(dir, key, script)
    run_turn(id, "Change first to second in notes.txt.")
    {:ok, id: id, graph: Stratta.Loop.graph(id), snapshot: Thread.snapshot(id)}
  end

  test "the record is a graph with no cycle", %{graph: graph} do
    assert Graph.acyclic?(graph)
    assert Multigraph.num_vertices(graph) > 8
  end

  test "files are joined to the results that read and wrote them", %{graph: graph} do
    file = {:file, "notes.txt"}
    labels = for edge <- Multigraph.in_edges(graph, file), do: edge.label
    assert Enum.sort(labels) == [:reads, :reads, :writes]
  end

  test "an older read of a file that was read again is marked superseded", %{graph: graph} do
    assert [older] = Graph.superseded(graph)
    reads = for edge <- Multigraph.in_edges(graph, {:file, "notes.txt"}), edge.label == :reads, do: elem(edge.v1, 1)
    assert older == Enum.min(reads)
  end

  test "a decision points at the message that asked and at the result it allowed", %{graph: graph, snapshot: snapshot} do
    assert length(snapshot.decisions) == 3
    decisions = for {:decision, _n} = vertex <- Multigraph.vertices(graph), do: vertex
    assert length(decisions) == 3

    for decision <- decisions do
      assert [{:about, {:entry, _seq}}] = Graph.lines_from(graph, decision)
      assert [%{label: :ruled, v1: {:entry, _result}}] = Multigraph.in_edges(graph, decision)
    end
  end

  test "the final answer rests on the request, the file and every decision", %{graph: graph} do
    final = graph |> entries("model") |> Enum.max()
    rests_on = Graph.rests_on(graph, {:entry, final})

    assert {:file, "notes.txt"} in rests_on
    assert {:entry, graph |> entries("operator") |> Enum.min()} in rests_on
    assert Enum.count(rests_on, &match?({:decision, _n}, &1)) == 3
  end

  test "the graph can be drawn", %{graph: graph} do
    mermaid = Graph.to_mermaid(graph)
    assert String.starts_with?(mermaid, "graph BT")
    assert mermaid =~ "notes.txt"
    assert mermaid =~ "supersedes"
  end
end

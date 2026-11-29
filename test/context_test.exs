defmodule Stratta.Loop.ContextTest do
  use Stratta.Loop.Case

  alias Stratta.Loop.Context.{Instructions, Shaping}
  alias Stratta.Loop.Thread

  defp read(path), do: {"read_file", %{path: path}}
  defp tool_messages(messages), do: Enum.filter(messages, &(&1.role == :tool))
  defp stub(message), do: message |> text() |> JSON.decode!()
  defp stub?(message), do: match?({:ok, %{"status" => "set_aside"}}, message |> text() |> JSON.decode())

  describe "instructions" do
    test "are built from named parts in a fixed order, the part that changes most last", %{dir: dir} do
      File.write!(Path.join(dir, "AGENTS.md"), "Run mix test before you finish.\n")
      built = Instructions.build(dir, extra: "Answer briefly.", today: ~D[2026-11-29])

      assert Enum.map(built.parts, & &1.name) == ~w(role rules project thread environment)
      assert built.text =~ "Run mix test before you finish."
      assert built.text =~ "Answer briefly."
      assert Enum.sum(Enum.map(built.parts, & &1.bytes)) + 2 * (length(built.parts) - 1) == byte_size(built.text)
    end

    test "the same folder on the same day gives the same text, and a changed project file changes one part", %{dir: dir} do
      File.write!(Path.join(dir, "AGENTS.md"), "Rule one.\n")
      first = Instructions.build(dir, today: ~D[2026-11-29])
      assert first == Instructions.build(dir, today: ~D[2026-11-29])

      File.write!(Path.join(dir, "AGENTS.md"), "Rule two.\n")
      second = Instructions.build(dir, today: ~D[2026-11-29])

      assert second.digest != first.digest
      changed = for {a, b} <- Enum.zip(first.parts, second.parts), a.sha != b.sha, do: a.name
      assert changed == ["project"]
    end

    test "a folder with no project file has no project part", %{dir: dir} do
      assert Enum.map(Instructions.build(dir).parts, & &1.name) == ~w(role rules environment)
    end

    test "a thread says when its instructions changed, by part", %{dir: dir, key: key} do
      id = start_thread(dir, key, ["One.", "Two.", "Three."])
      assert [%{"parts" => parts}] = id |> run_turn("first") |> of_kind("instructions")
      assert Enum.map(parts, & &1["name"]) == ~w(role rules environment)

      assert [] = id |> run_turn("second") |> of_kind("instructions")

      File.write!(Path.join(dir, "AGENTS.md"), "A new rule.\n")
      assert [%{"parts" => parts}] = id |> run_turn("third") |> of_kind("instructions")
      assert "project" in Enum.map(parts, & &1["name"])
      assert text(hd(seen(key, 3))) =~ "A new rule."
    end
  end

  describe "shaping" do
    setup %{dir: dir} do
      File.write!(Path.join(dir, "big.txt"), String.duplicate("alpha beta gamma delta\n", 60))
      File.write!(Path.join(dir, "other.txt"), String.duplicate("one two three four\n", 60))
      :ok
    end

    test "under the budget, every message is sent as it is and no step runs", %{dir: dir, key: key} do
      id = start_thread(dir, key, [{:tools, [read("big.txt")]}, {:tools, [read("big.txt")]}, "Done."])
      events = run_turn(id, "Read it twice.")

      assert [[], [], []] = events |> of_kind("context_assembly") |> Enum.map(& &1["steps"])
      refute Enum.any?(tool_messages(seen(key, 3)), &stub?/1)
    end

    test "over the budget, an older read of the same file becomes a stub and the newest stays", %{dir: dir, key: key} do
      budget = %{soft_bytes: 1_500, keep_recent: 1, stub_over_bytes: 200}
      id = start_thread(dir, key, [{:tools, [read("big.txt")]}, {:tools, [read("big.txt")]}, "Done."], budget: budget)
      events = run_turn(id, "Read it twice.")

      assert [older, newest] = tool_messages(seen(key, 3))
      assert %{"status" => "set_aside", "tool" => "read_file", "entry" => entry, "note" => note} = stub(older)
      assert note =~ "superseded by a later read of big.txt"
      assert text(newest) =~ "alpha beta gamma delta"

      assert [_first, _second, third] = of_kind(events, "context_assembly")
      assert [%{"id" => "supersede-reads", "stubbed" => [^entry], "saved_bytes" => saved}, kept] = third["steps"]
      assert %{"id" => "stub-old-results", "stubbed" => []} = kept
      assert saved > 1_000
      assert third["bytes"] < Shaping.bytes(seen(key, 3)) + saved + 1
    end

    test "shaping removes no message, and the conversation itself is not changed", %{dir: dir, key: key} do
      budget = %{soft_bytes: 1_500, keep_recent: 1, stub_over_bytes: 200}

      script = [
        {:tools, [read("big.txt")]},
        {:tools, [read("other.txt")]},
        {:tools, [read("big.txt")]},
        "Done.",
        "Again."
      ]

      id = start_thread(dir, key, script, budget: budget)
      run_turn(id, "Read them.")

      assert Enum.map(seen(key, 4), & &1.role) == [
               :system,
               :user,
               :assistant,
               :tool,
               :assistant,
               :tool,
               :assistant,
               :tool
             ]

      assert [true, true, false] = seen(key, 4) |> tool_messages() |> Enum.map(&stub?/1)

      Thread.stop(id)
      id = start_thread(dir, key <> "-wide", ["Again."], id: id, budget: %{soft_bytes: 1_000_000})
      run_turn(id, "And now?")
      refute Enum.any?(tool_messages(seen(key <> "-wide", 1)), &stub?/1)
    end

    test "a result that was set aside can be read back by its entry number", %{dir: dir, key: key} do
      budget = %{soft_bytes: 1_500, keep_recent: 1, stub_over_bytes: 200}

      recall = fn seen ->
        entry = seen.messages |> tool_messages() |> Enum.find(&stub?/1) |> stub() |> Map.fetch!("entry")
        {:tools, [{"recall_entry", %{entry: entry}}]}
      end

      id =
        start_thread(dir, key, [{:tools, [read("big.txt")]}, {:tools, [read("other.txt")]}, recall, "Done."],
          budget: budget
        )

      events = run_turn(id, "Read both, then go back to the first.")

      assert [_big, _other, recalled] = of_type(events, :tool_result)
      assert recalled.payload["status"] == "completed"
      assert JSON.encode!(recalled.payload) =~ "alpha beta gamma delta"

      assert [%{"answer" => "allow", "tool" => "recall_entry"}] =
               events |> of_kind("decision") |> Enum.filter(&(&1["tool"] == "recall_entry"))
    end

    test "the steps are functions of their input alone", %{dir: dir, key: key} do
      id = start_thread(dir, key, [{:tools, [read("big.txt")]}, {:tools, [read("big.txt")]}, "Done."])
      run_turn(id, "Read it twice.")
      messages = seen(key, 3)
      budget = %{soft_bytes: 1_500, keep_recent: 1, stub_over_bytes: 200}

      assert Shaping.supersede_reads(messages, budget) == Shaping.supersede_reads(messages, budget)
      {shaped, %{stubbed: [_one]}} = Shaping.supersede_reads(messages, budget)
      assert {^shaped, %{stubbed: [], saved_bytes: 0}} = Shaping.supersede_reads(shaped, budget)
      assert length(shaped) == length(messages)
    end
  end

  describe "the record of a model call's context" do
    test "names the entries that went in, and differs between calls", %{dir: dir, key: key} do
      File.write!(Path.join(dir, "a.txt"), "a\n")
      id = start_thread(dir, key, [{:tools, [read("a.txt")]}, "Done."])
      events = run_turn(id, "Read a.")

      assert [first, second] = of_kind(events, "context_assembly")
      assert first["model_call"] == 1 and second["model_call"] == 2
      assert first["messages"] == 2 and second["messages"] == 4
      assert length(second["included"]) > length(first["included"])
      assert first["digest"] != second["digest"]
      assert second["by_role"]["tool"] > 0

      assert [%{"model_call" => 1}, %{"model_call" => 2}] = Stratta.Loop.context(id)
    end

    test "a turn that failed is left out of the next call, and the record says why", %{dir: dir, key: key} do
      id = start_thread(dir, key, [{:error, "the provider is down"}, "Back."])
      assert %{type: :turn_failed} = List.last(run_turn(id, "First try."))

      events = run_turn(id, "Second try.")
      assert [%{"excluded" => excluded}] = of_kind(events, "context_assembly")
      assert excluded != []
      assert Enum.map(seen(key, 2), & &1.role) == [:system, :user]
      assert text(List.last(seen(key, 2))) == "Second try."
    end
  end
end

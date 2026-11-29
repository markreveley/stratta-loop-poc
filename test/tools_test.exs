defmodule Stratta.Loop.ToolsTest do
  use Stratta.Loop.Case, async: true

  alias Stratta.Loop.Tools.{EditFile, ListFiles, ReadFile, RecallEntry, RunCommand, Search, WriteFile}

  defp run(tool, params, dir, extra \\ %{}) do
    Jido.Exec.run(tool, params, %{stratta: Map.merge(%{cwd: dir}, extra)})
  end

  defp message({:error, error}), do: Exception.message(error)

  describe "list_files" do
    test "lists files relative to the folder, in order, without build output or version control", %{dir: dir} do
      for path <- ["b.txt", "lib/a.ex", ".git/config", "_build/x.beam", "deps/d/mix.exs"] do
        File.mkdir_p!(Path.dirname(Path.join(dir, path)))
        File.write!(Path.join(dir, path), "x")
      end

      assert {:ok, %{files: ["b.txt", "lib/a.ex"], count: 2, truncated: false}} = run(ListFiles, %{}, dir)
      assert {:ok, %{files: ["lib/a.ex"]}} = run(ListFiles, %{path: "lib"}, dir)
    end

    test "refuses a folder outside the workspace", %{dir: dir} do
      assert message(run(ListFiles, %{path: "/etc"}, dir)) =~ "outside the thread's folder"
    end
  end

  describe "read_file" do
    test "returns the text and which lines it is", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "one\ntwo\nthree")

      assert {:ok, %{path: "a.txt", text: "one\ntwo\nthree", first_line: 1, last_line: 3, total_lines: 3}} =
               run(ReadFile, %{path: "a.txt"}, dir)

      assert {:ok, %{text: "two", first_line: 2, last_line: 2}} =
               run(ReadFile, %{path: "a.txt", offset: 2, limit: 1}, dir)
    end

    test "returns no more than its byte limit, and says how far it got", %{dir: dir} do
      File.write!(Path.join(dir, "big.txt"), Enum.map_join(1..2_000, "\n", &"line #{&1} #{String.duplicate("x", 40)}"))

      assert {:ok, %{text: text, last_line: last, total_lines: 2_000}} = run(ReadFile, %{path: "big.txt"}, dir)
      assert byte_size(text) <= 24_000
      assert last < 2_000
      assert {:ok, %{first_line: first}} = run(ReadFile, %{path: "big.txt", offset: last + 1}, dir)
      assert first == last + 1
    end

    test "fails plainly for a missing file, a folder and a file that is not text", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "lib"))
      File.write!(Path.join(dir, "blob.bin"), <<255, 254, 0, 1>>)

      assert message(run(ReadFile, %{path: "nope.txt"}, dir)) =~ "nope.txt is not a file"
      assert message(run(ReadFile, %{path: "lib"}, dir)) =~ "lib is not a file"
      assert message(run(ReadFile, %{path: "blob.bin"}, dir)) =~ "not a text file"
    end

    test "refuses a file outside the workspace, through a link too", %{dir: dir, root: root} do
      File.write!(Path.join(root, "secret.txt"), "secret")
      File.ln_s!(Path.join(root, "secret.txt"), Path.join(dir, "innocent.txt"))

      assert message(run(ReadFile, %{path: "../secret.txt"}, dir)) =~ "outside the thread's folder"
      assert message(run(ReadFile, %{path: "innocent.txt"}, dir)) =~ "outside the thread's folder"
    end
  end

  describe "search" do
    test "finds matching lines with their file and line number", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "lib"))
      File.write!(Path.join(dir, "lib/a.ex"), "defmodule A do\n  def hello, do: :world\nend\n")
      File.write!(Path.join(dir, "notes.md"), "say hello\n")

      assert {:ok, %{matches: matches, count: 2, truncated: false}} = run(Search, %{pattern: "hello"}, dir)
      assert [%{path: "lib/a.ex", line: 2, text: "  def hello, do: :world"}, %{path: "notes.md", line: 1}] = matches
      assert {:ok, %{count: 1, truncated: true}} = run(Search, %{pattern: "hello", max_results: 1}, dir)
    end

    test "fails plainly for a pattern that is not a regular expression", %{dir: dir} do
      assert message(run(Search, %{pattern: "("}, dir)) =~ "not a valid regular expression"
    end
  end

  describe "write_file" do
    test "creates a file and the folders above it", %{dir: dir} do
      assert {:ok, %{path: "docs/new.md", created: true, bytes: 5}} =
               run(WriteFile, %{path: "docs/new.md", content: "hello"}, dir)

      assert File.read!(Path.join(dir, "docs/new.md")) == "hello"
    end

    test "says what it would change before it runs, and changes nothing by saying so", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "old")
      effect = WriteFile.effect(%{path: "a.txt", content: "new"}, dir)

      assert %{kind: :edit, title: "Write a.txt", diffs: [%{old: "old", new: "new"}]} = effect

      assert %{title: "Create b.txt", diffs: [%{old: "", new: "x"}]} =
               WriteFile.effect(%{path: "b.txt", content: "x"}, dir)

      assert File.read!(Path.join(dir, "a.txt")) == "old"
      refute File.exists?(Path.join(dir, "b.txt"))
    end

    test "refuses to write outside the workspace even when called directly", %{dir: dir, root: root} do
      assert message(run(WriteFile, %{path: "../escaped.txt", content: "x"}, dir)) =~ "outside the thread's folder"
      refute File.exists?(Path.join(root, "escaped.txt"))
    end
  end

  describe "edit_file" do
    test "replaces text that occurs exactly once", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "alpha beta gamma")

      assert {:ok, %{path: "a.txt", replaced: 1}} =
               run(EditFile, %{path: "a.txt", old_text: "beta", new_text: "BETA"}, dir)

      assert File.read!(Path.join(dir, "a.txt")) == "alpha BETA gamma"
    end

    test "changes nothing when the text is missing or occurs more than once", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "one two one")

      assert message(run(EditFile, %{path: "a.txt", old_text: "three", new_text: "x"}, dir)) =~ "old_text was not found"
      assert message(run(EditFile, %{path: "a.txt", old_text: "one", new_text: "x"}, dir)) =~ "occurs 2 times"
      assert File.read!(Path.join(dir, "a.txt")) == "one two one"
    end

    test "describes the change as the whole file before and after", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "alpha beta")
      effect = EditFile.effect(%{path: "a.txt", old_text: "beta", new_text: "BETA"}, dir)
      assert %{kind: :edit, diffs: [%{old: "alpha beta", new: "alpha BETA"}]} = effect
      assert %{diffs: []} = EditFile.effect(%{path: "a.txt", old_text: "missing", new_text: "x"}, dir)
    end
  end

  describe "run_command" do
    test "returns the exit status and the output, errors included", %{dir: dir} do
      assert {:ok, %{exit_status: 0, output: "hi\n", timed_out: false}} = run(RunCommand, %{command: "echo hi"}, dir)
      assert {:ok, %{exit_status: 3, output: "oops\n"}} = run(RunCommand, %{command: "echo oops >&2; exit 3"}, dir)
    end

    test "runs in the thread's folder", %{dir: dir} do
      assert {:ok, %{output: output}} = run(RunCommand, %{command: "pwd"}, dir)
      assert String.trim(output) == Stratta.Loop.Workspace.real(dir)
    end

    test "stops a command that runs past its time limit", %{dir: dir} do
      assert {:ok, %{timed_out: true, exit_status: nil}} = run(RunCommand, %{command: "sleep 5", timeout_ms: 200}, dir)
    end

    test "keeps the start and the end of long output", %{dir: dir} do
      assert {:ok, %{output: output}} = run(RunCommand, %{command: "seq 1 20000"}, dir)
      assert byte_size(output) < 30_000
      assert String.starts_with?(output, "1\n2\n")
      assert String.ends_with?(output, "20000\n")
      assert output =~ "bytes left out"
    end
  end

  describe "recall_entry" do
    test "returns an entry that was set aside, and says so when there is none", %{dir: dir} do
      table = :ets.new(:entries, [:set, :public])
      :ets.insert(table, {7, %{"name" => "read_file", "output" => %{"text" => "the original"}}})

      assert {:ok, %{entry: 7, tool: "read_file", result: %{"text" => "the original"}}} =
               run(RecallEntry, %{entry: 7}, dir, %{entries: table})

      assert message(run(RecallEntry, %{entry: 8}, dir, %{entries: table})) =~ "entry 8 was not set aside"
      assert message(run(RecallEntry, %{entry: 7}, dir)) =~ "keeps no set-aside entries"
    end
  end

  test "every tool tells the model what it is for and what each argument means" do
    {:ok, definitions} = Jido.AI.Toolset.definitions(Stratta.Loop.Agent.explain().tools)

    assert Enum.map(definitions, & &1.name) ==
             ~w(list_files read_file search edit_file write_file run_command recall_entry)

    for definition <- definitions do
      assert String.length(definition.description) > 20
      schema = JSON.encode!(definition.parameter_schema)
      assert schema =~ "description", "#{definition.name} has an argument with no description"
    end
  end
end

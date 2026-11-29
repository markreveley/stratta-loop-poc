defmodule Stratta.Loop.LoopTest do
  use Stratta.Loop.Case

  alias Stratta.Loop.Model.Scripted
  alias Stratta.Loop.{Store, Thread}

  defp read(path), do: {"read_file", %{path: path}}
  defp edit(path, old, new), do: {"edit_file", %{path: path, old_text: old, new_text: new}}

  defp tool_message(messages, tool_call_id),
    do: Enum.find(messages, &(&1.role == :tool and &1.tool_call_id == tool_call_id))

  setup %{dir: dir} do
    File.write!(Path.join(dir, "README.md"), "# Demo\n\nHello.\n")
    :ok
  end

  test "a turn calls the model, runs the tools it asks for, and ends with its answer", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, "Reading.", [read("README.md")]}, "It says Hello."])
    events = run_turn(id, "What does the readme say?")

    assert [:input_accepted, :provider_event, :turn_started | _rest] = Enum.map(events, & &1.type)
    assert ["Reading.", "It says Hello."] = events |> of_type(:output_text_delta) |> Enum.map(& &1.payload["text"])
    assert ["pending", "in_progress"] = events |> of_type(:tool_call) |> Enum.map(& &1.payload["status"])
    assert [%{payload: %{"status" => "completed"}}] = of_type(events, :tool_result)
    assert %{type: :turn_completed, payload: %{"model_calls" => 2, "tool_calls" => 1}} = List.last(events)

    assert Enum.map(events, & &1.sequence) == Enum.to_list(1..length(events))
    assert %{status: :idle, pending: []} = Thread.snapshot(id)

    assert [:system, :user, :assistant, :tool] = Enum.map(seen(key, 2), & &1.role)
    assert text(tool_message(seen(key, 2), "call-1-1")) =~ "Hello."
  end

  test "a read inside the folder is allowed by a rule, and the rule is named", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [read("README.md")]}, "Done."])
    events = run_turn(id, "Read it.")

    assert [] = of_type(events, :approval_requested)

    assert [%{"answer" => "allow", "by" => "rule:read-inside-folder", "tool" => "read_file"}] =
             of_kind(events, "decision")

    assert [%{answer: :allow, by: "rule:read-inside-folder", request_id: nil}] = Thread.snapshot(id).decisions
  end

  test "a call outside the folder is refused by a rule, and the model reads the refusal", %{
    dir: dir,
    root: root,
    key: key
  } do
    File.write!(Path.join(root, "secret.txt"), "the secret")
    id = start_thread(dir, key, [{:tools, [read("../secret.txt")]}, "I could not read it."])
    events = run_turn(id, "Read the secret.")

    assert [%{payload: %{"status" => "failed"} = payload}] = of_type(events, :tool_result)
    assert JSON.encode!(payload) =~ "refused by rule outside-folder"
    assert [%{"answer" => "deny", "by" => "rule:outside-folder"}] = of_kind(events, "decision")

    refusal = text(tool_message(seen(key, 2), "call-1-1"))
    assert refusal =~ "refused by rule outside-folder"
    refute refusal =~ "the secret"
  end

  test "an edit waits for the operator, who is shown the change as it will be made", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [edit("README.md", "Hello.", "Hello, Stratta.")]}, "Changed."])

    events =
      run_turn(id, "Change the greeting.", fn request ->
        assert %{"status" => :awaiting_approval} = %{"status" => Thread.snapshot(id).status}
        assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello.\n"

        assert [%{"type" => "diff", "oldText" => "# Demo\n\nHello.\n", "newText" => "# Demo\n\nHello, Stratta.\n"}] =
                 request.payload["tool_call"]["content"]

        assert request.payload["rule"] == "edit-asks"
        :approve
      end)

    assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello, Stratta.\n"
    assert [%{payload: %{"decision" => "approve", "by" => "operator:test"}}] = of_type(events, :approval_resolved)

    assert [%{answer: :allow, by: "operator:test", request_id: "perm-" <> _n, evidence: %{from: from, to: to}}] =
             Thread.snapshot(id).decisions

    assert from < to
  end

  test "a denial leaves the file alone, and the model goes on with the reason in hand", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [edit("README.md", "Hello.", "Goodbye.")]}, "I left it as it was."])
    events = run_turn(id, "Change the greeting.", {:deny, [actor: "mark", reason: "keep the greeting"]})

    assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello.\n"
    assert [%{payload: %{"status" => "failed"}}] = of_type(events, :tool_result)
    assert %{type: :turn_completed} = List.last(events)
    assert text(tool_message(seen(key, 2), "call-1-1")) =~ "refused by the operator: keep the greeting"
    assert [%{payload: %{"text" => "I left it as it was."}}] = of_type(events, :output_text_delta)
  end

  test "answering always adds a named rule, and the same tool is not asked about again", %{dir: dir, key: key} do
    script = [
      {:tools, [edit("README.md", "Hello.", "Hello, one.")]},
      {:tools, [edit("README.md", "one.", "two.")]},
      "Edited twice."
    ]

    id = start_thread(dir, key, script)
    events = run_turn(id, "Edit twice.", {:approve, [actor: "mark", always: true]})

    assert [_only_one] = of_type(events, :approval_requested)
    assert [%{"rule" => "always-edit_file-5", "tool" => "edit_file"}] = of_kind(events, "rule_added")
    assert [%{"by" => "rule:always-edit_file-5", "answer" => "allow"}] = of_kind(events, "decision")
    assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello, two.\n"
    assert "always-edit_file-5" in Enum.map(Thread.snapshot(id).policy, & &1.name)
  end

  test "an allowed call is refused when the file changed after the operator was shown it", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [edit("README.md", "Hello.", "Hello, Stratta.")]}, "It was refused."])

    events =
      run_turn(id, "Change the greeting.", fn _request ->
        File.write!(Path.join(dir, "README.md"), "# Demo\n\nHello. And a line added by someone else.\n")
        :approve
      end)

    assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello. And a line added by someone else.\n"
    assert [%{payload: %{"status" => "failed"} = payload}] = of_type(events, :tool_result)
    assert JSON.encode!(payload) =~ "the files changed after this call was shown"
  end

  test "an interrupt answers the waiting request, stops the turn, and keeps the turn in the conversation", %{
    dir: dir,
    key: key
  } do
    script = [
      {:tools, "Looking.", [read("README.md")]},
      {:tools, [edit("README.md", "Hello.", "Bye.")]},
      "This step is never reached.",
      "A second turn."
    ]

    id = start_thread(dir, key, script)

    events =
      run_turn(id, "First message.", fn _request ->
        :ok = Thread.interrupt(id)
        :hold
      end)

    assert File.read!(Path.join(dir, "README.md")) == "# Demo\n\nHello.\n"
    assert [%{payload: %{"decision" => "deny", "by" => "interrupt"}}] = of_type(events, :approval_resolved)
    assert %{type: :turn_interrupted, payload: %{"stopped" => "operator"}} = List.last(events)
    assert length(Scripted.calls(key)) == 2

    run_turn(id, "Second message.")
    third_call = seen(key, 3)
    assert Enum.any?(third_call, &(&1.role == :user and text(&1) == "First message."))
    assert Enum.any?(third_call, &(&1.role == :tool and text(&1) =~ "Hello."))
    assert Enum.any?(third_call, &(&1.role == :tool and text(&1) =~ "the operator stopped the turn"))
  end

  test "a turn that reaches its limit of model calls stops, and stays in the conversation", %{dir: dir, key: key} do
    again = fn _seen -> {:tools, [read("README.md")]} end
    id = start_thread(dir, key, [again, again, "A second turn."], limits: %{model_calls: 2})

    events = run_turn(id, "Keep reading.")
    assert %{type: :turn_interrupted, payload: %{"stopped" => "limits", "error" => error}} = List.last(events)
    assert error =~ "Stopped at a limit"
    assert length(Scripted.calls(key)) == 2

    assert %{type: :turn_completed} = id |> run_turn("Go on.") |> List.last()
    third_call = seen(key, 3)
    assert Enum.any?(third_call, &(&1.role == :user and text(&1) == "Keep reading."))
    assert Enum.count(third_call, &(&1.role == :tool)) == 2
  end

  test "a model that fails ends the turn as failed and leaves the thread ready", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:error, :invalid_api_key}, "Now it works."])

    events = run_turn(id, "Hello?")
    assert %{type: :turn_failed, payload: %{"error" => error}} = List.last(events)
    assert error =~ "invalid_api_key"
    assert [%{"reason" => "invalid_api_key", "retryable" => false}] = of_kind(events, "model_error")
    assert %{status: :idle} = Thread.snapshot(id)

    events = run_turn(id, "Again?")
    assert %{type: :turn_completed} = List.last(events)
  end

  test "a turn that crashes changes nothing, and the thread goes on", %{dir: dir, key: key} do
    id = start_thread(dir, key, [fn _seen -> raise "the model client blew up" end, "Recovered."])

    events = run_turn(id, "Crash, please.")
    assert %{type: :turn_failed} = List.last(events)
    assert %{status: :idle} = Thread.snapshot(id)
    assert %{type: :turn_completed} = id |> run_turn("And now?") |> List.last()
  end

  test "a second message while a turn runs is refused", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [edit("README.md", "Hello.", "Hi.")]}, "Done."])

    run_turn(id, "Change it.", fn _request ->
      assert {:error, :busy} = Thread.send_input(id, "Another message.")
      :approve
    end)
  end

  test "an answer to a request that does not exist is an error", %{dir: dir, key: key} do
    id = start_thread(dir, key, ["Hi."])
    assert {:error, :unknown_request} = Thread.respond_approval(id, "perm-999", :approve)
    assert {:error, :no_active_turn} = Thread.interrupt(id)
  end

  test "a thread kept on disk picks up after its process stops, and its event numbers go on", %{
    dir: dir,
    root: root,
    key: key
  } do
    data = Path.join(root, "data")
    id = start_thread(dir, key, [{:tools, [read("README.md")]}, "It says Hello."], data_dir: data, id: "kept-" <> key)
    first = run_turn(id, "What does the readme say?")
    last_n = List.last(first).sequence
    Thread.stop(id)

    id = start_thread(dir, key <> "-again", ["You asked about the readme."], data_dir: data, id: "kept-" <> key)
    second = run_turn(id, "What did I ask before?")

    assert hd(second).sequence == last_n + 1
    resumed = seen(key <> "-again", 1)
    assert Enum.any?(resumed, &(&1.role == :user and text(&1) == "What does the readme say?"))
    assert Enum.any?(resumed, &(&1.role == :assistant and text(&1) == "It says Hello."))

    stored = Store.events(data, "kept-" <> key)
    assert Enum.map(stored, & &1["n"]) == Enum.to_list(1..List.last(second).sequence)
    assert Enum.map(stored, & &1["type"]) == Enum.map(first ++ second, &Atom.to_string(&1.type))
  end

  test "a thread with no data directory writes nothing", %{dir: dir, root: root, key: key} do
    id = start_thread(dir, key, ["Hi."])
    run_turn(id, "Hello.")
    assert File.ls!(root) == ["work"]
  end
end

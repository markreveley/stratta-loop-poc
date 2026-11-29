if Stratta.LoopAdapter.executable() do
  defmodule Stratta.LoopFlowTest do
    use ExUnit.Case, async: false

    alias Stratta.{Providers, Threads, ThreadServer}

    @moduletag :loop

    setup do
      dir = Path.join(System.tmp_dir!(), "stratta-loop-flow-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      {_, 0} = System.cmd("git", ["init", "-q", "-b", "main"], cd: dir)
      {_, 0} = System.cmd("git", ["config", "user.email", "a@b.c"], cd: dir)
      {_, 0} = System.cmd("git", ["config", "user.name", "t"], cd: dir)
      File.write!(Path.join(dir, "README.md"), "# x\n")
      {_, 0} = System.cmd("git", ["add", "."], cd: dir)
      {_, 0} = System.cmd("git", ["-c", "user.email=a@b.c", "-c", "user.name=t", "commit", "-q", "-m", "init"], cd: dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, project} = Threads.add_project(dir)
      {:ok, project: project}
    end

    defp await_snapshot(fun, timeout \\ 30_000) do
      receive do
        {:thread, _, snap} -> if fun.(snap), do: snap, else: await_snapshot(fun, timeout)
      after
        timeout -> flunk("timed out waiting for thread snapshot")
      end
    end

    defp pending_approval(snap), do: Enum.find(snap.items, &(&1["kind"] == "approval" and &1["status"] == "pending"))
    defp ended?(snap), do: Enum.any?(snap.items, &(&1["kind"] == "turn_end"))

    defp answer_until_end(thread_id, decision, snap \\ nil) do
      snap = snap || await_snapshot(&(pending_approval(&1) != nil or ended?(&1)))

      case {pending_approval(snap), ended?(snap)} do
        {nil, true} ->
          snap

        {nil, false} ->
          answer_until_end(thread_id, decision)

        {approval, _ended} ->
          :ok = ThreadServer.respond_approval(thread_id, approval["request_id"], decision)
          answer_until_end(thread_id, decision, await_snapshot(&(pending_approval(&1) != approval)))
      end
    end

    test "the loop is listed as a provider and is ready" do
      assert %{name: "Stratta Loop"} = Providers.spec(:loop)
      assert Providers.ready?(Providers.statuses(refresh: true)[:loop])
    end

    test "approve an edit, see it in the timeline and the diff, then commit", %{project: project} do
      {:ok, thread} = Threads.create_thread(project, %{"provider" => "loop", "worktree" => "true"})
      Phoenix.PubSub.subscribe(Stratta.PubSub, ThreadServer.topic(thread["id"]))

      assert {:ok, :sent} = ThreadServer.send_input(thread["id"], "create a file")

      snap = await_snapshot(&(pending_approval(&1) != nil))
      approval = pending_approval(snap)
      assert approval["title"] == "Create STRATTA_DEMO.md"
      assert Enum.map(approval["options"], & &1["optionId"]) == ["allow-once", "allow-always", "reject-once"]

      tools = Enum.filter(snap.items, &(&1["kind"] == "tool"))
      assert Enum.map(tools, & &1["title"]) == ["List files in .", "Read README.md", "Create STRATTA_DEMO.md"]
      assert [%{"path" => path, "old" => "", "new" => new}] = List.last(tools)["diffs"]
      assert Path.basename(path) == "STRATTA_DEMO.md"
      assert new =~ "create a file"

      snap = answer_until_end(thread["id"], :approve, snap)

      assert Enum.any?(snap.items, &(&1["kind"] == "assistant" and &1["text"] =~ "STRATTA_DEMO.md"))
      assert Enum.all?(Enum.filter(snap.items, &(&1["kind"] == "tool")), &(&1["status"] == "completed"))
      assert [%{path: "STRATTA_DEMO.md"}] = Threads.diff(snap.thread)
      assert {:ok, _} = Threads.commit(snap.thread, "loop")
    end

    test "denying leaves the workspace clean and the model is told", %{project: project} do
      {:ok, thread} = Threads.create_thread(project, %{"provider" => "loop", "worktree" => "false"})
      Phoenix.PubSub.subscribe(Stratta.PubSub, ThreadServer.topic(thread["id"]))
      {:ok, :sent} = ThreadServer.send_input(thread["id"], "edit something")

      snap = answer_until_end(thread["id"], :deny)

      assert Enum.any?(snap.items, &(&1["kind"] == "approval" and &1["status"] == "denied"))
      assert Enum.any?(snap.items, &(&1["kind"] == "tool" and &1["status"] == "failed"))
      assert Threads.diff(Threads.get_thread(thread["id"])) == []
    end

    test "a second message continues the same conversation", %{project: project} do
      {:ok, thread} = Threads.create_thread(project, %{"provider" => "loop", "worktree" => "false"})
      Phoenix.PubSub.subscribe(Stratta.PubSub, ThreadServer.topic(thread["id"]))

      {:ok, :sent} = ThreadServer.send_input(thread["id"], "look around")
      await_snapshot(&ended?/1)
      {:ok, :sent} = ThreadServer.send_input(thread["id"], "look again")
      snap = await_snapshot(&(Enum.count(&1.items, fn i -> i["kind"] == "turn_end" end) == 2))

      assert Enum.count(snap.items, &(&1["kind"] == "user")) == 2
      assert Enum.count(snap.items, &(&1["kind"] == "tool")) >= 4
    end

    test "interrupting ends the turn as interrupted", %{project: project} do
      {:ok, thread} = Threads.create_thread(project, %{"provider" => "loop", "worktree" => "false"})
      Phoenix.PubSub.subscribe(Stratta.PubSub, ThreadServer.topic(thread["id"]))
      {:ok, :sent} = ThreadServer.send_input(thread["id"], "create a file")

      await_snapshot(&(pending_approval(&1) != nil))
      ThreadServer.interrupt(thread["id"])

      snap = await_snapshot(&ended?/1)
      assert Enum.find(snap.items, &(&1["kind"] == "turn_end"))["status"] == "interrupted"
      assert Threads.diff(Threads.get_thread(thread["id"])) == []
    end
  end
else
  IO.puts(:stderr, "loop provider tests NOT RUN: stratta-loop-acp was not found (set STRATTA_LOOP_ACP)")
end

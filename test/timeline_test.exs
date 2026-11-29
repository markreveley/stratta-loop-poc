defmodule Stratta.Loop.TimelineTest do
  @moduledoc """
  Folds a loop thread's events through Stratta's own timeline.

  `test/support/stratta_timeline.ex` is `core/lib/stratta/timeline.ex` from
  Stratta, byte for byte. If these tests pass, a thread run by the loop draws
  in Stratta's app and terminal client with no change to either.
  """

  use Stratta.Loop.Case

  alias Stratta.Loop.{Event, Thread}
  alias Stratta.Timeline

  @stratta_commit "d69b11f7f6a65cb916241e48880358f5b1abeee5"
  @timeline_sha256 "c92fd65c754b0afcfc665fce610b56a311b206313eef8f9f0883dea79961c506"

  defp fold(events, timeline \\ Timeline.new()) do
    Enum.reduce(events, timeline, fn
      %{type: :input_accepted} = event, acc -> Timeline.add_user(acc, event.turn_id, event.payload["text"])
      event, acc -> Timeline.apply_event(acc, Event.to_harness(event))
    end)
  end

  defp kinds(timeline), do: Enum.map(timeline.items, & &1["kind"])

  setup %{dir: dir} do
    File.write!(Path.join(dir, "README.md"), "# Demo\n\nHello.\n")
    :ok
  end

  test "the copy of Stratta's timeline is the file at the commit it names" do
    copy = File.read!(Path.join(__DIR__, "support/stratta_timeline.ex"))
    assert Base.encode16(:crypto.hash(:sha256, copy), case: :lower) == @timeline_sha256
    assert String.length(@stratta_commit) == 40
  end

  test "a turn with a read, an approved edit and an answer folds into the items Stratta draws", %{dir: dir, key: key} do
    script = [
      {:tools, "I will read the readme.", [{"read_file", %{path: "README.md"}}]},
      {:tools, "Now the change.",
       [{"edit_file", %{path: "README.md", old_text: "Hello.", new_text: "Hello, Stratta."}}]},
      "I changed the greeting."
    ]

    id = start_thread(dir, key, script)
    timeline = id |> run_turn("Change the greeting.") |> fold()

    assert kinds(timeline) == ~w(user assistant tool assistant tool approval assistant turn_end)

    assert [user, said, read, _now, edit, approval, answer, turn_end] = timeline.items
    assert %{"text" => "Change the greeting."} = user
    assert %{"text" => "I will read the readme."} = said
    assert %{"title" => "Read README.md", "tool_kind" => "read", "status" => "completed", "output" => output} = read
    assert output =~ "Hello."

    path = Path.join(Stratta.Loop.Workspace.real(dir), "README.md")
    change = %{"path" => path, "old" => "# Demo\n\nHello.\n", "new" => "# Demo\n\nHello, Stratta.\n"}

    assert %{"title" => "Edit README.md", "tool_kind" => "edit", "status" => "completed", "diffs" => [^change]} = edit
    assert %{"label" => "a", "status" => "approved", "title" => "Edit README.md", "diffs" => [^change]} = approval
    assert %{"text" => "I changed the greeting."} = answer
    assert {read["tool_call_id"], edit["tool_call_id"]} == {"call-1-1", "call-2-1"}
    assert %{"status" => "completed", "turn_id" => turn_id} = turn_end
    assert turn_id == user["turn_id"]
    assert Enum.uniq(Enum.map(timeline.items, & &1["id"])) == Enum.map(timeline.items, & &1["id"])
  end

  test "a request that is waiting is a pending approval with a letter, as Stratta names it", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [{"run_command", %{command: "echo hi"}}]}, "Ran it."])
    {:ok, turn_id} = Thread.send_input(id, "Run it.")

    waiting = collect_until_request(turn_id, [])
    timeline = fold(waiting)

    assert [%{"label" => "a", "status" => "pending", "title" => "Run: echo hi", "tool_kind" => "execute"}] =
             Timeline.pending_approvals(timeline)

    request = List.last(waiting)
    :ok = Thread.respond_approval(id, request.request_id, :deny, actor: "test")
    rest = collect(id, turn_id, :approve, [])
    timeline = fold(rest, timeline)

    assert [] = Timeline.pending_approvals(timeline)
    assert %{"status" => "denied"} = Enum.find(timeline.items, &(&1["kind"] == "approval"))
    assert %{"status" => "failed", "title" => "Run: echo hi"} = Enum.find(timeline.items, &(&1["kind"] == "tool"))
    assert %{"status" => "completed"} = List.last(timeline.items)
  end

  test "a turn the operator stops ends as interrupted in the timeline", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [{"run_command", %{command: "echo hi"}}]}, "Never said."])

    timeline =
      id
      |> run_turn("Run it.", fn _request ->
        Thread.interrupt(id)
        :hold
      end)
      |> fold()

    assert %{"kind" => "turn_end", "status" => "interrupted"} = List.last(timeline.items)
    assert %{"status" => "denied"} = Enum.find(timeline.items, &(&1["kind"] == "approval"))
  end

  test "a stored timeline of a loop thread loads again with nothing dangling", %{dir: dir, key: key} do
    id = start_thread(dir, key, [{:tools, [{"read_file", %{path: "README.md"}}]}, "Read."])
    timeline = id |> run_turn("Read it.") |> fold()

    reloaded = timeline.items |> JSON.encode!() |> JSON.decode!() |> Timeline.new() |> Timeline.close_dangling()
    assert kinds(reloaded) == kinds(timeline)
  end

  defp collect_until_request(turn_id, acc) do
    receive do
      {:stratta_loop_event, %{turn_id: ^turn_id, type: :approval_requested} = event} -> Enum.reverse([event | acc])
      {:stratta_loop_event, %{turn_id: ^turn_id} = event} -> collect_until_request(turn_id, [event | acc])
    after
      10_000 -> flunk("no permission request arrived")
    end
  end
end

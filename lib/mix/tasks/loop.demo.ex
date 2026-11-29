defmodule Mix.Tasks.Loop.Demo do
  @shortdoc "Runs one turn of the loop with the scripted demo model"

  @moduledoc """
  Runs one turn of a loop thread with the scripted demo model and prints what
  happened: the events, the decisions, what each model call was sent, and the
  thread's record as a graph.

      mix loop.demo "add a note about this request"
      mix loop.demo --dir /path/to/a/folder --answer deny "create a file"

  `--dir` is the folder the thread works in; without it a scratch folder is
  made. `--answer` says how permission requests are answered: `approve` (the
  default), `deny`, or `ask`, which reads y or n from the terminal.
  No model is called and nothing leaves the machine.
  """

  use Mix.Task

  alias Stratta.Loop
  alias Stratta.Loop.{Graph, Print}
  alias Stratta.Loop.Model.Demo

  @impl Mix.Task
  def run(args) do
    {opts, words, _invalid} = OptionParser.parse(args, strict: [dir: :string, answer: :string])
    Mix.Task.run("app.start")

    dir = opts[:dir] || scratch()
    text = if words == [], do: "Add a note about this request.", else: Enum.join(words, " ")
    id = "demo-" <> Integer.to_string(System.unique_integer([:positive]))

    {:ok, _pid} = Loop.start_thread(id: id, cwd: dir, model: Demo.model(), client: Demo, sink: self())
    Mix.shell().info("Thread #{id} in #{dir}\n")
    {:ok, _turn} = Loop.send_input(id, text)
    follow(id, opts[:answer] || "approve")

    snapshot = Loop.snapshot(id)
    Mix.shell().info("\nDecisions")
    for decision <- snapshot.decisions, do: Mix.shell().info("  " <> Print.decision(decision))
    Mix.shell().info("\nRecord graph (Mermaid)\n")
    Mix.shell().info(snapshot.session |> Graph.build(snapshot.decisions) |> Graph.to_mermaid())
  end

  defp follow(id, answer) do
    receive do
      {:stratta_loop_event, event} ->
        for line <- Print.event(event), do: Mix.shell().info(line)

        cond do
          event.type == :approval_requested ->
            Loop.respond_approval(id, event.request_id, decide(answer), actor: "demo")
            follow(id, answer)

          event.type in [:turn_completed, :turn_interrupted, :turn_failed] ->
            :ok

          true ->
            follow(id, answer)
        end
    after
      60_000 -> Mix.shell().error("no event for a minute; giving up")
    end
  end

  defp decide("approve"), do: :approve
  defp decide("deny"), do: :deny

  defp decide("ask") do
    if Mix.shell().yes?("          allow this?"), do: :approve, else: :deny
  end

  defp scratch do
    dir = Path.join(System.tmp_dir!(), "stratta-loop-demo-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "README.md"), "# Scratch project\n\nA folder made for the loop demo.\n")
    dir
  end
end

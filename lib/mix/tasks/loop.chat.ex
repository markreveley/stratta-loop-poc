defmodule Mix.Tasks.Loop.Chat do
  @shortdoc "Talks to a loop thread from the terminal"

  @moduledoc """
  A thread to type at. Each line is a turn; a permission request stops and
  asks.

      mix loop.chat --model anthropic:claude-sonnet-5-5 --dir /path/to/repo
      mix loop.chat --model demo --dir /tmp/scratch

  `--model` is a ReqLLM model name, and the provider's key is read from the
  environment (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`). `--model demo` uses the
  scripted demo model and calls nothing. `--data` names a folder to keep the
  thread in, and `--id` a thread to pick up from it.

  At the prompt, `/context` shows what the last model calls were sent,
  `/decisions` the answers given so far, `/graph` the record as a Mermaid
  diagram, and `/quit` ends.
  """

  use Mix.Task

  alias Stratta.Loop
  alias Stratta.Loop.{Graph, Print}
  alias Stratta.Loop.Model.Demo

  @impl Mix.Task
  def run(args) do
    {opts, _words, _invalid} =
      OptionParser.parse(args, strict: [model: :string, dir: :string, data: :string, id: :string])

    Mix.Task.run("app.start")
    {model, client} = if opts[:model] in [nil, "demo"], do: {Demo.model(), Demo}, else: {opts[:model], nil}
    id = opts[:id] || "chat-" <> Integer.to_string(System.os_time(:second))
    dir = Path.expand(opts[:dir] || File.cwd!())

    {:ok, _pid} = Loop.start_thread(id: id, cwd: dir, model: model, client: client, sink: self(), data_dir: opts[:data])
    Mix.shell().info("Thread #{id}, model #{model}, folder #{dir}. /quit to end.\n")
    prompt(id)
  end

  defp prompt(id) do
    case IO.gets("> ") do
      line when is_binary(line) -> command(id, String.trim(line))
      _closed -> :ok
    end
  end

  defp command(_id, "/quit"), do: :ok
  defp command(id, ""), do: prompt(id)

  defp command(id, "/context") do
    for assembly <- Loop.context(id), do: Mix.shell().info(inspect(assembly, pretty: true, limit: :infinity))
    prompt(id)
  end

  defp command(id, "/decisions") do
    for decision <- Loop.snapshot(id).decisions, do: Mix.shell().info(Print.decision(decision))
    prompt(id)
  end

  defp command(id, "/graph") do
    case Loop.graph(id) do
      nil -> Mix.shell().info("nothing yet")
      graph -> Mix.shell().info(Graph.to_mermaid(graph))
    end

    prompt(id)
  end

  defp command(id, text) do
    case Loop.send_input(id, text) do
      {:ok, _turn} -> follow(id)
      {:error, reason} -> Mix.shell().error("not sent: #{inspect(reason)}")
    end

    prompt(id)
  end

  defp follow(id) do
    receive do
      {:stratta_loop_event, event} ->
        for line <- Print.event(event), do: Mix.shell().info(line)

        cond do
          event.type == :approval_requested ->
            answer(id, event.request_id)
            follow(id)

          event.type in [:turn_completed, :turn_interrupted, :turn_failed] ->
            :ok

          true ->
            follow(id)
        end
    end
  end

  defp answer(id, request_id) do
    case IO.gets("          allow? [y]es, [n]o, [a]lways: ") |> to_string() |> String.trim() |> String.downcase() do
      "y" <> _rest -> Loop.respond_approval(id, request_id, :approve, actor: "terminal")
      "a" <> _rest -> Loop.respond_approval(id, request_id, :approve, actor: "terminal", always: true)
      _no -> Loop.respond_approval(id, request_id, :deny, actor: "terminal")
    end
  end
end

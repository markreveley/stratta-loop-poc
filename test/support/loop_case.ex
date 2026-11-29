defmodule Stratta.Loop.Case do
  @moduledoc """
  What the tests share: a scratch folder to work in, a thread that answers
  from a script, and a way to run a turn to its end while answering the
  permission requests it raises.
  """

  use ExUnit.CaseTemplate

  alias Stratta.Loop.Model.Scripted
  alias Stratta.Loop.Thread

  using do
    quote do
      import Stratta.Loop.Case
    end
  end

  setup do
    root = Path.join(System.tmp_dir!(), "stratta-loop-test-#{System.unique_integer([:positive])}")
    dir = Path.join(root, "work")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, dir: dir, root: root, key: "script-#{System.unique_integer([:positive])}"}
  end

  @doc "Starts a thread in `dir` whose model plays `script`. Returns the thread's id."
  def start_thread(dir, key, script, opts \\ []) do
    model = Scripted.play(key, script)
    id = Keyword.get(opts, :id, "thread-" <> key)

    {:ok, _pid} =
      Thread.start(Keyword.merge([id: id, cwd: dir, model: model, client: Scripted, sink: self()], opts))

    on_exit(fn ->
      case Registry.lookup(Stratta.Loop.Registry, id) do
        [{pid, _value}] -> DynamicSupervisor.terminate_child(Stratta.Loop.ThreadSupervisor, pid)
        [] -> :ok
      end
    end)

    id
  end

  @doc """
  Sends a message and collects the turn's events until it ends.

  `answer` decides each permission request: an atom answers them all, and a
  function is given the request's event and returns `:approve`, `:deny`,
  `{:approve, opts}` or `:hold`, which leaves the request unanswered.
  """
  def run_turn(id, text, answer \\ :approve) do
    {:ok, turn_id} = Thread.send_input(id, text)
    collect(id, turn_id, answer, [])
  end

  @doc "Collects events of a running turn until it ends."
  def collect(id, turn_id, answer, acc) do
    receive do
      {:stratta_loop_event, %{turn_id: ^turn_id} = event} ->
        acc = [event | acc]

        cond do
          event.type == :approval_requested ->
            respond(id, event, answer)
            collect(id, turn_id, answer, acc)

          event.type in [:turn_completed, :turn_interrupted, :turn_failed] ->
            Enum.reverse(acc)

          true ->
            collect(id, turn_id, answer, acc)
        end
    after
      10_000 -> flunk("the turn did not end; events so far: #{inspect(Enum.map(acc, & &1.type))}")
    end
  end

  defp respond(id, event, answer) when is_function(answer, 1), do: respond(id, event, answer.(event))
  defp respond(_id, _event, :hold), do: :ok
  defp respond(id, event, {decision, opts}), do: :ok = Thread.respond_approval(id, event.request_id, decision, opts)
  defp respond(id, event, decision), do: :ok = Thread.respond_approval(id, event.request_id, decision, actor: "test")

  @doc "The events of one type, in order."
  def of_type(events, type), do: Enum.filter(events, &(&1.type == type))

  @doc "The payloads of the provider events of one kind, in order."
  def of_kind(events, kind) do
    for %{type: :provider_event, payload: %{"kind" => ^kind} = payload} <- events, do: payload
  end

  @doc "The messages the scripted model was sent on its `n`-th call, counting from 1."
  def seen(key, n), do: key |> Scripted.calls() |> Enum.at(n - 1) |> Map.fetch!(:messages)

  @doc "The text of a message."
  def text(message), do: Enum.map_join(List.wrap(message.content), "", &to_string(&1.text || ""))
end

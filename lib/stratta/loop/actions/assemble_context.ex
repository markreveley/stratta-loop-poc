defmodule Stratta.Loop.Actions.AssembleContext do
  @moduledoc """
  Builds the messages of one model call, and records what went into them.

  It does what Jido's `ProjectConversation` does: it projects the Session's
  Thread into messages, puts the instructions first and any repair instruction
  last, and opens a `Jido.AI.Context`. Then it does two things more. It shapes
  the messages with `Stratta.Loop.Context.Shaping` when they are over the
  thread's budget, through `Jido.AI.Context.transform/3` so that each change
  has a name. And it reports the assembly: which Thread entries went in, which
  were left out and why, what each shaping step did, and the size of the
  result.
  """

  alias Jido.AI.Context, as: ModelContext
  alias Jido.AI.Thread.Projection
  alias Jido.Joi
  alias Stratta.Loop.Context.{Assembly, Shaping}
  alias Stratta.Loop.Gate

  use Jido.Action,
    id: "stratta/loop/actions/assemble-context",
    vsn: 1,
    name: "stratta_loop_assemble_context",
    description: "Project the Session into one model request and record the assembly",
    schema: Joi.map(),
    output_schema: Joi.map()

  @impl Jido.Action
  def run(%{turn: turn}, context) do
    budget = Shaping.budget(context)

    with {:ok, session} <- Jido.Session.decode(turn.session),
         {:ok, projection} <- Projection.context(session, turn.context_window),
         {:ok, composed} <- compose(projection.context, turn),
         {:ok, open} <- ModelContext.new(composed, metadata: metadata(session, projection, turn)),
         {:ok, shaped, steps} <- shape(open, budget) do
      keep_originals(context, session, steps)
      assembly = Assembly.new(turn, session, projection, shaped.request.context, steps, budget)
      Gate.emit(context, :provider_event, Assembly.event(assembly))
      {:ok, %{turn: turn, context: shaped}}
    end
  end

  defp compose(context, turn) do
    messages =
      system(turn.instructions, :agent_instructions) ++
        context.messages ++ system(turn.repair_instruction, :output_repair)

    ReqLLM.Context.validate(%{context | messages: messages})
  end

  defp system(text, _source) when text in [nil, ""], do: []
  defp system(text, source), do: [ReqLLM.Context.system(text, metadata: %{jido: %{source: %{type: source}}})]

  defp shape(open, budget) do
    Enum.reduce_while(Shaping.steps(), {:ok, open, []}, fn {id, fun}, {:ok, current, done} ->
      messages = current.request.context.messages

      if Shaping.bytes(messages) <= budget.soft_bytes do
        {:halt, {:ok, current, done}}
      else
        {shaped, report} = fun.(messages, budget)

        case ModelContext.transform(current, "stratta:#{id}", &%{&1 | messages: shaped}) do
          {:ok, next} -> {:cont, {:ok, next, done ++ [Map.put(report, :id, id)]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end
    end)
  end

  defp keep_originals(context, session, steps) do
    with table when not is_nil(table) <- context |> Map.get(:stratta, %{}) |> Map.get(:entries),
         [_ | _] = stubbed <- Enum.flat_map(steps, & &1.stubbed) do
      for entry <- session.thread.entries, entry.seq in stubbed, do: :ets.insert(table, {entry.seq, entry.payload})
    end

    :ok
  end

  defp metadata(session, projection, turn) do
    %{
      source: %{
        session_id: session.id,
        session_rev: session.rev,
        thread_id: session.thread.id,
        thread_rev: session.thread.rev
      },
      call: %{request_id: turn.request_id, run_id: turn.run_id, model_call: turn.model_calls + 1},
      projection: %{
        limits: turn.context_window,
        decisions: projection.decisions,
        available_messages: projection.available_messages,
        included_messages: projection.included_messages,
        dropped_messages: projection.dropped_messages,
        first_seq: projection.first_seq,
        last_seq: projection.last_seq
      }
    }
  end
end

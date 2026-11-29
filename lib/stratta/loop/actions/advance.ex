defmodule Stratta.Loop.Actions.Advance do
  @moduledoc """
  One pass of the loop: assemble the context, call the model, check and record
  what came back, then finish, call the model again, or run the tools it asked
  for.

  This is `Jido.AI.Reasoning.ReAct.Actions.Advance` with two of its parts
  replaced. The context comes from `Stratta.Loop.Actions.AssembleContext` and
  the tools run through `Stratta.Loop.Actions.ToolRound`. The model call, the
  output guard, the attempt record, the repeat check and the decision are
  Jido's own Actions, unchanged.

  A turn that the operator stops, or that reaches a limit, ends as completed
  with a note of why it stopped. Jido leaves the messages of a request that
  ended any other way out of later model calls, and a coding turn that was
  stopped half way is still work the next turn has to know about.
  """

  alias Jido.AI.Reasoning.Actions.{CallModel, GuardOutput, RecordModelAttempt}
  alias Jido.AI.Reasoning.ReAct.Actions.{DecideNext, DetectToolCycle}
  alias Jido.AI.Reasoning.Result
  alias Jido.Joi
  alias Stratta.Loop.Actions.{AssembleContext, ToolRound}
  alias Stratta.Loop.Gate

  @routes %{model: __MODULE__, review: __MODULE__, tools: __MODULE__}

  use Jido.Action,
    id: "stratta/loop/actions/advance",
    vsn: 1,
    name: "stratta_loop_advance",
    description: "Advance the loop by one model call and the tools it asks for",
    schema: Joi.object(%{state: Joi.map()}),
    output_schema: Joi.map()

  @impl Jido.Action
  def run(%{state: %{done: true} = state}, _context), do: {:ok, state}

  def run(%{state: %{done: false, turn: turn}}, context) do
    if Gate.interrupted?(context) do
      {:ok, interrupted(turn)}
    else
      model_round(turn, context)
    end
  end

  defp model_round(turn, context) do
    with {:ok, %{turn: turn, context: model_context}, e1} <- exec(AssembleContext, %{turn: turn}, context),
         {:ok, %{turn: turn, context: completed, outcome: outcome}, e2} <-
           exec(CallModel, %{turn: turn, context: model_context}, context),
         {:ok, guard, e3} <- exec(GuardOutput, %{turn: turn, outcome: outcome}, context),
         {:ok, %{turn: turn}, e4} <-
           exec(
             RecordModelAttempt,
             %{
               turn: turn,
               outcome: outcome,
               context: completed,
               output_allowed: guard.allowed,
               output_reason: guard.reason
             },
             context
           ),
         :ok <- report(outcome, guard, turn, context),
         {:ok, %{turn: turn}, e5} <- exec(DetectToolCycle, %{turn: turn}, context),
         {:ok, decision, e6} <- exec(DecideNext, %{turn: turn, routes: @routes}, context) do
      transition(decision, context, e1 ++ e2 ++ e3 ++ e4 ++ e5 ++ e6)
    end
  end

  defp transition(%{kind: :complete} = decision, _context, effects) do
    reply(%{decision: settle(decision), done: true}, effects)
  end

  defp transition(%{kind: :model, input: %{turn: turn}}, _context, effects) do
    reply(%{decision: nil, done: false, turn: turn}, effects)
  end

  defp transition(%{kind: :tools, input: %{turn: turn}}, context, effects) do
    with {:ok, %{turn: turn}, tool_effects} <- exec(ToolRound, %{turn: turn}, context) do
      reply(%{decision: nil, done: false, turn: turn}, effects ++ tool_effects)
    end
  end

  defp transition(%{kind: :review, input: %{turn: turn}}, _context, effects) do
    decision = %{
      kind: :complete,
      output: %{turn: turn, result: Result.blocked(:review, "Jido tool review is not used by this Flow")}
    }

    reply(%{decision: decision, done: true}, effects)
  end

  defp report(%{status: :ok} = outcome, %{allowed: true}, turn, context) do
    if is_binary(outcome.text) and outcome.text != "" do
      Gate.emit(context, :output_text_delta, %{"text" => outcome.text, "model_call" => turn.model_calls})
    end

    Gate.emit(context, :usage, usage(turn.usage))
  end

  defp report(%{status: :error} = outcome, _guard, turn, context) do
    Gate.emit(context, :provider_event, %{
      "kind" => "model_error",
      "model_call" => turn.model_calls,
      "reason" => outcome.reason,
      "retryable" => outcome.retryable
    })
  end

  defp report(_outcome, _guard, _turn, _context), do: :ok

  defp usage(usage) do
    for key <- [:input_tokens, :output_tokens, :total_tokens, :cached_tokens, :total_cost], into: %{} do
      {Atom.to_string(key), Map.get(usage, key, 0)}
    end
  end

  defp interrupted(turn) do
    result = Result.completed("Stopped by the operator.", %{method: :stratta_loop, stopped: :operator})
    %{decision: %{kind: :complete, output: %{turn: turn, result: result}}, done: true}
  end

  defp settle(%{output: %{turn: turn, result: %{status: :blocked, reason_code: :limits, reason: reason}}}) do
    result = Result.completed("Stopped at a limit: #{reason}.", %{method: :stratta_loop, stopped: :limits})
    %{kind: :complete, output: %{turn: turn, result: result}}
  end

  defp settle(decision), do: decision

  defp exec(action, params, context) do
    case Jido.Exec.run(action, params, context) do
      {:ok, output} -> {:ok, output, []}
      {:ok, output, effects} -> {:ok, output, effects}
      {:error, _error} = error -> error
    end
  end

  defp reply(state, []), do: {:ok, state}
  defp reply(state, effects), do: {:ok, state, effects}
end

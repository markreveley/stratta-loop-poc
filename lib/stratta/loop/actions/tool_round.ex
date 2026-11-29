defmodule Stratta.Loop.Actions.ToolRound do
  @moduledoc """
  Runs the tool calls of one model response, each through the gate.

  For every call, in the order the model gave them: work out what the call
  would do, report it, ask `Stratta.Loop.Gate` whether it may run, then run it
  or refuse it, and report how it ended. A refusal is recorded as a failed
  tool result, so the model reads it and goes on. All results are appended to
  the Session by Jido's `RecordToolResults`.

  A call that was allowed is described again just before it runs. If the
  change it would make is no longer the change that was shown, because a file
  moved underneath it while the operator was deciding, it is refused. What
  runs is what was shown.

  Calls run one after another. Jido's own tool round runs them side by side;
  doing so here would let two edits to one file race, and would put two
  questions in front of the operator at once.
  """

  alias Jido.AI.Reasoning.ReAct.Actions.{ExecuteTool, RecordToolResults}
  alias Jido.AI.Toolset
  alias Jido.Joi
  alias Stratta.Loop.{Events, Gate, Tool}

  use Jido.Action,
    id: "stratta/loop/actions/tool-round",
    vsn: 1,
    name: "stratta_loop_tool_round",
    description: "Run one model response's tool calls through the gate",
    schema: Joi.object(%{turn: Joi.any()}),
    output_schema: Joi.map()

  @impl Jido.Action
  def run(%{turn: turn}, context) do
    results = Enum.map(turn.model_outcome.tool_calls, &attempt(&1, turn, context))
    Jido.Exec.run(RecordToolResults, %{turn: turn, results: results}, context)
  end

  defp attempt(call, turn, context) do
    case Toolset.resolve_call(turn.tools, call) do
      {:ok, resolved} -> gated(resolved, context)
      {:error, reason} -> %{id: call.id, name: call.name, outcome: refusal(:invalid_tool_call, inspect(reason))}
    end
  end

  defp gated(resolved, context) do
    effect = describe(resolved, context)
    Gate.emit(context, :tool_call, Events.tool_call(resolved, effect, "pending"))

    outcome =
      if Gate.interrupted?(context) do
        refusal(:interrupted, "the operator stopped the turn before this call ran")
      else
        case Gate.authorize(request(resolved, effect), context) do
          :allow ->
            if describe(resolved, context).diffs == effect.diffs do
              Gate.emit(context, :tool_call, Events.tool_call(resolved, effect, "in_progress"))
              execute(resolved, context)
            else
              refusal(:stale_request, "the files changed after this call was shown, so it was not run")
            end

          {:deny, reason} ->
            refusal(:permission_denied, reason)
        end
      end

    Gate.emit(context, :tool_result, Events.tool_result(resolved, effect, outcome))
    %{id: resolved.id, name: resolved.name, outcome: outcome}
  end

  defp describe(resolved, context) do
    module = tool_module(resolved)

    if module && function_exported?(module, :effect, 2) do
      module.effect(resolved.params, Gate.cwd(context))
    else
      Tool.effect(:execute, resolved.name)
    end
  rescue
    _error -> Tool.effect(:execute, resolved.name)
  end

  defp tool_module(%{executor: %{kind: :action, target: module}}) do
    if Code.ensure_loaded?(module), do: module
  end

  defp tool_module(_resolved), do: nil

  defp request(resolved, effect) do
    %{
      tool: resolved.name,
      tool_call_id: resolved.id,
      arguments: resolved.arguments,
      kind: effect.kind,
      inside: Tool.inside?(effect),
      effect: effect
    }
  end

  defp execute(resolved, context) do
    call = Map.take(resolved, [:id, :name, :arguments, :params, :executor, :tool])

    case Jido.Exec.run(ExecuteTool, %{call: call}, context) do
      {:ok, observation} -> %{status: :ok, value: observation}
      {:ok, observation, _effects} -> %{status: :ok, value: observation}
      {:error, error} -> refusal(:tool_failed, Exception.message(error))
    end
  end

  defp refusal(type, message), do: %{status: :error, error: %{type: type, message: message, retryable?: false}}
end

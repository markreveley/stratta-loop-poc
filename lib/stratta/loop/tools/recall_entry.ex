defmodule Stratta.Loop.Tools.RecallEntry do
  @moduledoc """
  Returns the full text of a tool result that was set aside.

  When a model call's context is over budget, `Stratta.Loop.Context.Shaping`
  replaces older tool results with stubs. Each stub names the Thread entry it
  stands for. This tool reads that entry back, so setting a result aside
  loses nothing: the model can ask for it again by number.
  """

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.Tool

  use Jido.Action,
    name: "recall_entry",
    description: "Read back the full result of an earlier tool call that was set aside, by its entry number.",
    schema: Joi.object(%{entry: Joi.integer(gte: 0, description: "The entry number given in the set-aside note")})

  @impl Stratta.Loop.Tool
  def effect(params, _cwd), do: Tool.effect(:read, "Recall entry #{params.entry}")

  @impl Jido.Action
  def run(%{entry: entry}, context) do
    case context |> Map.get(:stratta, %{}) |> Map.get(:entries) do
      nil ->
        Tool.failure("this run keeps no set-aside entries")

      table ->
        case :ets.lookup(table, entry) do
          [{^entry, payload}] -> {:ok, %{entry: entry, tool: payload["name"], result: payload["output"]}}
          [] -> Tool.failure("entry #{entry} was not set aside")
        end
    end
  end
end

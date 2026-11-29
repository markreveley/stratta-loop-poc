defmodule Stratta.Loop.Actions.Begin do
  @moduledoc """
  Builds the starting state of the loop from a started request.

  The only check is that the request says something. The stock input guard is
  left out on purpose: it refuses a message longer than 2,000 characters, and
  an operator's message to a coding agent is often longer.
  """

  alias Jido.AI.Reasoning.Result
  alias Jido.Joi

  use Jido.Action,
    id: "stratta/loop/actions/begin",
    vsn: 1,
    name: "stratta_loop_begin",
    description: "Start the loop, or end it at once when the request is empty",
    schema: Joi.map(),
    output_schema: Joi.map()

  @impl Jido.Action
  def run(%{turn: turn}, _context) do
    if empty?(turn.input) do
      decision = %{kind: :complete, output: %{turn: turn, result: Result.blocked(:input, "input is empty")}}
      {:ok, %{decision: decision, done: true}}
    else
      {:ok, %{decision: nil, done: false, turn: turn}}
    end
  end

  defp empty?(input) when is_binary(input), do: String.trim(input) == ""
  defp empty?(input) when is_list(input), do: input == []
  defp empty?(_input), do: true
end

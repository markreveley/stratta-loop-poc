defmodule Stratta.Loop.Model.Scripted do
  @moduledoc """
  A model that answers from a script, for tests and for running the loop with
  no provider and no key.

  A script is stored under a key, and the model name `scripted:<key>` selects
  it. A script is a list of steps, used one per model call, or a function that
  is given what the model was sent and returns a step. A step is text (a final
  answer), `{:tools, calls}` or `{:tools, text, calls}` (a request for tools),
  `{:error, reason}`, or a function that is given what the model was sent and
  returns one of those.

  Every call is kept: the messages the model was sent and the names of the
  tools it was offered. A test reads them back with `calls/1` to check what
  the loop put in front of the model.
  """

  @behaviour Jido.AI.InferenceClient

  use Agent

  alias Stratta.Loop.Model.Reply

  @doc false
  def start_link(_opts), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @doc "Stores a script under `key` and returns the model name that selects it."
  @spec play(String.t(), [Reply.step()] | (map() -> Reply.step())) :: String.t()
  def play(key, script) when is_binary(key) and (is_list(script) or is_function(script, 1)) do
    Agent.update(__MODULE__, &Map.put(&1, key, %{script: script, calls: []}))
    model(key)
  end

  @doc "The model name that selects the script stored under `key`."
  @spec model(String.t()) :: String.t()
  def model(key), do: "scripted:" <> key

  @doc "Every call made to the script under `key`, oldest first."
  @spec calls(String.t()) :: [%{messages: [struct()], tools: [String.t()]}]
  def calls(key), do: Agent.get(__MODULE__, &(&1 |> Map.get(key, %{calls: []}) |> Map.fetch!(:calls) |> Enum.reverse()))

  @impl Jido.AI.InferenceClient
  def generate_text("scripted:" <> key = model, context, options) do
    seen = %{messages: ReqLLM.Context.to_list(context), tools: Enum.map(options[:tools] || [], & &1.name)}

    taken =
      Agent.get_and_update(__MODULE__, fn scripts ->
        case Map.fetch(scripts, key) do
          {:ok, %{script: script, calls: calls} = entry} ->
            {step, rest} = take(script)
            {{step, length(calls) + 1}, Map.put(scripts, key, %{entry | script: rest, calls: [seen | calls]})}

          :error ->
            {{{:error, "no script is stored under #{inspect(key)}"}, 0}, scripts}
        end
      end)

    case taken do
      {fun, number} when is_function(fun, 1) -> Reply.build(fun.(seen), model, context, number)
      {step, number} -> Reply.build(step, model, context, number)
    end
  end

  def generate_text(model, _context, _options), do: {:error, "#{inspect(model)} is not a scripted model"}

  @impl Jido.AI.InferenceClient
  def evaluation_models, do: []

  for {name, arity} <- Jido.AI.InferenceClient.behaviour_info(:callbacks),
      {name, arity} not in [generate_text: 3, evaluation_models: 0] do
    @impl Jido.AI.InferenceClient
    def unquote(name)(unquote_splicing(Macro.generate_arguments(arity, __MODULE__))), do: {:error, :not_supported}
  end

  defp take(script) when is_function(script, 1), do: {script, script}
  defp take([step | rest]), do: {step, rest}
  defp take([]), do: {"The script has no more steps.", []}
end

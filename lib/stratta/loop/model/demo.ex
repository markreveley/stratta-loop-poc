defmodule Stratta.Loop.Model.Demo do
  @moduledoc """
  A scripted stand-in for a model, so that the loop can be tried with no
  provider, no key and no cost.

  It is not a model. It looks at how far the current turn has got and takes
  the next step of one fixed routine: list the workspace, read one file, and,
  when the operator's message asks for a change, write `STRATTA_DEMO.md` and
  run one command. Those last two are an edit and a shell command, so they
  show a permission request, a diff and a refusal the way a real model's
  calls would. It does the job Stratta's bundled demo agent does for threads
  that run somebody else's agent.
  """

  @behaviour Jido.AI.InferenceClient

  alias Stratta.Loop.Model.Reply

  @change_words ~w(edit write create fix add change implement update make)

  @doc "The model name to give a thread that uses this client."
  def model, do: "demo:scripted"

  @impl Jido.AI.InferenceClient
  def generate_text(model, context, _options) do
    messages = ReqLLM.Context.to_list(context)
    Reply.build(step(messages), model, context, length(messages))
  end

  @impl Jido.AI.InferenceClient
  def evaluation_models, do: []

  for {name, arity} <- Jido.AI.InferenceClient.behaviour_info(:callbacks),
      {name, arity} not in [generate_text: 3, evaluation_models: 0] do
    @impl Jido.AI.InferenceClient
    def unquote(name)(unquote_splicing(Macro.generate_arguments(arity, __MODULE__))), do: {:error, :not_supported}
  end

  @doc "The next step of the routine, given the messages of the conversation so far."
  @spec step([struct()]) :: Reply.step()
  def step(messages) do
    {request, since} = current_turn(messages)
    results = for message <- since, message.role == :tool, do: {message.name, message.metadata[:tool_output] || %{}}
    wants_change? = Enum.any?(@change_words, &String.contains?(String.downcase(request), &1))

    case Enum.map(results, &elem(&1, 0)) do
      [] ->
        {:tools, "I will look at the workspace first.", [{"list_files", %{path: "."}}]}

      ["list_files"] ->
        case pick(results) do
          nil -> after_reading(request, results, wants_change?)
          file -> {:tools, "I will read #{file}.", [{"read_file", %{path: file}}]}
        end

      ["list_files", "read_file"] ->
        after_reading(request, results, wants_change?)

      names ->
        cond do
          List.last(names) == "write_file" and ok?(List.last(results)) ->
            {:tools, "The file is written. I will check it.", [{"run_command", %{command: "wc -c STRATTA_DEMO.md"}}]}

          List.last(names) == "write_file" ->
            "The edit was not allowed, so I left the workspace as it was."

          true ->
            summary(results)
        end
    end
  end

  defp after_reading(request, results, true) do
    content = """
    # Stratta loop demo

    Request: #{String.trim(request)}

    Written by the scripted demo model through the loop's write_file tool.
    """

    count = results |> List.first() |> elem(1) |> Map.get("count", 0)

    {:tools, "I found #{count} file(s). I will record the request in STRATTA_DEMO.md.",
     [{"write_file", %{path: "STRATTA_DEMO.md", content: content}}]}
  end

  defp after_reading(_request, results, false) do
    count = results |> List.first() |> elem(1) |> Map.get("count", 0)

    "I am the scripted demo model, not a real one. I found #{count} file(s) in the workspace. " <>
      "Ask me to edit or create something to see a permission request, a diff and a command."
  end

  defp summary(results) do
    ran =
      if ok?(List.last(results)),
        do: "ran one command to check it",
        else: "was not allowed to run a command to check it"

    "I wrote STRATTA_DEMO.md with a note of your request and #{ran}."
  end

  defp current_turn(messages) do
    index = messages |> Enum.with_index() |> Enum.filter(fn {m, _i} -> m.role == :user end) |> List.last() |> elem(1)
    {text(Enum.at(messages, index)), Enum.drop(messages, index + 1)}
  end

  defp pick(results) do
    files = results |> List.first() |> elem(1) |> Map.get("files", [])
    Enum.find(files, &(&1 == "README.md")) || List.first(files)
  end

  defp ok?({_name, output}), do: output["status"] != "error"

  defp text(message), do: Enum.map_join(List.wrap(message.content), " ", &to_string(&1.text || ""))
end

defmodule Stratta.Loop.Context.Shaping do
  @moduledoc """
  Changes made to the messages of a model call when they are over budget.

  Every step is a pure function from messages and a budget to messages and a
  report of what it changed. A step never removes a message: it replaces the
  body of a tool result with a short stub that says what was there and where
  the full text is kept. The Thread is not touched, so nothing is lost, and
  the same Thread and budget always give the same messages.

  Steps run in order, and only while the messages are over the soft budget:

  1. `supersede_reads`: a file that was read more than once, or read and then
     changed, keeps only its newest content. Older copies become stubs.
  2. `stub_old_results`: tool results outside the most recent ones, larger
     than a threshold, become stubs, oldest first, until the messages fit.
  """

  @type budget :: %{soft_bytes: pos_integer(), keep_recent: non_neg_integer(), stub_over_bytes: pos_integer()}
  @type report :: %{stubbed: [non_neg_integer()], saved_bytes: non_neg_integer()}

  @defaults %{soft_bytes: 120_000, keep_recent: 6, stub_over_bytes: 600}

  @doc "The budget of a turn: the defaults, overridden by `:budget` under `:stratta` in the Action context."
  @spec budget(map()) :: budget()
  def budget(context) do
    overrides = context |> Map.get(:stratta, %{}) |> Map.get(:budget, %{})
    Map.merge(@defaults, Map.take(overrides, Map.keys(@defaults)))
  end

  @doc "The steps, in the order they are tried."
  @spec steps() :: [{String.t(), ([struct()], budget() -> {[struct()], report()})}]
  def steps do
    [
      {"supersede-reads", &supersede_reads/2},
      {"stub-old-results", &stub_old_results/2}
    ]
  end

  @doc "The size of a list of messages, as the bytes of their text and tool calls."
  @spec bytes([struct()]) :: non_neg_integer()
  def bytes(messages), do: Enum.sum(Enum.map(messages, &message_bytes/1))

  @doc "Keeps the newest content of each file and stubs the older copies."
  @spec supersede_reads([struct()], budget()) :: {[struct()], report()}
  def supersede_reads(messages, budget) do
    touches = file_touches(messages)

    stale =
      touches
      |> Enum.group_by(& &1.path)
      |> Enum.flat_map(fn {_path, list} ->
        newest = Enum.max_by(list, & &1.index)
        for touch <- list, touch.kind == :read, touch.index < newest.index, do: {touch.index, newest}
      end)
      |> Map.new()

    replace(messages, budget, fn index, message ->
      case Map.fetch(stale, index) do
        {:ok, newest} -> {:stub, "superseded by a later #{newest.kind} of #{newest.path}", %{path: path_of(message)}}
        :error -> :keep
      end
    end)
  end

  @doc "Stubs large tool results that are not among the most recent, oldest first, until the messages fit."
  @spec stub_old_results([struct()], budget()) :: {[struct()], report()}
  def stub_old_results(messages, budget) do
    tool_indexes = for {message, index} <- Enum.with_index(messages), message.role == :tool, do: index
    protected = tool_indexes |> Enum.take(-budget.keep_recent) |> MapSet.new()
    over = bytes(messages) - budget.soft_bytes

    {chosen, _left} =
      Enum.reduce(tool_indexes, {MapSet.new(), over}, fn index, {chosen, left} ->
        size = message_bytes(Enum.at(messages, index))

        if left > 0 and not MapSet.member?(protected, index) and size > budget.stub_over_bytes do
          {MapSet.put(chosen, index), left - size}
        else
          {chosen, left}
        end
      end)

    replace(messages, budget, fn index, message ->
      if MapSet.member?(chosen, index),
        do:
          {:stub, "an earlier result, set aside to keep the conversation within its budget", %{path: path_of(message)}},
        else: :keep
    end)
  end

  defp replace(messages, budget, decide) do
    {messages, stubbed, saved} =
      messages
      |> Enum.with_index()
      |> Enum.reduce({[], [], 0}, fn {message, index}, {acc, stubbed, saved} ->
        with true <- message.role == :tool and not stub?(message),
             true <- message_bytes(message) > budget.stub_over_bytes,
             {:stub, why, extra} <- decide.(index, message) do
          stub = stub(message, why, extra)
          {[stub | acc], [seq(message) | stubbed], saved + message_bytes(message) - message_bytes(stub)}
        else
          _keep -> {[message | acc], stubbed, saved}
        end
      end)

    {Enum.reverse(messages), %{stubbed: stubbed |> Enum.reject(&is_nil/1) |> Enum.reverse(), saved_bytes: saved}}
  end

  defp stub(message, why, extra) do
    body =
      %{
        "status" => "set_aside",
        "note" => why,
        "tool" => message.name,
        "entry" => seq(message),
        "recall" => "call recall_entry with this entry number to read the full result"
      }
      |> Map.merge(for {key, value} <- extra, not is_nil(value), into: %{}, do: {to_string(key), value})

    metadata = message.metadata |> Map.put(:tool_output, body) |> Map.put(:stratta_stub, true)
    %{message | content: [ReqLLM.Message.ContentPart.text(JSON.encode!(body))], metadata: metadata}
  end

  defp stub?(message), do: Map.get(message.metadata, :stratta_stub, false)

  defp file_touches(messages) do
    calls =
      for message <- messages, call <- message.tool_calls || [], into: %{} do
        {call.id, {call.function.name, decode(call.function.arguments)}}
      end

    for {message, index} <- Enum.with_index(messages),
        message.role == :tool,
        {name, arguments} = Map.get(calls, message.tool_call_id, {message.name, %{}}),
        kind = touch_kind(name),
        path = arguments["path"],
        is_binary(path) and kind != nil do
      %{index: index, kind: kind, path: Path.relative_to(Path.expand(path, "/"), "/")}
    end
  end

  defp touch_kind("read_file"), do: :read
  defp touch_kind(name) when name in ["write_file", "edit_file"], do: :edit
  defp touch_kind(_other), do: nil

  defp path_of(message) do
    case Map.get(message.metadata, :tool_output) do
      %{"path" => path} when is_binary(path) -> path
      _other -> nil
    end
  end

  defp seq(message), do: get_in(message.metadata, [:jido, :source, :seq])

  defp decode(arguments) when is_binary(arguments) do
    case JSON.decode(arguments) do
      {:ok, map} when is_map(map) -> map
      _other -> %{}
    end
  end

  defp decode(arguments) when is_map(arguments), do: Map.new(arguments, fn {key, value} -> {to_string(key), value} end)
  defp decode(_other), do: %{}

  defp message_bytes(message) do
    text = Enum.sum(for part <- List.wrap(message.content), is_binary(part.text), do: byte_size(part.text))

    calls =
      Enum.sum(
        for call <- message.tool_calls || [], do: byte_size(call.function.arguments) + byte_size(call.function.name)
      )

    text + calls
  end
end

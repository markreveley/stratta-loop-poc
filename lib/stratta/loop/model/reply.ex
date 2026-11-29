defmodule Stratta.Loop.Model.Reply do
  @moduledoc """
  Builds the response a local model returns, in the shape Jido expects from
  any inference client: an assistant message, with or without tool calls, and
  a finish reason that matches.

  No usage is reported. A scripted model consumes no tokens, and a made-up
  count would be read as a measurement.
  """

  @type step :: String.t() | {:tools, [tuple()]} | {:tools, String.t(), [tuple()]} | {:error, term()}

  @doc "Turns one scripted step into the result of a model call."
  @spec build(step(), String.t(), struct(), non_neg_integer()) :: {:ok, struct()} | {:error, term()}
  def build({:error, reason}, _model, _context, _call_number), do: {:error, reason}
  def build({:tools, calls}, model, context, call_number), do: build({:tools, "", calls}, model, context, call_number)

  def build({:tools, text, calls}, model, context, call_number) do
    tool_calls =
      calls
      |> Enum.with_index(1)
      |> Enum.map(fn
        {{id, name, arguments}, _index} -> ReqLLM.ToolCall.new(id, name, JSON.encode!(arguments))
        {{name, arguments}, index} -> ReqLLM.ToolCall.new("call-#{call_number}-#{index}", name, JSON.encode!(arguments))
      end)

    response(model, context, ReqLLM.Context.assistant(text, tool_calls: tool_calls), :tool_calls)
  end

  def build(text, model, context, _call_number) when is_binary(text) do
    response(model, context, ReqLLM.Context.assistant(text), :stop)
  end

  defp response(model, context, message, finish_reason) do
    {:ok,
     %ReqLLM.Response{
       id: "local",
       model: model,
       context: context,
       message: message,
       finish_reason: finish_reason,
       usage: nil
     }}
  end
end

defmodule Stratta.Loop.Context.Assembly do
  @moduledoc """
  The record of one model call's context: what Stratta chose to send.

  It names the Thread entries that went in by their sequence numbers, the
  entries that were left out with the reason for each, the shaping steps that
  ran with what each one stubbed, and the size of the result by role. Nothing
  in it is written by a model.

  This is the record Stratta's plans call a recorded query. With it, "the
  model was not shown this" and "the model was shown this and did not use it"
  are different findings.
  """

  alias Stratta.Loop.Context.Shaping

  @type t :: %{
          model_call: pos_integer(),
          request_id: String.t(),
          thread_rev: non_neg_integer(),
          window: map(),
          budget: map(),
          included: [non_neg_integer()],
          excluded: [%{seq: non_neg_integer(), reason: atom()}],
          steps: [map()],
          messages: non_neg_integer(),
          bytes: non_neg_integer(),
          by_role: %{optional(atom()) => non_neg_integer()},
          digest: String.t()
        }

  @doc "Builds the record from the pieces the assembly produced."
  @spec new(map(), struct(), map(), struct(), [map()], map()) :: t()
  def new(turn, session, projection, shaped, steps, budget) do
    messages = shaped.messages

    %{
      model_call: turn.model_calls + 1,
      request_id: turn.request_id,
      thread_rev: session.thread.rev,
      window: turn.context_window,
      budget: budget,
      included: for(%{state: :included, seq: seq} <- projection.decisions, do: seq),
      excluded:
        for(%{state: :excluded, seq: seq, reason: reason} <- projection.decisions, do: %{seq: seq, reason: reason}),
      steps: steps,
      messages: length(messages),
      bytes: Shaping.bytes(messages),
      by_role: by_role(messages),
      digest: digest(messages)
    }
  end

  @doc "The record as the payload of an event."
  @spec event(t()) :: map()
  def event(assembly) do
    %{
      "kind" => "context_assembly",
      "model_call" => assembly.model_call,
      "request_id" => assembly.request_id,
      "thread_rev" => assembly.thread_rev,
      "included" => assembly.included,
      "excluded" => Enum.map(assembly.excluded, &%{"seq" => &1.seq, "reason" => Atom.to_string(&1.reason)}),
      "steps" => Enum.map(assembly.steps, &%{"id" => &1.id, "stubbed" => &1.stubbed, "saved_bytes" => &1.saved_bytes}),
      "messages" => assembly.messages,
      "bytes" => assembly.bytes,
      "by_role" => Map.new(assembly.by_role, fn {role, bytes} -> {Atom.to_string(role), bytes} end),
      "budget" => Map.new(assembly.budget, fn {key, value} -> {Atom.to_string(key), value} end),
      "digest" => assembly.digest
    }
  end

  defp by_role(messages) do
    Enum.reduce(messages, %{}, fn message, acc ->
      Map.update(acc, message.role, Shaping.bytes([message]), &(&1 + Shaping.bytes([message])))
    end)
  end

  defp digest(messages) do
    messages
    |> Enum.map(fn message ->
      {message.role, Enum.map(List.wrap(message.content), & &1.text), message.tool_call_id,
       Enum.map(message.tool_calls || [], &{&1.id, &1.function.name, &1.function.arguments})}
    end)
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end
end

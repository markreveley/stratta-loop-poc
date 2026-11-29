defmodule Stratta.Loop.Event do
  @moduledoc """
  One thing a loop thread reports, in order.

  The fields are the ones `Jido.Harness.Event` has, with the same names and
  the same event types, so that code written to follow a Harness session can
  follow a loop thread. `sequence` starts at 1 for a thread and is never
  reused, across turns and across restarts of the process.
  """

  @enforce_keys [:type, :session_id, :sequence, :timestamp]
  defstruct [
    :type,
    :session_id,
    :turn_id,
    :request_id,
    :sequence,
    :timestamp,
    run_id: nil,
    provider: :loop,
    provider_session_id: nil,
    payload: %{},
    raw: nil
  ]

  @type t :: %__MODULE__{}

  @doc "The event as a map that can be written as one line of JSON."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = event) do
    %{
      "n" => event.sequence,
      "at" => event.timestamp,
      "type" => Atom.to_string(event.type),
      "thread" => event.session_id,
      "turn" => event.turn_id,
      "request" => event.request_id,
      "payload" => event.payload
    }
  end

  @doc """
  The same event as a `Jido.Harness.Event`, when that module is loaded.

  Stratta's timeline matches on the Harness struct, so this is the form to
  hand it.
  """
  @spec to_harness(t()) :: struct()
  def to_harness(%__MODULE__{} = event) do
    harness = Module.concat([Jido, Harness, Event])
    struct!(harness, event |> Map.from_struct() |> Map.take(harness_keys(harness)))
  end

  defp harness_keys(harness), do: harness.__struct__() |> Map.from_struct() |> Map.keys()
end

defmodule Jido.Harness.Event do
  @moduledoc """
  A stand-in for `Jido.Harness.Event` with the same fields, so that Stratta's
  timeline can be loaded and run here without Harness and its native helper.

  The fields were copied from `lib/jido_harness/event.ex` at Harness commit
  `f810a4c`. Only the struct is reproduced; the real module also validates.
  """

  @enforce_keys [:type, :timestamp]
  defstruct [
    :type,
    :run_id,
    :session_id,
    :provider,
    :provider_session_id,
    :turn_id,
    :request_id,
    :timestamp,
    :raw,
    sequence: 0,
    payload: %{}
  ]
end

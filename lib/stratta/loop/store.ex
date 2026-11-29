defmodule Stratta.Loop.Store do
  @moduledoc """
  What a loop thread keeps on disk: its conversation and its events.

  Two files per thread, under `threads/` in the data directory:

  - `<id>.session.json` is the `Jido.Session`, written whole when a turn
    ends. It is everything the model's next call is built from, so a thread
    picks up after a restart with nothing asked of a provider.
  - `<id>.events.jsonl` is one line per event, appended as the event happens
    and never rewritten. The line's `n` is the event's sequence number, which
    goes on from the last line when the thread starts again.

  With no data directory a thread keeps nothing.
  """

  alias Stratta.Loop.Event

  @doc "The stored Session of a thread, or `nil`."
  @spec load_session(String.t() | nil, String.t()) :: struct() | nil
  def load_session(nil, _id), do: nil

  def load_session(dir, id) do
    with {:ok, json} <- File.read(path(dir, id, "session.json")),
         {:ok, document} <- JSON.decode(json),
         {:ok, session} <- Jido.Session.decode(document) do
      session
    else
      _missing -> nil
    end
  end

  @doc "Writes a thread's Session, replacing the file in one step."
  @spec save_session(String.t() | nil, String.t(), struct() | nil) :: :ok
  def save_session(dir, _id, session) when is_nil(dir) or is_nil(session), do: :ok

  def save_session(dir, id, session) do
    target = path(dir, id, "session.json")
    File.mkdir_p!(Path.dirname(target))
    File.write!(target <> ".tmp", JSON.encode!(Jido.Session.encode(session)))
    File.rename!(target <> ".tmp", target)
  end

  @doc "Appends one event to a thread's file of events."
  @spec append_event(String.t() | nil, String.t(), Event.t()) :: :ok
  def append_event(nil, _id, _event), do: :ok

  def append_event(dir, id, %Event{} = event) do
    target = path(dir, id, "events.jsonl")
    File.mkdir_p!(Path.dirname(target))
    File.write!(target, [JSON.encode!(Event.to_map(event)), "\n"], [:append])
  end

  @doc "A thread's stored events, oldest first, as decoded maps."
  @spec events(String.t() | nil, String.t()) :: [map()]
  def events(nil, _id), do: []

  def events(dir, id) do
    case File.read(path(dir, id, "events.jsonl")) do
      {:ok, text} -> text |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)
      {:error, _reason} -> []
    end
  end

  @doc "The sequence number of a thread's last stored event, or 0."
  @spec last_event_n(String.t() | nil, String.t()) :: non_neg_integer()
  def last_event_n(dir, id) do
    case List.last(events(dir, id)) do
      %{"n" => n} when is_integer(n) -> n
      _none -> 0
    end
  end

  defp path(dir, id, suffix) do
    unless id =~ ~r/\A[A-Za-z0-9_-]+\z/, do: raise(ArgumentError, "a thread id may hold letters, digits, - and _ only")
    Path.join([dir, "threads", id <> "." <> suffix])
  end
end

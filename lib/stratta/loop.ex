defmodule Stratta.Loop do
  @moduledoc """
  A thread whose model loop Stratta owns.

  Stratta can stand to an agent's context in three ways. In a session it
  relays messages into somebody else's agent program, which keeps the
  conversation. In a request it starts that program fresh for each message.
  In a loop it calls the model itself, call by call, runs the tools itself,
  and holds the conversation as its own data. This application is the third.

  The pieces, each in its own module:

  - `Stratta.Loop.Thread` is the process that owns a thread.
  - `Stratta.Loop.Agent` and `Stratta.Loop.Flow` are the Jido Agent and the
    reasoning Flow a turn evaluates.
  - `Stratta.Loop.Actions.AssembleContext` chooses what each model call is
    sent, and `Stratta.Loop.Context.Assembly` is the record of that choice.
  - `Stratta.Loop.Actions.ToolRound`, `Stratta.Loop.Gate` and
    `Stratta.Loop.Policy` stand between the model and every tool.
  - `Stratta.Loop.Tools` are the tools, confined by `Stratta.Loop.Workspace`.
  - `Stratta.Loop.Event` is what a thread reports, in the form Stratta's
    timeline folds, and `Stratta.Loop.ACP` carries it over the protocol
    Stratta speaks to every other agent.
  - `Stratta.Loop.Graph` reads a thread's record back as a graph.
  """

  alias Stratta.Loop.{Graph, Thread}

  defdelegate start_thread(opts), to: Thread, as: :start
  defdelegate send_input(id, text), to: Thread
  defdelegate respond_approval(id, request_id, decision, opts \\ []), to: Thread
  defdelegate interrupt(id), to: Thread
  defdelegate snapshot(id), to: Thread
  defdelegate subscribe(id, pid \\ self()), to: Thread
  defdelegate await_idle(id, timeout \\ 30_000), to: Thread

  @doc "The record of what each recent model call of a thread was sent, oldest first."
  @spec context(Thread.id()) :: [map()]
  def context(id), do: snapshot(id).assemblies

  @doc "A thread's record as a graph, or `nil` before its first turn has ended."
  @spec graph(Thread.id()) :: Multigraph.t() | nil
  def graph(id) do
    case snapshot(id) do
      %{session: nil} -> nil
      %{session: session, decisions: decisions} -> Graph.build(session, decisions)
    end
  end
end

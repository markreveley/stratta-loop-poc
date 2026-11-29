defmodule Stratta.Loop.Application do
  @moduledoc """
  The processes a loop thread needs: a registry that finds a thread by id, a
  supervisor that starts threads on demand, and a supervisor for the task
  that runs each turn.
  """
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Registry, keys: :unique, name: Stratta.Loop.Registry},
      {DynamicSupervisor, name: Stratta.Loop.ThreadSupervisor, strategy: :one_for_one},
      {Task.Supervisor, name: Stratta.Loop.TurnSupervisor},
      Stratta.Loop.Model.Scripted
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Stratta.Loop.Supervisor)
  end
end

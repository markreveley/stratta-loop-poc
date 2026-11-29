defmodule Mix.Tasks.Loop.Acp do
  @shortdoc "Runs the loop as an ACP agent on standard input and output"

  @moduledoc """
  Runs the loop as an Agent Client Protocol agent, for a client such as
  Stratta's daemon to start as a child process.

      mix loop.acp

  The model is named by `STRATTA_LOOP_MODEL`; with it unset the scripted demo
  model answers. Only protocol messages are written to standard output.
  """

  use Mix.Task

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")
    Stratta.Loop.ACP.main()
  end
end

defmodule Stratta.Loop.Agent do
  @moduledoc """
  The Jido Agent behind a loop thread: one reasoning Flow and seven tools.

  An Agent here is a value. `cmd/3` takes the Agent and a `jido.ai.request`
  Signal and returns the next Agent and a reply; the conversation is in the
  Agent's state as a `Jido.Session`. `Stratta.Loop.Thread` is the process
  that holds that value between turns.
  """

  use Jido.AI.Agent, name: "stratta_loop"

  ai do
    reasoning Stratta.Loop.Flow

    tools do
      action Stratta.Loop.Tools.ListFiles
      action Stratta.Loop.Tools.ReadFile
      action Stratta.Loop.Tools.Search
      action Stratta.Loop.Tools.EditFile
      action Stratta.Loop.Tools.WriteFile
      action Stratta.Loop.Tools.RunCommand
      action Stratta.Loop.Tools.RecallEntry
    end
  end
end

defmodule Stratta.Loop.Tool do
  @moduledoc """
  What a tool adds to a Jido Action so that Stratta can gate it.

  A Jido Action says how to run a call. A tool also says, before it runs, what
  the call would do: which kind of thing it is, which paths it touches, and
  for an edit the text before and after. `effect/2` computes that from the
  call's arguments and the files on disk, and changes nothing.

  The effect is what the policy matches on and what the operator is shown.
  It is computed by Stratta from the arguments that will actually run, so a
  request cannot describe one thing and do another.
  """

  alias Stratta.Loop.Workspace

  @type kind :: :read | :search | :edit | :execute
  @type diff :: %{path: String.t(), old: String.t(), new: String.t()}
  @type effect :: %{
          kind: kind(),
          title: String.t(),
          paths: [Workspace.resolved()],
          command: String.t() | nil,
          diffs: [diff()]
        }

  @callback effect(params :: map(), cwd :: String.t()) :: effect()

  @doc "An effect with no paths, no command and no diffs."
  @spec effect(kind(), String.t(), keyword()) :: effect()
  def effect(kind, title, fields \\ []) do
    Map.merge(%{kind: kind, title: title, paths: [], command: nil, diffs: []}, Map.new(fields))
  end

  @doc "Whether every path an effect touches is inside the thread's folder."
  @spec inside?(effect()) :: boolean()
  def inside?(%{paths: paths}), do: Enum.all?(paths, & &1.inside?)

  @doc "The error a tool returns for a path outside the folder."
  @spec outside(Workspace.resolved()) :: {:error, Exception.t()}
  def outside(resolved) do
    {:error, Jido.Error.execution_error("#{resolved.path} is outside the thread's folder", %{retry: false})}
  end

  @doc "A plain failure the model can read and act on."
  @spec failure(String.t()) :: {:error, Exception.t()}
  def failure(message), do: {:error, Jido.Error.execution_error(message, %{retry: false})}
end

defmodule Stratta.Loop.Gate do
  @moduledoc """
  What code inside a turn calls to reach the thread that owns it.

  A turn runs as a pure evaluation of the Flow, so it holds no process of its
  own to talk to. The thread puts three things into the Action context under
  `:stratta`, and these functions read them: `:authorize`, a function that
  answers whether a tool call may run; `:emit`, a function that reports an
  event; and `:interrupt`, a flag the operator can raise.

  With none of them present the answers are the safe ones. Nothing is emitted,
  nothing is interrupted, and a call that a rule would ask about is refused,
  because there is nobody to ask.
  """

  alias Stratta.Loop.Policy

  @type verdict :: :allow | {:deny, String.t()}

  @doc "Asks whether a tool call may run. Blocks until there is an answer."
  @spec authorize(map(), map()) :: verdict()
  def authorize(request, context) do
    case fetch(context, :authorize) do
      fun when is_function(fun, 1) -> fun.(request)
      _none -> unattended(request, context)
    end
  end

  @doc "Reports an event to whoever is following the thread."
  @spec emit(map(), atom(), map()) :: :ok
  def emit(context, type, payload) when is_atom(type) and is_map(payload) do
    case fetch(context, :emit) do
      fun when is_function(fun, 2) -> fun.(type, payload)
      _none -> :ok
    end

    :ok
  end

  @doc "Whether the operator has asked the turn to stop."
  @spec interrupted?(map()) :: boolean()
  def interrupted?(context) do
    case fetch(context, :interrupt) do
      nil -> false
      flag -> :atomics.get(flag, 1) == 1
    end
  end

  @doc "The folder a thread's tools are confined to."
  @spec cwd(map()) :: String.t()
  def cwd(context), do: fetch(context, :cwd) || File.cwd!()

  defp unattended(request, context) do
    rules = fetch(context, :policy) || Policy.default()

    case Policy.decide(rules, request) do
      {:allow, _rule} -> :allow
      {:deny, rule} -> {:deny, "refused by rule #{rule}"}
      {:ask, rule} -> {:deny, "rule #{rule} asks the operator, and nobody is attending this run"}
    end
  end

  defp fetch(context, key), do: context |> Map.get(:stratta, %{}) |> Map.get(key)
end

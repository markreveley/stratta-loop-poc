defmodule Stratta.Loop.Policy do
  @moduledoc """
  Rules that answer a tool call before it runs: allow, deny, or ask.

  A rule is data: a name, an answer, and what it matches. Rules are read in
  order and the first match answers, except that a deny anywhere in the list
  beats an allow that comes before it, so a rule added in haste cannot open
  what an earlier rule closed. A call that no rule matches is asked about.
  A rule set that cannot be read asks about everything.

  A rule matches on three things a call always has: its `kind` (`:read`,
  `:search`, `:edit` or `:execute`), the name of its `tool`, and whether every
  path it touches is `inside` the thread's folder.
  """

  @type answer :: :allow | :deny | :ask
  @type rule :: %{
          required(:name) => String.t(),
          required(:answer) => answer(),
          optional(:kind) => atom() | [atom()],
          optional(:tool) => String.t(),
          optional(:inside) => boolean()
        }

  @doc """
  The rules a thread starts with.

  Nothing outside the folder; reading and searching inside it without asking;
  an edit or a shell command only after the operator has seen it.
  """
  @spec default() :: [rule()]
  def default do
    [
      %{name: "outside-folder", answer: :deny, inside: false},
      %{name: "read-inside-folder", answer: :allow, kind: [:read, :search], inside: true},
      %{name: "edit-asks", answer: :ask, kind: :edit},
      %{name: "shell-asks", answer: :ask, kind: :execute}
    ]
  end

  @doc "Answers one call. Returns the answer and the name of the rule that gave it."
  @spec decide(term(), map()) :: {answer(), String.t()}
  def decide(rules, request) do
    if valid?(rules), do: first_match(rules, request), else: {:ask, "unreadable-rules"}
  end

  @doc "Whether a term is a list of well-formed rules."
  @spec valid?(term()) :: boolean()
  def valid?(rules) when is_list(rules), do: Enum.all?(rules, &rule?/1)
  def valid?(_rules), do: false

  @doc "Adds a rule ahead of the ones that ask, behind the ones that deny."
  @spec add(list(), rule()) :: list()
  def add(rules, rule) do
    {denies, rest} = Enum.split_while(rules, &(&1.answer == :deny))
    denies ++ [rule] ++ rest
  end

  defp first_match(rules, request) do
    matches = Enum.filter(rules, &matches?(&1, request))

    case Enum.find(matches, &(&1.answer == :deny)) || List.first(matches) do
      nil -> {:ask, "no-rule"}
      rule -> {rule.answer, rule.name}
    end
  end

  defp matches?(rule, request) do
    Enum.all?([:kind, :tool, :inside], fn key ->
      case Map.fetch(rule, key) do
        :error -> true
        {:ok, wanted} when is_list(wanted) -> Map.get(request, key) in wanted
        {:ok, wanted} -> Map.get(request, key) == wanted
      end
    end)
  end

  defp rule?(%{name: name, answer: answer} = rule)
       when is_binary(name) and answer in [:allow, :deny, :ask] do
    Enum.all?(Map.keys(rule), &(&1 in [:name, :answer, :kind, :tool, :inside]))
  end

  defp rule?(_other), do: false
end

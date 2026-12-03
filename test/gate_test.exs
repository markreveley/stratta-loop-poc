defmodule Stratta.Loop.GateTest do
  use ExUnit.Case, async: true

  alias Stratta.Loop.{Gate, Policy}

  defp call(kind, inside \\ true), do: %{kind: kind, tool: "a_tool", inside: inside}

  describe "with nobody attending" do
    test "a call a rule allows is allowed" do
      assert :allow = Gate.authorize(call(:read), %{})
    end

    test "a call a rule would ask about is refused, and the refusal says why" do
      assert {:deny, reason} = Gate.authorize(call(:edit), %{})
      assert reason =~ "edit-asks"
      assert reason =~ "nobody is attending"
    end

    test "a call no rule matches is refused" do
      assert {:deny, reason} = Gate.authorize(call(:edit), %{stratta: %{policy: []}})
      assert reason =~ "no-rule"
    end

    test "a call a rule denies is refused by that rule" do
      assert {:deny, "refused by rule outside-folder"} = Gate.authorize(call(:read, false), %{})
    end

    test "the thread's own rules are the ones read" do
      rules = Policy.add(Policy.default(), %{name: "always-edit", answer: :allow, kind: :edit})
      assert :allow = Gate.authorize(call(:edit), %{stratta: %{policy: rules}})
    end
  end

  test "with someone attending, their answer is the answer" do
    context = %{stratta: %{authorize: fn request -> {:deny, "asked about #{request.tool}"} end}}
    assert {:deny, "asked about a_tool"} = Gate.authorize(call(:read), context)
  end
end

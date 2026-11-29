defmodule Stratta.Loop.PolicyTest do
  use ExUnit.Case, async: true

  alias Stratta.Loop.Policy

  defp call(kind, opts \\ []) do
    %{kind: kind, tool: Keyword.get(opts, :tool, "a_tool"), inside: Keyword.get(opts, :inside, true)}
  end

  describe "the rules a thread starts with" do
    test "allow reading and searching inside the folder, and name the rule" do
      assert {:allow, "read-inside-folder"} = Policy.decide(Policy.default(), call(:read))
      assert {:allow, "read-inside-folder"} = Policy.decide(Policy.default(), call(:search))
    end

    test "ask about an edit and about a shell command" do
      assert {:ask, "edit-asks"} = Policy.decide(Policy.default(), call(:edit))
      assert {:ask, "shell-asks"} = Policy.decide(Policy.default(), call(:execute))
    end

    test "deny anything that touches a path outside the folder, a read included" do
      for kind <- [:read, :search, :edit, :execute] do
        assert {:deny, "outside-folder"} = Policy.decide(Policy.default(), call(kind, inside: false))
      end
    end
  end

  test "a call that no rule matches is asked about" do
    assert {:ask, "no-rule"} = Policy.decide([], call(:read))
    assert {:ask, "no-rule"} = Policy.decide(Policy.default(), call(:something_new))
  end

  test "a rule set that cannot be read asks about everything and allows nothing" do
    for broken <- [
          nil,
          "allow all",
          %{},
          [%{answer: :allow}],
          [%{name: "x", answer: :maybe}],
          [%{name: "x", answer: :allow, when: 1}]
        ] do
      assert {:ask, "unreadable-rules"} = Policy.decide(broken, call(:read))
    end
  end

  test "the first matching rule answers" do
    rules = [
      %{name: "first", answer: :ask, kind: :read},
      %{name: "second", answer: :allow, kind: :read}
    ]

    assert {:ask, "first"} = Policy.decide(rules, call(:read))
  end

  test "a deny beats an allow that comes before it" do
    rules = [
      %{name: "allow-everything", answer: :allow},
      %{name: "never-outside", answer: :deny, inside: false}
    ]

    assert {:deny, "never-outside"} = Policy.decide(rules, call(:edit, inside: false))
    assert {:allow, "allow-everything"} = Policy.decide(rules, call(:edit, inside: true))
  end

  test "a rule can name one tool" do
    rules = [%{name: "tests-only", answer: :allow, tool: "run_command", kind: :execute}]
    assert {:allow, "tests-only"} = Policy.decide(rules, call(:execute, tool: "run_command"))
    assert {:ask, "no-rule"} = Policy.decide(rules, call(:execute, tool: "other"))
  end

  test "an added rule goes behind the denials and ahead of the rules that ask" do
    rule = %{name: "always-run_command", answer: :allow, tool: "run_command", kind: :execute, inside: true}
    rules = Policy.add(Policy.default(), rule)

    assert Enum.map(rules, & &1.name) ==
             ["outside-folder", "always-run_command", "read-inside-folder", "edit-asks", "shell-asks"]

    assert {:allow, "always-run_command"} = Policy.decide(rules, call(:execute, tool: "run_command"))
    assert {:deny, "outside-folder"} = Policy.decide(rules, call(:execute, tool: "run_command", inside: false))
    assert {:ask, "edit-asks"} = Policy.decide(rules, call(:edit))
  end
end

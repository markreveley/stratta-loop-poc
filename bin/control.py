#!/usr/bin/env python3
"""Shows that the tests can fail.

Each fault below is one small, wrong change to the loop. The script makes
the change, runs the tests that are meant to catch it, and puts the file
back. A fault is CAUGHT when those tests fail. A fault that SURVIVES means a
test that is claimed to check something does not.

    bin/control.py                 run every fault, write a report in md/tested/
    bin/control.py --list          list the faults
    bin/control.py NAME [NAME...]  run only these

Exit 0: the clean run passed and every fault was caught.
Exit 1: a fault survived, the clean run failed, or a fault no longer applies
        to the code (its text was not found, so the fault needs rewriting).
"""

import datetime
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FAULTS = [
    {
        "name": "every-path-is-inside",
        "protects": "A path outside the thread's folder is seen as outside.",
        "file": "lib/stratta/loop/workspace.ex",
        "old": 'inside? = target == root or String.starts_with?(target, root <> "/")',
        "new": "inside? = target == root or target != root",
        "tests": ["test/workspace_test.exs", "test/tools_test.exs", "test/loop_test.exs"],
    },
    {
        "name": "deny-does-not-win",
        "protects": "A deny rule beats an allow rule that comes before it.",
        "file": "lib/stratta/loop/policy.ex",
        "old": "case Enum.find(matches, &(&1.answer == :deny)) || List.first(matches) do",
        "new": "case List.first(matches) do",
        "tests": ["test/policy_test.exs"],
    },
    {
        "name": "no-rule-allows",
        "protects": "A call that no rule matches is asked about, not allowed.",
        "file": "lib/stratta/loop/policy.ex",
        "old": 'nil -> {:ask, "no-rule"}',
        "new": 'nil -> {:allow, "no-rule"}',
        "tests": ["test/policy_test.exs"],
    },
    {
        "name": "gate-skipped",
        "protects": "No tool runs before the gate has answered for it.",
        "file": "lib/stratta/loop/actions/tool_round.ex",
        "old": "case Gate.authorize(request(resolved, effect), context) do",
        "new": "case elem({:allow, request(resolved, effect)}, 0) do",
        "tests": ["test/loop_test.exs"],
    },
    {
        "name": "unattended-ask-allows",
        "protects": "With nobody attending, a call a rule would ask about is refused.",
        "file": "lib/stratta/loop/gate.ex",
        "old": '{:ask, rule} -> {:deny, "rule #{rule} asks the operator, and nobody is attending this run"}',
        "new": "{:ask, _rule} -> :allow",
        "tests": ["test/gate_test.exs"],
    },
    {
        "name": "stale-check-removed",
        "protects": "A call is not run if the files changed after the operator was shown it.",
        "file": "lib/stratta/loop/actions/tool_round.ex",
        "old": "if describe(resolved, context).diffs == effect.diffs do",
        "new": "if describe(resolved, context).diffs == effect.diffs or true do",
        "tests": ["test/loop_test.exs"],
    },
    {
        "name": "always-adds-no-rule",
        "protects": "Answering 'always' adds a rule, so the same tool is not asked about again.",
        "file": "lib/stratta/loop/thread.ex",
        "old": "state = if decision == :approve and opts[:always], do: always_allow(state, waiting.request), else: state",
        "new": "state = if decision == :approve and opts[:always] and false, do: always_allow(state, waiting.request), else: state",
        "tests": ["test/loop_test.exs", "test/acp_test.exs"],
    },
    {
        "name": "stopped-turn-is-dropped",
        "protects": "A turn the operator stopped stays in the conversation the next turn sees.",
        "file": "lib/stratta/loop/actions/advance.ex",
        "old": 'result = Result.completed("Stopped by the operator.", %{method: :stratta_loop, stopped: :operator})',
        "new": 'result = Result.blocked(:operator, "Stopped by the operator.", %{method: :stratta_loop, stopped: :operator})',
        "tests": ["test/loop_test.exs"],
    },
    {
        "name": "event-numbers-restart",
        "protects": "After a thread's process stops, its event numbers go on from the file.",
        "file": "lib/stratta/loop/thread.ex",
        "old": "event_seq: Store.last_event_n(data_dir, id),",
        "new": "event_seq: min(Store.last_event_n(data_dir, id), 0),",
        "tests": ["test/loop_test.exs"],
    },
    {
        "name": "tool-call-key-misspelled",
        "protects": "The loop's tool events use the keys Stratta's timeline reads.",
        "file": "lib/stratta/loop/events.ex",
        "old": '"toolCallId" => resolved.id,',
        "new": '"toolCallID" => resolved.id,',
        "all": True,
        "tests": ["test/timeline_test.exs"],
    },
    {
        "name": "context-not-recorded",
        "protects": "Every model call's context is recorded as an event.",
        "file": "lib/stratta/loop/actions/assemble_context.ex",
        "old": "Gate.emit(context, :provider_event, Assembly.event(assembly))",
        "new": "Gate.emit(context, :provider_event, %{\"kind\" => \"context\"})",
        "tests": ["test/context_test.exs"],
    },
    {
        "name": "older-read-not-superseded",
        "protects": "Over budget, an older read of a file that was read again becomes a stub.",
        "file": "lib/stratta/loop/context/shaping.ex",
        "old": "for touch <- list, touch.kind == :read, touch.index < newest.index, do: {touch.index, newest}",
        "new": "for touch <- list, touch.kind == :read, touch.index > newest.index, do: {touch.index, newest}",
        "tests": ["test/context_test.exs"],
    },
    {
        "name": "set-aside-result-is-lost",
        "protects": "A result that was set aside can be read back in full.",
        "file": "lib/stratta/loop/actions/assemble_context.ex",
        "old": "do: :ets.insert(table, {entry.seq, entry.payload})",
        "new": "do: :ets.insert(table, {-entry.seq - 1, entry.payload})",
        "tests": ["test/context_test.exs"],
    },
    {
        "name": "acp-reject-approves",
        "protects": "Over ACP, a rejected permission request is a denial.",
        "file": "lib/stratta/loop/acp.ex",
        "old": 'defp decision(_other), do: {:deny, [actor: "acp-client"]}',
        "new": 'defp decision(_other), do: {:approve, [actor: "acp-client"]}',
        "tests": ["test/acp_test.exs"],
    },
    {
        "name": "graph-has-no-supersedes",
        "protects": "The record graph marks an older read of a file as superseded.",
        "file": "lib/stratta/loop/graph.ex",
        "old": "acc -> line(acc, later.entry, earlier.entry, :supersedes)",
        "new": "acc -> line(acc, later.entry, earlier.entry, :follows)",
        "tests": ["test/graph_test.exs"],
    },
]


def mix_test(files):
    env = dict(os.environ, MIX_ENV="test")
    done = subprocess.run(["mix", "test", *files], cwd=ROOT, env=env, capture_output=True, text=True)
    summary = [line for line in done.stdout.splitlines() if " tests, " in line and "failure" in line]
    return done.returncode, (summary[-1].strip() if summary else "no test summary (did not compile?)")


def run_fault(fault):
    path = os.path.join(ROOT, fault["file"])
    with open(path) as handle:
        original = handle.read()
    count = original.count(fault["old"])
    if count == 0 or (count > 1 and not fault.get("all")):
        return "NOT APPLIED", f"expected the text once, found it {count} times"
    try:
        with open(path, "w") as handle:
            handle.write(original.replace(fault["old"], fault["new"]))
        code, summary = mix_test(fault["tests"])
    finally:
        with open(path, "w") as handle:
            handle.write(original)
    return ("CAUGHT" if code != 0 else "SURVIVED"), summary


def git(*args):
    done = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    return done.stdout.strip() if done.returncode == 0 else ""


def main(argv):
    if "--list" in argv:
        for fault in FAULTS:
            print(f'{fault["name"]:28} {fault["protects"]}')
        return 0

    chosen = [f for f in FAULTS if not argv or f["name"] in argv]
    unknown = set(argv) - {f["name"] for f in FAULTS}
    if unknown:
        print("unknown fault: " + ", ".join(sorted(unknown)), file=sys.stderr)
        return 1

    started = datetime.datetime.now()
    clean_code, clean_summary = mix_test([])
    print(f"clean run: exit {clean_code}: {clean_summary}")
    rows = []
    for fault in chosen:
        outcome, summary = run_fault(fault)
        rows.append((fault, outcome, summary))
        print(f'{outcome:12} {fault["name"]:28} {summary}')

    after_code, after_summary = mix_test([])
    print(f"clean run after: exit {after_code}: {after_summary}")
    ok = clean_code == 0 and after_code == 0 and all(outcome == "CAUGHT" for _, outcome, _ in rows)

    if not argv:
        commit = git("rev-parse", "--short", "HEAD") or "no commit yet"
        dirty = " with uncommitted changes" if git("status", "--porcelain") else ""
        name = started.strftime("%Y-%m-%d-%H%M") + "-controls.md"
        report = os.path.join(ROOT, "md", "tested", name)
        elixir = subprocess.run(["elixir", "--version"], capture_output=True, text=True).stdout.strip().splitlines()
        lines = [
            f"# Controls: {started.strftime('%Y-%m-%d %H:%M')}",
            "",
            f"- Commit: `{commit}`{dirty}",
            f"- Run by: `bin/control.py`, on {os.uname().sysname} {os.uname().machine}",
            f"- Toolchain: {elixir[-1] if elixir else 'unknown'}; {elixir[0] if elixir else ''}",
            "",
            "## Changed since last run",
            "",
            "See `git log` between this report's commit and the one before it.",
            "",
            "## Results",
            "",
            f"Clean run before: exit {clean_code}, {clean_summary}. Clean run after: exit {after_code}, {after_summary}.",
            "",
            "| Fault | What it would break | Tests run | Outcome | Test summary |",
            "| --- | --- | --- | --- | --- |",
        ]
        for fault, outcome, summary in rows:
            tests = ", ".join(os.path.basename(t) for t in fault["tests"])
            lines.append(f'| `{fault["name"]}` | {fault["protects"]} | {tests} | {outcome} | {summary} |')
        caught = sum(1 for _, outcome, _ in rows if outcome == "CAUGHT")
        lines += [
            "",
            "## Findings",
            "",
            f"{caught} of {len(rows)} faults were caught."
            + ("" if ok else " A fault that survived or did not apply is listed above; the run fails."),
            "",
            "## Not tested yet",
            "",
            "- A fault is caught when any of its tests fails; the report does not say which test.",
            "- No fault is seeded in Jido, ReqLLM or the other dependencies.",
            "- The path through Stratta's own thread server has its own check, `for-stratta/check.sh`.",
            "",
        ]
        with open(report, "w") as handle:
            handle.write("\n".join(lines))
        print("report: md/tested/" + name)

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

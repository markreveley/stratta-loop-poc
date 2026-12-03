# stratta-loop-poc: architecture

> Status: built · 2026-12-02 · describes what is built; no real model has been called through it

## 1. Thesis

The loop is a coding-agent harness in which this repository's code, not a vendor's agent program, calls the model turn by turn: it builds every request, answers for every tool call before it runs, and keeps its own record. It is a proof of concept of the third way Stratta could relate to an agent, and it reaches Stratta as one more ACP agent.

The teaching account of every part is [the tutorial](../docs/tutorial.md). This document is the short map.

## 2. Parts

All under `lib/stratta/loop/` unless a path says otherwise.

| Part | Files | Responsibility |
|---|---|---|
| The loop | `flow.ex`, `actions/begin.ex`, `actions/advance.ex` | A Jido Flow whose `iterate` step runs one model call and its tool round until the model asks for nothing. Jido's own Actions do the model call, the output guard, the attempt record and the turn's bookkeeping. |
| Context | `actions/assemble_context.ex`, `context/instructions.ex`, `context/shaping.ex`, `context/assembly.ex` | Builds the messages for each model call from the Thread, shapes them by rule when over budget, and records what went in. |
| Control | `actions/tool_round.ex`, `gate.ex`, `policy.ex`, `workspace.ex`, `tool.ex` | Describes each tool call's effect, asks the gate, and runs only what was allowed. Rules are data. |
| Tools | `tools/`, `files.ex` | Seven Jido Actions: list, read, search, edit, write, run a command, recall a set-aside result. |
| The thread | `thread.ex`, `store.ex`, `event.ex`, `events.ex` | One process per conversation. It holds the Agent value between turns, runs each turn in a task, holds a waiting permission request, numbers and stores events. |
| The record graph | `graph.ex` | Builds a graph of entries, files and decisions from a thread's record. |
| The ACP server | `acp.ex`, `bin/stratta-loop-acp` | Speaks the agent's side of the Agent Client Protocol on standard input and output, one loop thread per session. |
| Stand-in models | `model/` | A scripted model for tests and a fixed demo routine. No real provider is configured. |
| For Stratta | `for-stratta/` | The adapter file, its test and the patch that make the loop a provider in Stratta, and the script that checks them in a copy of Stratta. Not compiled by this repo. |

## 3. Flow

One turn:

1. `Thread.send_input/2` publishes the input, reports the instructions if they changed, and starts a task that evaluates the Flow with `Agent.cmd`.
2. Each pass of `Advance` runs `AssembleContext`, then Jido's `CallModel`, `GuardOutput`, `RecordModelAttempt`, `DetectToolCycle` and `DecideNext`.
3. When the model asked for tools, `ToolRound` takes each call in order: it computes the effect, asks `Gate.authorize`, and runs the tool or returns a refusal as the tool's result.
4. `Gate.authorize` calls back into the thread. A rule that allows or denies answers at once. A rule that asks publishes a permission request and holds the turn until the operator answers or interrupts.
5. When the model asks for nothing, or the operator stops the turn, or a limit is reached, Jido's `FinalizeTurn` closes it. The thread saves the session and publishes the turn's end.

Inside Stratta: Stratta's thread server starts `bin/stratta-loop-acp` through the adapter. A prompt becomes step 1; events go back as `session/update`; a permission request goes out as `session/request_permission` and its answer is step 4's.

## 4. Boundaries and invariants

Boundaries:

- **To the model:** Jido's inference client, chosen by the model name. Nothing else reaches a provider.
- **To Stratta:** the Agent Client Protocol over standard input and output, and nothing shared in memory. Stratta gains no dependency from the loop.
- **To the turn's code:** three things the thread puts in the Action context under `:stratta`: a function that answers for a tool call, a function that reports an event, and a flag that says stop.
- **To disk:** a thread's folder for its tools, and, when a data folder is set, one session file and one append-only event file per thread.
- **To Jido:** one pinned commit, named in `mix.exs` with the versions of what it depends on ([built-against.md](../docs/built-against.md)).

Invariants. Each has a test; `bin/control.py --list` names the ones that also have a seeded fault:

- No tool runs before the gate has answered for it.
- A deny rule beats any allow rule. A call no rule matches is asked about. With nobody attending, a rule that asks is a denial.
- A path counts as inside the thread's folder only after symbolic links are followed.
- What the operator approved is what runs: the effect is computed again after approval, and a changed one is refused.
- A denial is returned to the model as the tool's result, and the turn continues.
- Shaping removes no message and never changes the Thread. A result that was set aside can be read back in full.
- Every model call reports what its context was built from.
- A turn the operator stopped stays in the conversation the next turn sees.
- Event numbers in a thread never repeat, across restarts of its process.
- Tool events carry the keys Stratta's timeline reads.

## 5. Decisions

None yet. The operator has accepted no design decision for this repository. The proposed ones are `loop-tier D1` to `loop-tier D6`, in [the plan](../plans/2026-11-29-loop-tier/loop-tier.md); each moves here under the next number when the operator accepts it.

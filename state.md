---
type: handoff
updated: 2026-12-02
---

# State

> What is true now, and nothing else: no history (git has it) and no next steps (`next.md`). `/end` rewrites this file (repo-template R30).

## Now

- Built: a coding-agent loop on Jido 3 (`lib/stratta/loop/`): its own reasoning Flow, seven tools, a gate with rules as data, operator approvals, context assembly with rule-based shaping and recall, an event store, a record graph, and an ACP server. A scripted model stands in for a real one everywhere.
- Built for Stratta: an adapter file, a test and a patch in `for-stratta/`. Stratta's gate was run with the patch at Stratta `2396368`; the patch also applies cleanly at `560e591`, where the gate was not rerun. Nothing has been pushed to Stratta.
- Verified on Linux, with dependencies from GitHub checkouts: the four gate commands pass (88 tests); `bin/control.py` seeds 15 faults and all are caught; `bin/check_excerpts.py` finds all 10 of the tutorial's excerpts; `for-stratta/check.sh --control` passes Stratta's gate with the patch applied (28 tests with the loop, 23 without) and both of its controls are caught. Reports are in `md/tested/`.
- Untested: no real model has been called. Nothing has run on macOS or with dependencies from Hex, and there is no `mix.lock`. `mix loop.chat` has not been exercised. Prompt caching, token limits and cost limits are passed to Jido and not exercised.
- Waits on the operator: a run on the operator's machine, and the questions in the plan. The operator has accepted none of the plan's decisions, so `md/governance/ARCHITECTURE.md` holds none.
- git: `main` is pushed to `markreveley/stratta-loop-poc`. The OTP application, the namespace and the program keep the shorter name: `:stratta_loop`, `Stratta.Loop`, `stratta-loop-acp`.

## Environment facts

- The gate is four commands, never piped: `mix compile --warnings-as-errors`, `MIX_ENV=test mix compile --warnings-as-errors`, `mix format --check-formatted`, `mix test`.
- Without Hex, set `STRATTA_VENDOR_DEPS` to a folder of checkouts named by package (`md/docs/built-against.md`). Compile output then carries warnings from the `uniq` package; they are not this repo's.
- Stratta starts the loop from a release: `MIX_ENV=prod mix release`, then `bin/stratta-loop-acp`. The release is about 160 MB and is rebuilt by hand after a change to `lib/`.
- Jido.Harness's process helper will not start as the root user. Run `for-stratta/check.sh` as an ordinary user.
- `test/support/stratta_timeline.ex` is Stratta's `core/lib/stratta/timeline.ex` from commit `d69b11f`; the file is the same at `2396368`. `mix format` leaves it unchanged; do not let an editor reformat it.
- Stratta's timeline reads a tool call's id from `toolCallId` or `tool_call_id`, so renaming one to the other is not a fault it can see.
- Jido's stock `ReAct` Flow allows 16 model calls and 8 tool rounds a turn, refuses input over 2,000 characters, and ends the turn when a tool call is denied. That is why this repo has its own Flow. Its Flow DSL takes only literals: a module attribute inside `flow do` does not compile.
- A turn that ends as failed or blocked is left out of later model calls by Jido's projection. A turn the operator stops, or that reaches a limit, is therefore ended as completed with a `stopped` note.
- The scripted model's replies carry no token usage.
- The archive repo is named in `LOCAL.md`, which git ignores. A new clone has none: write the line `AGENTS.md` describes before running `/check-layout` or `/end` there.

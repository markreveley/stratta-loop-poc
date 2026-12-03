# stratta-loop-poc: working rules

Rules for any agent (Claude Code, Codex, Gemini and others) and for people. The rules every repo shares are in [repo-template's README](https://github.com/markreveley/repo-template#the-rules); this file adds the repo's own. `CLAUDE.md` imports this file and adds nothing. It holds only the rules in force, with their reasons: no state, no next steps and no history (repo-template R32).

## Read first

1. `README.md`: what the repo is and the table of what is where.
2. `state.md` (what is true now) and `next.md` (what to do next, in order): where the last thread stopped. `/start` reads them; `/end` rewrites them. What to work on comes from `next.md`, not from reading other documents. Change `next.md` with `/update-next` (repo-template R30).
3. `md/governance/ARCHITECTURE.md`: the parts, the flow of a turn, the boundaries and the invariants. Read it before changing how the parts fit or choosing a method, tool or library.
4. `md/docs/tutorial.md`: how the loop works, in the order it is easiest to learn. Read it before changing `lib/`.
5. `md/plans/2026-11-29-loop-tier/loop-tier.md`: what is proposed for Stratta and what waits on the operator.

## Where things are

- `lib/stratta/loop/`: the harness. `flow.ex` and `actions/` are the loop; `gate.ex`, `policy.ex`, `workspace.ex` and `tool.ex` are control; `context/` is what the model is sent; `thread.ex` is the process; `acp.ex` is the protocol server.
- `for-stratta/`: files in the paths they would have in Stratta, the patch, and `check.sh`. Code here is formatted and checked by Stratta's gate, not this repo's.
- `test/`: `test/support/stratta_timeline.ex` is a byte-for-byte copy of Stratta's `core/lib/stratta/timeline.ex`. Do not edit or format it; `test/timeline_test.exs` checks its checksum.
- `md/`: every document about the repo. `md/README.md` lists the folders; each folder's README says what is in it here and links to repo-template's rules for it.
- `LOCAL.md` (git-ignored): names of private projects, local paths, and anything else that stays on one machine. This repo is public; name no private project in any tracked file.

## Working

- Commit and push straight to `main`, without asking (repo-template R29).
- The gate is four commands, run one at a time and never piped, because a pipe hides the exit code: `mix compile --warnings-as-errors`, `MIX_ENV=test mix compile --warnings-as-errors`, `mix format --check-formatted`, `mix test`. Run them before pushing, then `bin/check_excerpts.py`.
- Before changing an event's payload, the ACP messages or `for-stratta/`, check who reads them: Stratta's `Stratta.Timeline` and thread server. Run `for-stratta/check.sh` against a Stratta checkout.
- Archive repo: named in `LOCAL.md`. Threads are archived there with `/archive-thread`, not kept in this repo (repo-template R21).
- An analysis (findings and recommendations) is written in the archive repo, not in this repo, and names the commit it read here (repo-template R34). Plans, issues, audits and test reports stay here.
- No tracked file here links into the archive repo; it links here (repo-template R40). The analysis, thread and claims behind a decision or plan are listed there, and the agent that writes the decision or plan adds its entry there (repo-template R41).

## This repo's own rules

These follow Stratta's, so that anything here can be moved there without rework.

- Say what was run and what was only read, with the commit and the versions. The operator does not read the code, so a sentence that sounds checked and was not is the costliest mistake here.
- Anything that detects ships with a control that proves it can fail. A new test of a behaviour gets a fault in `bin/control.py`; a fault that survives is a finding about the test, to be fixed before the behaviour is claimed.
- No comments in code. `@moduledoc` and `@doc` say what a module or function is for; a line that needs a comment is rewritten.
- The tutorial is kept true. A change to code it quotes changes the tutorial in the same commit; `bin/check_excerpts.py` fails otherwise.
- No number is made up to fill a field. The scripted model reports no token usage, because it has none.
- Nothing a model wrote goes into a model's context unmarked. Shaping is by rule; a model-written summary, if one is ever added, is a marked kind of entry.
- A limit, a threshold or an order of work in a plan here is its drafter's suggestion until the operator accepts it.

## Exceptions to repo-template

None. A departure from one of repo-template's rules is listed here, one bullet each, opening with the rule (`- R3: ...`), then what the repo does instead and why (repo-template R38).

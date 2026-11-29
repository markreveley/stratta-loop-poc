---
type: plan
kind: exploration
---

# The loop tier: from a proof of concept to something Stratta could use

> Status: proposed · 2026-11-29 · from [loop-tier](https://github.com/markreveley/direction/blob/main/2026/11/2026-11-29/outputs/stratta-loop-tier/loop-tier.md)

## Summary

Stratta's plans name three relations to an agent's context: a session, a request and a loop. This repository is a proof of concept of the third. This plan says how it could reach Stratta in three sizes, smallest first, and what each size waits on. Nothing in it is decided. Every decision below is proposed, and every order, limit and "should" is its drafter's suggestion.

## Why this exists

Kind: **exploration**.

No problem observed in use motivates this. The operator asked for it on 2026-11-29: a proof of concept of a harness of Stratta's own on Jido 3, with a tutorial, to learn how a harness is built and to see what owning the loop would allow. The operator's stated plan is to audit it and decide what, if anything, is merged into Stratta. The same day the operator asked to start with the adapter file.

The findings behind this plan are in the analysis linked in the status line. This plan holds only what to do.

## The constraint it works inside

- Stratta's core depends on 8 packages. The loop needs Jido 3, a beta, and 34 more. Any route that puts the loop inside Stratta's node puts those in Stratta's build.
- The operator does not read the code. Whatever enters Stratta has to arrive with a tutorial section and a control, at a pace the operator sets.
- Stratta's rules prefer an existing tool to one built here (repo-template R33). An existing Elixir harness that speaks ACP could be run by Stratta today with no code from this repository.

## Decisions (proposed)

- **D1. The loop stays in its own repository and reaches Stratta as an ACP agent.** Stratta starts it as a child process through an adapter, as it starts every other agent. Reason: it works with Jido.Harness as it is, adds no dependency to Stratta, and keeps the loop removable.
- **D2. The first thing merged is the adapter and nothing else.** `for-stratta/loop-provider.patch`: one new file, nine lines in `application.ex`, one test file.
- **D3. Pieces that need no Jido may move into Stratta one at a time, each by its own plan there.** `Policy`, `Workspace`, `Events` and `Context.Instructions` reference nothing outside themselves (about 350 lines). Each matches something a Stratta plan already asks for.
- **D4. The loop does not run inside Stratta's node until a measured reason says it should.** That is the one size that brings Jido into Stratta's core.
- **D5. Approvals wait in the thread's process, not through Jido's Tool Review.** Jido's review ends the whole turn on a denial and expires after five minutes. A coding turn needs a denial the model can recover from.
- **D6. Context is shaped by rule only.** No model-written summary enters a model's context until there is a marked kind of entry for it and a way to expand it back to its sources.

## Phases

Each phase ends with something the operator can look at. A later phase does not start until the operator says so.

### Phase 0. The operator's machine

1. Run the gate, `bin/control.py` and `for-stratta/check.sh --control` on the operator's Mac. Nothing here has run with Hex or on macOS.
2. Commit the `mix.lock` that the first `mix deps.get` writes.

### Phase 1. An audit by a session that did not write it

1. A fresh session reads the repository against the tutorial and the analysis and writes what it finds in `md/audits/`.
2. The operator reads the tutorial. Corrections go into the tutorial; `bin/check_excerpts.py` keeps its code true.

### Phase 2. The adapter in Stratta (D2)

1. Apply the patch in Stratta, by a plan there.
2. Use a loop thread from Stratta's app and terminal client with the scripted model. Note what Stratta cannot show (the rule that answered, the context record, the decisions).

### Phase 3. A real model

1. Run the loop against one real model, in a throwaway folder, and record the run in `md/tested/`: what it cost, how many calls, where the instructions or tools failed.
2. Compare with the same task given to an existing agent through Stratta. What to compare is an open question below.

### Phase 4. Whatever the findings point to

Not planned. Candidates the analysis describes: showing the loop's decisions and context record in Stratta; moving the Jido-free pieces (D3); Tidewave's tools behind the gate; model-written summaries as marked entries; the loop inside the node (D4).

## Not in scope

- Replacing the agents Stratta runs today. The loop is a third relation beside the other two.
- Sub-agents, plans of work as graphs, and several agents in one thread.
- A sandbox. The gate confines by rule and by path; it does not confine a shell command once allowed.

## Open questions

These wait on the operator. One that blocks a step is in `next.md`.

1. **Is the loop tier wanted at all, given an existing Elixir harness could be run as a session today?** The analysis sets out what building one buys and what it costs. What would count as enough advantage is the operator's to say.
2. **Which provider and which way of paying for Phase 3?** An API key is the supported way to call Claude from a product; the analysis records what was read about plan credits and about signing in with a ChatGPT plan. None of it was tested.
3. **What is the comparison in Phase 3?** A task, an existing agent to run it, and what to look at (cost, calls, whether the result is right, how often the operator was asked).
4. **Does "always allow" belong in Stratta's approval answer?** The loop offers it; Stratta's thread server sends only approve or deny.
5. **The licence.** Stratta is Apache-2.0; repo-template's layout names MIT. This repository has none yet.
6. **The name.** `stratta-loop`, the namespace `Stratta.Loop` and the provider name "Stratta Loop" are working names.

## Findings

None yet beyond the analysis. Findings from the phases go here as they are made, each with what was run.

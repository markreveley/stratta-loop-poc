---
type: handoff
updated: 2026-11-29
---

# Next

> The ordered list of what's next, and nothing else. What is true now is in `state.md`. The first open step is mirrored in direction's `repo-manifest.md`: change this file with `/update-next`, or run it after a hand edit (repo-template R30).

1. **(operator)** Create an empty public GitHub repository `markreveley/stratta-loop`, with no README and no licence file so that the first push is clean. The agent's session cannot create a repository. Then the agent pushes `main` to it.
2. **(operator)** On your Mac, in a clone of this repo: `mix deps.get`, then the four gate commands in `AGENTS.md`, then `bin/control.py`, then `for-stratta/check.sh ~/dev/repos/stratta --control`. Send the output. Commit the `mix.lock` that `mix deps.get` writes. This is Phase 0 of [the plan](md/plans/2026-11-29-loop-tier/loop-tier.md).
3. **(operator)** Read [the tutorial](md/docs/tutorial.md) and say what is unclear or wrong.
4. **(agent)** In a new session that did not write this repo, read it against the tutorial and the analysis and write the findings in `md/audits/` (plan, Phase 1).
5. **(operator)** Decide whether `for-stratta/loop-provider.patch` goes into Stratta (plan D2), and answer the plan's open questions 1 to 5. Question 1 is whether the loop tier is wanted at all.
6. **(agent, blocked on operator)** Run the loop against one real model in a throwaway folder and report it in `md/tested/` (plan, Phase 3). Waits on the provider and the way of paying (plan question 2).

# The loop as a provider in Stratta

This document is for whoever decides whether, and how, the loop is added to Stratta. It says what the change to Stratta is, how to check it without touching a Stratta checkout, and what Stratta's operator would see.

## What changes in Stratta

One patch, [`for-stratta/loop-provider.patch`](../../for-stratta/loop-provider.patch), against Stratta commit `2396368`:

| File in Stratta | Change |
|---|---|
| `core/lib/stratta/loop_adapter.ex` | new, 89 lines: a `Jido.Harness.Adapter` that names the program to run and what it can do |
| `core/lib/stratta/application.ex` | 9 lines: registers the adapter beside the demo provider, only when the program is found |
| `core/test/loop_flow_test.exs` | new: five tests through Stratta's thread server; they are not defined when the program is not found, and the run says so |

Stratta gains no dependency. The loop runs as a separate program, the way Claude Code or Codex does, and brings its own.

## The program Stratta starts

[`bin/stratta-loop-acp`](../../bin/stratta-loop-acp) runs a built release of this repository as an ACP agent on standard input and output. Build the release once:

```sh
MIX_ENV=prod mix release
```

Stratta finds the program, in order, in `config :stratta, :loop_acp`, in the environment variable `STRATTA_LOOP_ACP`, and on `PATH`. The model comes from `STRATTA_LOOP_MODEL` in the daemon's environment (a ReqLLM name such as `anthropic:claude-sonnet-5-5`); with it unset the scripted demo model answers, which is what the tests use.

## Checking it

```sh
for-stratta/check.sh /path/to/stratta --control
```

The script clones the checkout's `HEAD` into a temporary folder, applies the patch there, and runs Stratta's four gate commands in `core/` with the loop installed and without. With `--control` it seeds two faults and requires Stratta's tests to fail on each: a provider program that is not an agent, and a loop built with its gate removed. The reports are in [`md/tested/`](../tested/README.md).

## What the operator sees

A provider named "Stratta Loop" in the new-thread form. A thread on it shows what any thread shows: the model's text, each tool call with its title and kind, the diff of an edit before it is approved, the approval with its letter, and the turn's end. Approve, deny and interrupt work from the app and the terminal client as they do for other providers.

What Stratta does not show yet, because it has no place for it: the rule that answered a call, the context assembly of each model call, and the decisions with their evidence. They are in the loop's own event file when `STRATTA_LOOP_DATA` names a folder. Stratta's "always allow" is also not reachable: its `respond_approval` sends approve or deny, and the loop's "allow always" option is offered but never chosen.

## Limits of this route

- The loop is outside Stratta's node. Stratta's own policy, store and decision records do not see inside it; they see what any ACP agent shows.
- A session cannot be reloaded after the daemon restarts (`load_session: false`). The thread's history is redrawn from Stratta's own event store, as for any provider, but the model starts a new conversation.
- Model, approval mode and system prompt cannot be set from Stratta's thread form. The adapter declares no session options.

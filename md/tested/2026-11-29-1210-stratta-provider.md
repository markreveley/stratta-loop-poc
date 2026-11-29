# The loop as a provider in Stratta: 2026-11-29 12:10

- Stratta: `2396368`. Loop: the working tree that became this repo's first commit.
- Run by: `for-stratta/check.sh /path/to/stratta --control`, as an ordinary user, on Linux x86_64.
- Toolchain: Elixir 1.19.7 on Erlang/OTP 28.5.0.9. Jido.Harness `f810a4c`, `arbor_acp` 1.0.0-rc.5, `arbor_rpc` 1.0.0-rc.4, `phoenix_pubsub` 2.4.1, from GitHub checkouts.
- What was loaded: a clone of Stratta's `HEAD` with `for-stratta/loop-provider.patch` applied; the loop as a release started through `bin/stratta-loop-acp`; the scripted demo model.

## Changed since last run

This is the first report. An earlier run of the same script failed at the compile step for a reason of the machine (a dependency's folder was not writable), and its two controls "failed" for that same wrong reason. The script now keeps one log per step and counts a control as caught only when the test run itself reports failures.

## Results

| Run | `compile --warnings-as-errors` | test env compile | `format --check-formatted` | `mix test` |
| --- | --- | --- | --- | --- |
| Patch applied, loop installed | exit 0 | exit 0 | exit 0 | exit 0: 28 tests, 0 failures |
| Patch applied, loop not installed | exit 0 | exit 0 | exit 0 | exit 0: 23 tests, 0 failures; prints `loop provider tests NOT RUN: stratta-loop-acp was not found (set STRATTA_LOOP_ACP)` |
| Control 1: the provider's program is `exit 0`, not an agent | exit 0 | exit 0 | exit 0 | exit 2: 28 tests, 4 failures. CAUGHT |
| Control 2: a loop built with its gate letting every call through | exit 0 | exit 0 | exit 0 | exit 2: 28 tests, 3 failures. CAUGHT |

Before the patch, Stratta's own suite at `2396368` passed on the same machine: 23 tests, 0 failures.

## Findings

- A loop thread started through Stratta's `Threads.create_thread` and `ThreadServer` shows its tool calls by title, the diff of a new file before it is approved, a pending approval with the three ACP options, a denial as a failed tool and a denied approval, and an interrupt as an interrupted turn end. An approved edit appears in `Threads.diff` and commits.
- With the loop not installed the provider is not registered and Stratta's suite is unchanged.
- In control 1 the test "the loop is listed as a provider and is ready" still passes: readiness only checks that the program exists and can be executed. The four thread tests fail.
- Stratta's thread server answers a permission request with approve or deny only, so the loop's "allow always" option is offered and cannot be chosen from Stratta.

## Not tested yet

- Stratta's app and terminal client were not started. The tests go through the daemon's API beneath them.
- A daemon restart with a loop thread open.
- Any real model.
- macOS.

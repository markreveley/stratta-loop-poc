# stratta-loop-poc

A proof of concept of the third way [Stratta](https://github.com/markreveley/stratta) could relate to an agent: Stratta's own code calls the model turn by turn, builds every request, and runs every tool. It is a small coding-agent harness on [Jido 3](https://github.com/agentjido/jido), written to be read, with a tutorial that explains it piece by piece. It is for Stratta's operator, to learn from and to audit before anything is merged into Stratta.

Nothing here has called a real model. A scripted model stands in, so every run is the same and nothing leaves the machine.

## Use

Elixir 1.19 on OTP 28.

```sh
mix deps.get
mix test                                           # 88 tests
mix loop.demo "add a note about this request"      # one turn, printed event by event
bin/control.py                                     # seeds 15 faults; each must be caught
bin/check_excerpts.py                              # the tutorial's code is still in the code
for-stratta/check.sh /path/to/stratta --control    # the loop as a provider inside Stratta
```

Start with [the tutorial](md/docs/tutorial.md). If Hex is unreachable, see [built-against.md](md/docs/built-against.md).

| path | holds |
|---|---|
| `lib/stratta/loop/` | the harness: the Flow and its Actions, the gate and policy, the tools, context assembly and shaping, the thread process, the event store, the record graph, the ACP server |
| `lib/mix/tasks/` | `loop.demo`, `loop.chat`, `loop.acp` |
| `test/` | the tests; `test/support/stratta_timeline.ex` is Stratta's own file, pinned by checksum |
| `for-stratta/` | what would be added to Stratta: the adapter file, its test, the patch, and the script that checks them in a copy of Stratta |
| `bin/` | `control.py` (seeded faults), `check_excerpts.py`, `stratta-loop-acp` (the program Stratta starts) |
| [`md/`](md/README.md) | the repo's documents; [`md/governance/ARCHITECTURE.md`](md/governance/ARCHITECTURE.md) is the short map of the parts |
| [`AGENTS.md`](AGENTS.md) | working rules for agents and people |
| [`state.md`](state.md) | what is true now |
| [`next.md`](next.md) | what to do next, in order |

## Licence

[Apache License 2.0](LICENSE), the same as Stratta.

Laid out from [repo-template](https://github.com/markreveley/repo-template); last synced in [`md/docs/repo-template-sync.md`](md/docs/repo-template-sync.md).

# What this was built against

This document records the toolchain and the dependency versions everything here was compiled and tested with, and how to build when Hex cannot be reached. Read it when a build fails or a dependency moves.

## Toolchain

- Elixir 1.19.7 on Erlang/OTP 28.5.0.9, built from source. These are the versions Stratta's CI uses.
- Linux x86_64, gcc 13.3. Nothing has been built on macOS.
- Hex client 2.7.0 and rebar3 3.28.0, both built from their GitHub sources.

## Dependencies

- Jido at commit `14424fe453919d518410e3bbd4b959a7981056bc` (`3.0.0-beta.3`), from GitHub.
- Its 34 runtime dependencies at the versions listed in `mix.exs` under `@built_against`. They are Jido's own lock-file versions, with two exceptions that could not be checked out by tag: `nimble_pool` was built from its main branch at 1.1.0 where Jido's lock names 1.2.0, and `multigraph` from the `zw/multigraph-fork` branch of `zblanco/libgraph`.

There is no `mix.lock`. One could not be produced where this was built, because `hex.pm` was not reachable. The first `mix deps.get` on a machine with Hex writes it; commit it.

## Building without Hex

Clone Jido and each dependency into one folder, each under its package name, and point Mix at it:

```sh
STRATTA_VENDOR_DEPS=/path/to/checkouts mix test
```

This is the same switch Stratta's `mix.exs` has. Everything here was built this way.

## For the run inside Stratta

`for-stratta/check.sh` was run against Stratta `2396368` with Jido.Harness `f810a4c` (`3.0.0-rc.1`), `arbor_acp` 1.0.0-rc.5, `arbor_rpc` 1.0.0-rc.4 and `phoenix_pubsub` 2.4.1, from GitHub checkouts. Two things about the machine it ran on mattered and are not properties of the code:

- Harness's process helper refuses to start as the root user, so the run was made as an ordinary user.
- Git was configured to sign commits through a service that user could not reach, so signing was switched off for the throwaway repositories the tests create.

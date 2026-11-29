#!/bin/sh
# Checks the loop as a provider inside Stratta, without changing your Stratta checkout.
#
#   for-stratta/check.sh /path/to/stratta            apply the patch to a copy and run Stratta's gate
#   for-stratta/check.sh /path/to/stratta --control  also show the check can fail (two seeded faults)
#
# It clones the checkout's HEAD into a temporary folder, applies
# for-stratta/loop-provider.patch there, and runs the four gate commands in
# core/ twice: with the loop installed (STRATTA_LOOP_ACP set) and without.
# Set STRATTA_VENDOR_DEPS / STRATTA_LOOP_VENDOR_DEPS when Hex is unreachable.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
loop="$(cd "$here/.." && pwd)"
stratta="${1:?usage: for-stratta/check.sh /path/to/stratta [--control]}"
control="${2:-}"
work="$(mktemp -d "${TMPDIR:-/tmp}/stratta-loop-check.XXXXXX")"
failed=0

say() { printf '%s\n' "$*"; }

build_release() {
  ( cd "$1" && STRATTA_VENDOR_DEPS="${STRATTA_LOOP_VENDOR_DEPS:-}" MIX_ENV=prod mix release --overwrite ) > "$2" 2>&1
}

gate() {
  label="$1"; acp="$2"; expect="$3"; step=0
  for command in "mix compile --warnings-as-errors" "MIX_ENV=test mix compile --warnings-as-errors" "mix format --check-formatted" "mix test"; do
    step=$((step + 1)); log="$work/$label-$step.log"
    ( cd "$work/stratta/core" && STRATTA_LOOP_ACP="$acp" sh -c "$command" ) > "$log" 2>&1
    code=$?
    summary="$(grep -E '^[0-9]+ tests, |NOT RUN' "$log" | tr '\n' ' ')"
    say "[$label] $command -> exit $code $summary"
    if [ "$command" = "mix test" ] && [ "$expect" = fail ]; then
      case "$summary" in
        *" 0 failures"*|"") failed=1; say "  SURVIVED or did not run: the tests did not fail on the seeded fault; log: $log" ;;
        *) say "  CAUGHT" ;;
      esac
    elif [ "$code" -ne 0 ]; then
      failed=1; say "  FAILED; log: $log"
    fi
  done
}

if [ ! -x "$loop/_build/prod/rel/stratta_loop/bin/stratta_loop" ]; then
  say "building the loop's release"
  [ -z "${STRATTA_LOOP_VENDOR_DEPS:-}" ] && ( cd "$loop" && mix deps.get ) > "$work/loop-deps.log" 2>&1
  build_release "$loop" "$work/loop-release.log" || { say "the release did not build; log: $work/loop-release.log"; exit 1; }
fi

git clone -q "$stratta" "$work/stratta" || exit 1
say "stratta at $(git -C "$work/stratta" rev-parse --short HEAD); loop at $(git -C "$loop" rev-parse --short HEAD 2>/dev/null || echo 'no commit')"
git -C "$work/stratta" apply "$here/loop-provider.patch" || { say "the patch does not apply to this commit"; exit 1; }
( cd "$work/stratta/core" && mix deps.get ) > "$work/deps.log" 2>&1 || { say "mix deps.get failed; log: $work/deps.log"; exit 1; }

gate with-loop "$loop/bin/stratta-loop-acp" pass
gate without-loop "" pass

if [ "$control" = "--control" ]; then
  say "control 1: the provider's program is not an ACP agent"
  printf '#!/bin/sh\nexit 0\n' > "$work/not-an-agent" && chmod +x "$work/not-an-agent"
  gate control-not-an-agent "$work/not-an-agent" fail

  say "control 2: a loop whose gate lets every tool call through"
  mkdir "$work/loop" && ( cd "$loop" && tar -cf - --exclude=.git --exclude=_build/dev --exclude=_build/test . ) | ( cd "$work/loop" && tar -xf - )
  target="$work/loop/lib/stratta/loop/actions/tool_round.ex"
  if grep -q 'case Gate.authorize(request(resolved, effect), context) do' "$target"; then
    sed -i.bak 's/case Gate.authorize(request(resolved, effect), context) do/case elem({:allow, request(resolved, effect)}, 0) do/' "$target"
    if build_release "$work/loop" "$work/control-release.log"; then
      gate control-gate-skipped "$work/loop/bin/stratta-loop-acp" fail
    else
      failed=1; say "  the faulty release did not build; log: $work/control-release.log"
    fi
  else
    failed=1; say "  NOT APPLIED: the gate's line was not found, so this control needs rewriting"
  fi
fi

say "logs: $work"
exit "$failed"

#!/usr/bin/env python3
"""Checks that the code quoted in the repo's documents is still in the code.

A document marks an excerpt with a comment naming its file, then a fenced block:

    <!-- from: lib/stratta/loop/policy.ex -->
    ```elixir
    ...
    ```

The block must appear in that file, line for line. Leading indentation common
to the whole block is ignored, so an excerpt may be shown flush left.

    bin/check_excerpts.py            check every document under md/ and README.md
    bin/check_excerpts.py FILE...    check these documents

Exit 0: every excerpt was found. Exit 1: one was not, or a named file is missing.
"""

import glob
import os
import re
import sys
import textwrap

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MARK = re.compile(r"<!-- from: (\S+) -->\n```[a-z]*\n(.*?)\n```", re.S)


def lines(text):
    return [line.rstrip() for line in textwrap.dedent(text).strip("\n").split("\n")]


def contains(source, excerpt):
    want = lines(excerpt)
    have = [line.rstrip() for line in source.split("\n")]
    dedented = [line.lstrip() for line in want]
    for start in range(len(have) - len(want) + 1):
        window = have[start : start + len(want)]
        indent = len(window[0]) - len(window[0].lstrip())
        if all((row[indent:] if row.strip() else "") == goal for row, goal in zip(window, want)):
            return True
        if [row.lstrip() for row in window] == dedented and lines("\n".join(window)) == want:
            return True
    return False


def main(argv):
    documents = argv or sorted(glob.glob(os.path.join(ROOT, "md", "**", "*.md"), recursive=True)) + [os.path.join(ROOT, "README.md")]
    checked, bad = 0, 0
    for document in documents:
        with open(document) as handle:
            text = handle.read()
        for match in MARK.finditer(text):
            checked += 1
            name, excerpt = match.group(1), match.group(2)
            path = os.path.join(ROOT, name)
            line = text.count("\n", 0, match.start()) + 1
            where = f"{os.path.relpath(document, ROOT)}:{line}"
            if not os.path.isfile(path):
                bad += 1
                print(f"{where}: {name} does not exist")
            elif not contains(open(path).read(), excerpt):
                bad += 1
                print(f"{where}: excerpt is not in {name}")
    print(f"{checked} excerpts checked, {bad} not found")
    return 1 if bad or not checked else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

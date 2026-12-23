#!/usr/bin/env bash
# Regression test for the leakdiff preset.
#
#   GITLEAKS=/path/to/gitleaks test/run.sh
#   GITLEAKS=./gitleaks test/run.sh
#
# Asserts three things against the bundled 28-file corpus:
#   1. the preset fires on exactly the 5 expected (rule, file) pairs
#   2. it fires nowhere else (0 false positives on the other 23 files)
#   3. the default gitleaks config fires on none of them
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(dirname "$here")"
cfg="$repo/gitleaks.toml"
corpus="$here/corpus"
GITLEAKS="${GITLEAKS:-gitleaks}"

command -v "$GITLEAKS" >/dev/null 2>&1 || { echo "gitleaks not found: $GITLEAKS (set GITLEAKS=...)" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "python3 not found (needed to parse the JSON report)" >&2; exit 2; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

scan() { # scan <config or empty> <report>
  local cfg_arg=() out="$2"
  [ -n "$1" ] && cfg_arg=(-c "$1")
  if "$GITLEAKS" dir --help >/dev/null 2>&1; then
    "$GITLEAKS" dir --no-banner "${cfg_arg[@]}" -f json -r "$out" "$corpus" >/dev/null 2>&1 || true
  else
    "$GITLEAKS" detect --no-git --no-banner "${cfg_arg[@]}" -f json -r "$out" -s "$corpus" >/dev/null 2>&1 || true
  fi
  [ -s "$out" ] || echo '[]' >"$out"
}

scan "$cfg" "$tmp/preset.json"
scan ""    "$tmp/default.json"

python3 - "$tmp/preset.json" "$tmp/default.json" "$here/expected.json" "$GITLEAKS" <<'PY'
import json, os, sys

preset = json.load(open(sys.argv[1])) or []
default = json.load(open(sys.argv[2])) or []
expected = json.load(open(sys.argv[3]))

got = sorted((f["RuleID"], os.path.basename(f["File"])) for f in preset)
want = sorted((e["rule"], e["file"]) for e in expected)

ok = True
if got != want:
    ok = False
    print("FAIL preset findings != expected")
    print("  got  :", got)
    print("  want :", want)
if len(default) != 0:
    ok = False
    print("FAIL default config produced findings:", [(f["RuleID"], os.path.basename(f["File"])) for f in default])
if len(preset) != len(set(r for r, _ in got)):
    ok = False
    print("FAIL a rule fired more than once:", got)

corpus = os.path.join(os.path.dirname(os.path.abspath(sys.argv[3])), "corpus")
files = len([f for f in os.listdir(corpus) if f.endswith(".txt")]) if os.path.isdir(corpus) else 0
print(f"{os.path.basename(sys.argv[4])}: preset {len(got)}/{len(want)} expected findings, "
      f"default config {len(default)} findings, corpus {files} files")
if not ok:
    sys.exit(1)
print("OK")
PY

#!/usr/bin/env bash
# Scan agent transcripts for credentials embedded in shell commands.
#
# Coding agents write whole commands into their transcripts: `PGPASSWORD=... psql`,
# `sshpass -p ... ssh`, `REDIS_URL=redis://:...@host`, inventory lines with
# ansible_password. gitleaks' default rules miss that class; the leakdiff preset
# catches it.
#
#   scripts/scan-agent-transcripts.sh                 # auto-detect common dirs
#   scripts/scan-agent-transcripts.sh DIR [DIR ...]   # explicit paths
#   GITLEAKS=/path/to/gitleaks scripts/scan-agent-transcripts.sh ~/.claude/projects
#
# Exit codes: 0 clean, 1 findings, 2 error / nothing to scan.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cfg="$here/../gitleaks.toml"
GITLEAKS="${GITLEAKS:-gitleaks}"

command -v "$GITLEAKS" >/dev/null 2>&1 || { echo "gitleaks not found: $GITLEAKS (set GITLEAKS=...)" >&2; exit 2; }
[ -r "$cfg" ] || { echo "config not found: $cfg" >&2; exit 2; }

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  for d in \
    "$HOME/.claude/projects" \
    "$HOME/.codex/sessions" \
    "$HOME/.hermes/sessions" \
    "${XDG_DATA_HOME:-$HOME/.local/share}/opencode"
  do
    [ -e "$d" ] && targets+=("$d")
  done
fi
if [ ${#targets[@]} -eq 0 ]; then
  echo "no transcript directories found; pass paths as arguments" >&2
  exit 2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

rc=0
total=0
for t in "${targets[@]}"; do
  if [ ! -e "$t" ]; then
    echo "skip (missing): $t" >&2
    continue
  fi
  out="$tmp/report.json"
  : >"$out"
  set +e
  if "$GITLEAKS" dir --help >/dev/null 2>&1; then
    "$GITLEAKS" dir --no-banner -c "$cfg" --redact -f json -r "$out" "$t" >/dev/null 2>&1
  else
    "$GITLEAKS" detect --no-git --no-banner -c "$cfg" --redact -f json -r "$out" -s "$t" >/dev/null 2>&1
  fi
  s=$?
  set -e
  case "$s" in
    0) ;;
    1) ;;
    *) rc=2; echo "gitleaks failed on $t (exit $s)" >&2; continue ;;
  esac
  if [ -s "$out" ] && [ "$(cat "$out")" != "[]" ]; then
    n="$(python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1])) or []))' "$out")"
    if [ "$n" -gt 0 ]; then
      total=$((total + n))
      python3 -c 'import json,sys
for f in json.load(open(sys.argv[1])) or []:
    print("%s  %s:%s  (%s)" % (f["RuleID"], f["File"], f.get("StartLine", "?"), f.get("Secret", "")))' "$out"
    fi
  fi
done

echo "scan: $total finding(s) across ${#targets[@]} path(s)"
[ "$total" -gt 0 ] && exit 1
exit "$rc"

# leakdiff

A [gitleaks](https://github.com/gitleaks/gitleaks) preset for credentials that are
embedded **in command syntax** rather than assigned in a config file: shell
scripts, Dockerfiles, CI workflows, Makefiles, and agent/LLM transcripts.

gitleaks' default rules catch config-file shapes (`password = "..."`) and tokens
with a well-known prefix. They do not catch a password passed as part of a
command, which is where a large part of real automation leaks lives:

```sh
PGPASSWORD=Sup3rS3cretP4ss psql -h db.internal -U admin
MYSQL_PWD=MyS3cretDBpw mysql -h db -u root
sshpass -p Hunter2SSHpw ssh deploy@prod
REDIS_URL=redis://default:<password>@cache.internal:6379
ansible_password=Sup3rS3cretP4ss        # inventory, not a vault reference
```

Measured with gitleaks 8.28.0 and 8.30.1 on the 28-file corpus in `test/corpus`:

| config | findings on the 5 positives | findings on the other 23 files |
|---|---|---|
| gitleaks default | **0 / 5** | 0 |
| this preset | **5 / 5** | 0 |

## Rules

| rule id | detects | example (synthetic) |
|---|---|---|
| `pgpassword-inline` | `PGPASSWORD=<literal>` | `PGPASSWORD=Sup3rS3cretP4ss psql -h db -U admin` |
| `mysql-password-env` | `MYSQL_PWD=<literal>` | `MYSQL_PWD=MyS3cretDBpw mysql -h db -u root` |
| `ansible-password-var` | `ansible_password=<literal>` (blocks `{{ vault_… }}` refs) | `ansible_password=Sup3rS3cretP4ss` |
| `sshpass-password` | `sshpass -p <literal>` | `sshpass -p Hunter2SSHpw ssh deploy@prod` |
| `redis-url-credential` | `redis://user:<password>@host` and `rediss://` | `REDIS_URL=redis://default:…@cache:6379` |

## Usage

```sh
# a directory (no git required)
gitleaks dir --config gitleaks.toml --redact --no-banner ./path

# a git repository / history
gitleaks git --config gitleaks.toml --redact

# gitleaks < 8.30.0 has no `dir` subcommand
gitleaks detect --no-git --config gitleaks.toml -s ./path
```

Copy it to `.gitleaks.toml` in your repository and gitleaks picks it up without
`--config` (the [`gitleaks` pre-commit hook](https://github.com/gitleaks/gitleaks)
does the same).

**This file is a complete config, not an addition to the defaults.** gitleaks
does not merge configs: passing `--config` replaces the default rule set, so the
5 rules above are the only rules active.

`[extend]` does not solve that by itself (measured on 8.30.1): `path = "..."`
brings in the other file's rules but drops the defaults, `useDefault = true`
brings in the defaults but drops `path`, and setting both silently ignores
`path`. To keep gitleaks' defaults **and** these 5 rules, use a config with

```toml
[extend]
useDefault = true

# then paste the [[rules]] blocks from gitleaks.toml here
```

which was verified to find both a default-rule token (`ghp_...`) and
`PGPASSWORD=...` from this preset.

## Scanning agent transcripts

Coding agents store the commands they run — including the ones with passwords
in them — in transcript files. Point the script at those directories:

```sh
scripts/scan-agent-transcripts.sh                      # auto-detects common dirs
scripts/scan-agent-transcripts.sh ~/.claude/projects ~/.codex/sessions
GITLEAKS=/path/to/gitleaks scripts/scan-agent-transcripts.sh /some/dir
```

Default paths: `~/.claude/projects`, `~/.codex/sessions`, `~/.hermes/sessions`,
`~/.local/share/opencode`. Exit code is 0 when clean, 1 when it found something,
2 when nothing could be scanned. Secrets are redacted in the report
(`--redact`); the report still tells you the rule, file and line so you can
rotate the credential.

## Rules deliberately not included

- `docker login --password-stdin`: the recommended CI idiom is
  `echo "$TOKEN" | docker login --password-stdin`, so a rule matching it fires
  on correctly-configured pipelines (2/2 standard CI samples fired).
- `mysql -p<password>`: `-p` is a shared flag (`-P` is the port, a bare `-p`
  means "prompt"), so the password cannot be separated from the port reliably.
  That sample is in the corpus and must stay clean.
- `anthropic-api-key`: already defined upstream (`cmd/generate/config/rules/anthropic.go`).
- `postgres://user:pass@host`: covered by an open upstream PR (#2280).

## Why the allowlists look the way they do

Every rule requires a literal secret value and rejects: `<placeholder>`,
`$VAR`, `${VAR}`, `$(command)`, `${{ secrets.X }}`, `xxxx` / `****` / `....`,
`change_me`, `password` / `passwd` / `secret` / `example`, `your_*`.
`ansible-password-var` additionally rejects `{{ ... }}` (vault refs);
`redis-url-credential` handles `rediss://` and leaves sentinel URIs and
credential-less URLs alone.

The allowlist work is the substance of the preset. An earlier draft of the same
rules, without the allowlists, produced 9 false positives against 6 true
positives on the corpus (precision 40%). With them: 5/5 and 0 FP.

## Testing

```sh
GITLEAKS=/path/to/gitleaks test/run.sh
```

`test/run.sh` asserts the preset fires on exactly the 5 expected (rule, file)
pairs, nothing else in the corpus, and that the default config finds none of
them. CI runs it on gitleaks 8.28.0 and 8.30.1 for every push and once a week.

Corpus layout (`test/corpus`, 28 files, all synthetic):
- 5 positives, one per rule;
- 22 benign files: CI idioms, README tutorials, `.env` examples, placeholders,
  vault refs, port flags, hashes, sentinel and credential-less URIs;
- 1 non-target positive (`p_mysqldash.txt`) that must not fire because the rule
  for it was deliberately left out.

## Limits

- gitleaks rules are [RE2](https://github.com/google/re2/wiki/Syntax): no
  backreferences, so quote handling lives in the regex and allowlists, not in
  `\1` (a backreference panics gitleaks at config compile time — it is not
  documented in CONTRIBUTING).
- only literal values are caught; a secret assembled at runtime or split across
  lines is out of reach.
- this is detection, not prevention: when it fires, rotate the credential.
  `--redact` only hides the value in the report.

## Status

Proposed upstream as [gitleaks#2388](https://github.com/gitleaks/gitleaks/issues/2388)
(2026-11-29). No maintainer response as of 2026-12-23, so this repo keeps the
measured preset usable in the meantime. If upstream accepts, the rules go in as
one PR per rule and this repo stays as the reference config.

## License

MIT — see [LICENSE](LICENSE).

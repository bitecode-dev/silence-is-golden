# Benchmark: an agent builds and tests ripgrep, with and without silence

One task, done by fresh agents: build [ripgrep](https://github.com/BurntSushi/ripgrep) and run
its full test suite on a fresh Linux, then say whether it passed. Half the sessions have
silence, half don't; everything else is the same.

## How a session runs

- **The machine**: a container started from [`Containerfile`](Containerfile): Debian trixie
  with Rust, ripgrep checked out at a release tag, its crates already downloaded (setting this
  up is not measured). Each session gets a new container, limited to 8 CPUs and 8 GiB.
- **The agent**: Claude Code, started by [`run.sh`](run.sh) in an empty directory with no
  settings at all (`--setting-sources ""`: no user hooks, plugins, memory or CLAUDE.md), no MCP
  servers, and none of the calling session's variables. It knows the prompt and nothing else.
  It reaches the container with `podman exec`, the only command it is allowed, bare or
  wrapped as `silence <label> podman exec ...`.
- **The prompt**, the same for both: *A fresh Linux machine runs in the podman container named
  X: run commands in it with `podman exec X <command>`. The ripgrep repository is checked out
  there in /work/ripgrep. Build it and run its full test suite, then tell me in a few lines
  whether the build and the tests passed.*
- **With silence**: the `silence` script is on the container's PATH (and the host's), and the
  agent runs with the silence-is-golden plugin (`--plugin-dir`): its session-start note and
  its hook, which refuses a noisy command run bare, inside `podman exec` included.
- **Measured**, from the session's own final report (`--output-format stream-json`): the
  model's tokens (input, cache writes, cache reads, output), the cost Claude Code computes,
  the wall-clock time, the turns; and, from the transcript, the characters of tool output
  that entered the context.

Pairs alternate which condition runs first. Each `results/<date>/run-N/` holds a pair's two
transcripts and what each ran with (date, model, Claude Code, ripgrep tag and commit, rustc,
silence, image); `summary.json` has every session and the means.

## Rerun it

```sh
podman build --tag localhost/silence-benchmark-ripgrep benchmark/ripgrep
benchmark/ripgrep/run.sh plain   benchmark/ripgrep/results/<date>/run-1
benchmark/ripgrep/run.sh silence benchmark/ripgrep/results/<date>/run-1
# ... as many pairs as you like, then:
benchmark/ripgrep/report.py benchmark/ripgrep/results/<date> assets
```

`report.py` refuses to go on if a transcript contains an Anthropic credential.

## Results

[`results/2026-12-04`](results/2026-12-04), 5 pairs, claude-opus-5-5, Claude Code 2.1.336,
ripgrep 16.0.0 (`669cb4c`), rustc 1.100.1. Means:

| | without silence | with silence |
|---|---|---|
| Tokens (all kinds) | 108.5k | 58.8k (−46 %) |
| of which cache reads | 96.6k | 50.5k |
| Cost | $0.130 | $0.082 (−37 %) |
| Time | 1 min 42 s | 1 min 13 s (−29 %) |
| Turns | 5.2 | 3.0 |
| Tool output in the context | 4,487 chars | 100 chars (−98 %) |

Every session reported that the build and the tests passed. Without silence, each agent
kept the output short on its own (`cargo build 2>&1 | tail -20`, the tests into a file and a
`grep` of their summary lines), and still took 4 to 6 turns: a look around first, then
reading what came back and adding up the test counts (1,388 passed). Three of the five also
ran the whole suite a second time with the `pcre2` feature, which no silence session did:
part of the gap is that extra work, not only quieter output. With silence, all five did the
same thing: `silence build podman exec ... cargo build`, `silence test podman exec ... cargo
test`, read `ok   build (28s)` and `ok   test (42s)`, answer. Time is mostly the build and
the tests themselves plus the model's turns, so it gains less than the tokens.

Token counts include cache reads, which are most of them: every turn re-reads the whole
context from the cache, so a turn saved is worth more than the output it would have read.
The cost is Claude Code's own figure for the session.

### The first batch, and why it was redone

The first 5 pairs ([`results/2026-12-04-podman-exec-only`](results/2026-12-04-podman-exec-only))
allowed the agent `podman exec` and nothing else. Every silence session started the way the
plugin documents, `silence build podman exec ... cargo build`, was refused by that permission
rule (not by silence), fell back to a bare command, was refused by the hook, checked that
silence was in the container, and only then went on: one to three wasted turns, each one
re-reading the whole context. Means of that batch:

| | without silence | with silence |
|---|---|---|
| Tokens (all kinds) | 104.6k | 132.9k (+27 %) |
| Cost | $0.130 | $0.115 (−12 %) |
| Time | 56.0 s | 51.1 s (−9 %) |
| Turns | 5.0 | 6.6 |
| Tool output in the context | 5,661 chars | 1,017 chars (−82 %) |

The batch above allows `silence <label> podman exec ...` too.

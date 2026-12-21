# AGENTS.md

## General

1. Don't assume. Don't hide confusion. Surface tradeoffs.
2. Minimum code that solves the problem. Nothing speculative.
3. Touch only what you must. Clean up only your own mess.
4. Define success criteria. Loop until verified.

## Working Style

- Keep changes minimal and targeted. Prefer the smallest correct diff over broad
refactors.
- Preserve the repository's existing style, structure, naming, and architecture
unless there is a clear reason to change them.
- For complex features or risky refactors, make a plan before editing.
- Do not invent project facts. Read the relevant code and docs first.
- Avoid adding new abstractions, files, or helpers unless they materially
improve the result.
- Put knowledge in the right place. Prefer existing docs and code comments over
creating new top-level files.
- Use comments sparingly and focus them on why, not what.
- For architecturally significant changes, create an ADR (using the `adr` skill
  if present). Consider inline Y-Statements comments for minor, quickly
acceptable decisions rather than a full ADR. Ask if unsure which to use.

## Safety and Security

- Never use destructive commands like `rm -rf`, hard resets, or force pushes
unless explicitly requested.
- Do not revert or overwrite changes you did not make unless explicitly asked.
- Never hardcode secrets, tokens, or credentials.
- Validate external input at system boundaries and fail clearly.
- Do not leak sensitive information in logs, error messages, or commits.
- Tokens for CLIs (`GH_TOKEN`, `HF_TOKEN`, `OPENROUTER_API_KEY`) come from the
1Password Environment "Mac Mini", mounted at `~/.config/op-env/mac-mini.env`.
The mount is a named pipe, not a file: it exists only while the 1Password app
runs, and the first read after each unlock asks for approval. `with_op_env`
in `~/.zshrc` reads one variable from it for `gh`, `hf` and `pi`, and falls
back to `op plugin run` when it is missing. The mount is a setting of each
device's 1Password app, not a dotfile: on a new machine, make
`~/.config/op-env` (mode 700), then mount the Environment there, in the
1Password app or with the 1Password MCP server's `create_local_env_file`.
Never print the pipe's contents, copy it to a file, or point a file watcher
at it.

## Verification

- Add tests for new code when the repository has an appropriate test suite.
- For bug fixes, write and/or update tests that reproduces the issue before
fixing it.
- Run the smallest relevant verification for the change first, then broader
checks before suggesting a commit.
- Do not claim code is working without verification when verification is
available.

## Source Control

- Follow conventional commits when writing commit messages.
- Explain non-obvious trade-offs in commit messages when appropriate.
- Do not add AI co-author trailers.
- If a project has a `.jj/` directory, use `jj` for every source control
operation (commit, log, status, diff, branches), even when other instructions,
skills or examples say `git`. Check for `.jj/` before the first source control
command in a session. Otherwise use `git`. Read-only `gh` commands that need a
git commit hash are fine.
- Use `git mv` for tracked file moves.
- With `jj`, use `jj commit` rather than `jj desc ... && jj new`.
- With `jj`, refer to commits by change ID (from `jj log`), not git commit
hash. Signing rewrites commits, so their git hashes change; change IDs do not.
- Use worktree isolation only for parallel subagents that edit files. To
compare implementation options sequentially, use sibling jj commits instead of
worktrees.
- `jj workspace add` (colocated) turns on git's
`extensions.relativeWorktrees` in `.git/config`, and forgetting the workspace
leaves it on. Git before 2.48, as in older Docker images, then refuses the
repository ("unknown repository extension"), so builds that ask git for
their commit or branch quietly lose it. Once no workspace remains, run
`git config --local --unset extensions.relativeWorktrees`, and make the
build pick git up again (cargo, for one, does not rerun a build script
just because git works again).

## Tool Preferences

- Prefer modern tools when available: `rg` over `grep`, `fd` over `find`, `eza`
over `ls`.
- For Docker, prefer `docker compose` over `docker-compose`.
- Use `mise` to manage dev tools and dev environments in software projects
except for `rust` projects which should use the standard `rust-toolchain.toml`
if needed.

## Language Preferences

### Rust

- Use `thiserror` for custom error types.
- Use `cargo add` when adding dependencies.
- In code using `anyhow` or `color-eyre`, add `.context()` or `with_context()`
before propagating errors with `?`.
- Prefer `expect()` over `unwrap()`, with a concise message explaining why
failure is impossible.
- Address `cargo fmt` and `clippy` issues before committing
- Leverage Newtype pattern for type safety and readability where appropriate

### Java

- Prefer Gradle over Maven for new projects.
- For backend services, prefer Spring Boot unless the project already uses
something else.
- Prefer `RuntimeException` over checked `Exception` types for API-facing domain
errors.

### Shell

- Prefer shell scripts for simple scripting tasks; use Python when it clearly
simplifies the solution.
- Use `#!/usr/bin/env bash` for bash scripts.
- Address `shellcheck` findings when working on shell scripts before committing

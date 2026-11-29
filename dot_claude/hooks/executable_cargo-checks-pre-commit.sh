#!/usr/bin/env bash
# PreToolUse hook: run cargo fmt --check and cargo clippy before any commit or push.
# Exits 2 to block the operation and surface the failure to Claude.
set -uo pipefail

input=$(cat)
command=$(jq -r '.tool_input.command // empty' <<< "$input")
cwd=$(jq -r '.cwd // empty' <<< "$input")

# Intercept commits (jj commit, jj describe, git commit) and pushes (jj git push, git push)
# Note: `jj describe -m ... && jj new` is equivalent to `jj commit` — catch both.
# Global options may sit between the tool and the subcommand (`jj -R DIR commit`,
# `git -C DIR commit`), so match the subcommand anywhere in the same command.
[[ "$command" =~ (^|[^[:alnum:]_-])jj[[:space:]][^\;\&\|]*(commit|describe|git[[:space:]]+push) ||
   "$command" =~ (^|[^[:alnum:]_-])git[[:space:]][^\;\&\|]*(commit|push) ]] || exit 0

# The commit may target another directory than the session cwd (e.g. a jj
# workspace used by a parallel agent): honor `cd DIR && ...`, `jj -R DIR`,
# `jj --repository DIR` and `git -C DIR`, so each workspace is checked against
# its own tree.
dir="${cwd:-$(pwd)}"

# Prints TARGET resolved against BASE when it names a directory, else BASE.
resolve_dir() {
    local base="$1" target="$2"
    target="${target%\"}"; target="${target#\"}"; target="${target%\'}"; target="${target#\'}"
    target="${target/#\~/$HOME}"
    [[ "$target" == /* ]] || target="$base/$target"
    if [[ -d "$target" ]]; then echo "$target"; else echo "$base"; fi
}

if [[ "$command" =~ ^[[:space:]]*cd[[:space:]]+([^[:space:]\;\&]+) ]]; then
    dir=$(resolve_dir "$dir" "${BASH_REMATCH[1]}")
fi
# Directory the commit command runs in, before its own -R/-C options; the
# file-list helper below applies those itself.
base_dir="$dir"
if [[ "$command" =~ (jj[[:space:]]+(-R|--repository)[[:space:]=]+|git[[:space:]]+-C[[:space:]]+)([^[:space:]\;\&]+) ]]; then
    dir=$(resolve_dir "${cwd:-$(pwd)}" "${BASH_REMATCH[3]}")
fi

# Walk up from the target dir to find the cargo workspace/project root
cargo_root=""
while [[ "$dir" != "/" ]]; do
    if [[ -f "$dir/Cargo.toml" ]]; then
        cargo_root="$dir"
        break
    fi
    dir=$(dirname "$dir")
done

# Not a Rust project — allow the operation
[[ -n "$cargo_root" ]] || exit 0

# Skip the checks when the commit provably touches no Rust-related files, e.g.
# a docs-only `jj commit docs/x.md` while unrelated Rust work is in progress.
# The helper exits 0 only when it parsed exactly one commit, listed its files
# and found none that matter to fmt/clippy (also for `--help`). Pushes,
# unknown options and errors exit non-zero, so the checks run as before.
no_rust_changes_py=$(cat <<'PY'
import os, re, shlex, subprocess, sys

command, base_dir = sys.argv[1], sys.argv[2]
RUST = re.compile(
    r"(^|/)([^/]*\.rs|Cargo\.(toml|lock)|rust-toolchain(\.toml)?"
    r"|\.?(clippy|rustfmt)\.toml|\.cargo/config(\.toml)?)$"
)
SKIP, CHECK = 0, 1

# Known options: those taking a value, and plain flags. Anything else is
# unknown and forces the checks rather than risk misreading a path list.
JJ_GLOBAL_VALUE = {"-R", "--repository", "--at-op", "--at-operation",
                   "--config", "--config-file", "--color"}
JJ_GLOBAL_FLAG = {"--ignore-working-copy", "--no-integrate-operation",
                  "--ignore-immutable", "--debug", "--quiet", "--no-pager"}
JJ_SUB = {
    "commit": ({"-m", "--message", "--tool"}, {"-i", "--interactive", "--editor"}),
    "describe": ({"-m", "--message", "-r", "--revision"}, {"--stdin", "--editor"}),
}
# Only a path is ever forwarded to the helper's own git/jj calls. Config
# options (`git -c`, `jj --config`) are never forwarded: this hook runs before
# the permission prompt, so forwarding them would execute settings such as
# core.fsmonitor from a command the user may still deny. A `git -c` command
# is therefore unknown and gets the full checks.
GIT_GLOBAL_VALUE = {"-C"}
GIT_COMMIT_VALUE = {"-m", "--message", "-F", "--file", "-C", "--reuse-message",
                    "-c", "--reedit-message", "--author", "--date", "-t",
                    "--template", "--fixup", "--squash", "--cleanup", "--trailer"}
GIT_COMMIT_FLAG = {"-a", "--all", "-v", "--verbose", "-q", "--quiet", "-s",
                   "--signoff", "--no-signoff", "-n", "--no-verify", "--verify",
                   "--amend", "--no-edit", "-e", "--edit", "--allow-empty",
                   "--allow-empty-message", "--no-post-rewrite", "-i",
                   "--include", "-o", "--only", "--reset-author", "-S",
                   "--gpg-sign", "--no-gpg-sign", "--status", "--no-status"}


class Unknown(Exception):
    pass


def take_value(args, i, opt):
    if i >= len(args):
        raise Unknown(opt)
    return args[i]


def parse(args, value_opts, flag_opts):
    """Split args into (options, positionals); raise Unknown when unsure."""
    opts, positional, i = {}, [], 0
    while i < len(args):
        a = args[i]
        if a == "--":
            positional += args[i + 1:]
            break
        if a in ("-h", "--help"):
            opts["help"] = True
        elif a.startswith("--"):
            name, eq, val = a.partition("=")
            if name in value_opts:
                if not eq:
                    i += 1
                    val = take_value(args, i, a)
                opts.setdefault(name, []).append(val)
            elif name in flag_opts and not eq:
                opts[name] = True
            else:
                raise Unknown(a)
        elif a.startswith("-") and len(a) > 1:
            # Short option cluster such as `-am msg` or `-mmsg`.
            for j, ch in enumerate(a[1:], start=1):
                name = "-" + ch
                if name in value_opts:
                    val = a[j + 1:]
                    if not val:
                        i += 1
                        val = take_value(args, i, a)
                    opts.setdefault(name, []).append(val)
                    break
                if name not in flag_opts:
                    raise Unknown(a)
                opts[name] = True
        else:
            positional.append(a)
        i += 1
    return opts, positional


def files(argv):
    out = subprocess.run(argv, cwd=base_dir, capture_output=True, text=True, check=True)
    return [line for line in out.stdout.splitlines() if line]


def jj_files(args):
    sub_index = next(i for i, a in enumerate(args) if a in JJ_SUB)
    sub = args[sub_index]
    pre_opts, pre_positional = parse(args[:sub_index], JJ_GLOBAL_VALUE, JJ_GLOBAL_FLAG)
    if pre_positional:
        raise Unknown("positional before subcommand")
    opts, positional = parse(args[sub_index + 1:], JJ_SUB[sub][0] | JJ_GLOBAL_VALUE,
                             JJ_SUB[sub][1] | JJ_GLOBAL_FLAG)
    if opts.get("help"):
        return []
    repo = [r for o in (pre_opts, opts) for k in ("-R", "--repository") for r in o.get(k, [])]
    if len(repo) > 1:
        raise Unknown("repository")
    jj = ["jj"] + (["-R", repo[0]] if repo else [])
    if sub == "commit":
        return files(jj + ["diff", "-r", "@", "--name-only", "--"] + positional)
    revs = positional + opts.get("-r", []) + opts.get("--revision", [])
    if len(revs) > 1:
        raise Unknown("multiple revisions")
    return files(jj + ["diff", "-r", revs[0] if revs else "@", "--name-only"])


def git_files(args):
    global_opts, i = [], 0
    while i < len(args) and args[i] in GIT_GLOBAL_VALUE and i + 1 < len(args):
        global_opts += args[i:i + 2]
        i += 2
    if i >= len(args) or args[i] != "commit":
        raise Unknown("not a plain git commit")
    opts, pathspecs = parse(args[i + 1:], GIT_COMMIT_VALUE, GIT_COMMIT_FLAG)
    if opts.get("help"):
        return []
    git = ["git", "--no-pager", "-c", "core.fsmonitor=false"] + global_opts
    staged = files(git + ["diff", "--cached", "--name-only"])
    if pathspecs:
        listed = files(git + ["diff", "HEAD", "--name-only", "--"] + pathspecs)
        return listed + (staged if opts.get("-i") or opts.get("--include") else [])
    if opts.get("-a") or opts.get("--all"):
        return files(git + ["diff", "HEAD", "--name-only"])
    return staged


def main():
    lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|")
    lexer.whitespace_split = True
    segments, current = [], []
    for token in lexer:
        if token and set(token) <= set(";&|"):
            segments.append(current)
            current = []
        else:
            current.append(token)
    segments.append(current)

    commits = []
    for seg in segments:
        tool = os.path.basename(seg[0]) if seg else ""
        if tool not in ("jj", "git"):
            continue
        args = seg[1:]
        if "push" in args:
            return CHECK
        if tool == "jj" and any(a in JJ_SUB for a in args):
            commits.append(jj_files(args))
        elif tool == "git" and "commit" in args:
            commits.append(git_files(args))
    if len(commits) != 1:
        return CHECK
    return CHECK if any(RUST.search(f) for f in commits[0]) else SKIP


try:
    sys.exit(main())
except Exception:
    sys.exit(CHECK)
PY
)
if python3 -I -c "$no_rust_changes_py" "$command" "$base_dir" 2>/dev/null; then
    exit 0
fi

cd "$cargo_root" || exit 0

# Auto-format if needed, then verify it's clean.
if ! cargo fmt --check &>/dev/null; then
    echo "Auto-running cargo fmt..." >&2
    if ! cargo fmt 2>&1; then
        echo "cargo fmt failed — cannot proceed with commit." >&2
        exit 2
    fi
fi

if ! output=$(cargo clippy --all-targets -- -D warnings 2>&1); then
    echo "cargo clippy failed. Fix warnings before committing." >&2
    echo "$output" >&2
    exit 2
fi

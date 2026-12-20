---
name: gh-tokens
description: Choose and use the right GitHub identity for gh commands inside a dev container, where a project's tokens come from a per-repository file rather than GH_TOKEN. Use when running gh commands that write (issues, pull requests, comments, releases), when gh reports not logged in or lacks a permission, when work spans repositories of two owners, or when deciding which token a command should run as.
---

# gh-tokens

A dev container mounts this repository's GitHub tokens at `~/.config/gh-tokens.ini` and renders the default one into `~/.config/gh/hosts.yml` at start. So plain `gh` already works, authenticated as one account, with no token in the environment.
`gh-tokens.ini` lives on the host at `~/.config/devcontainer/<project directory name>/gh-tokens.ini`, and it is mounted read only.
If you need a change, ask the person to modify this file.

## Pick a profile without reading the secrets

The file holds credentials. Never `cat` it, never `echo "$GH_TOKEN"`, never print a token into a log, a commit, or a command line. Names and descriptions are enough, and are safe to print:

```sh
git config -f ~/.config/gh-tokens.ini --get-regexp '^profile\..*\.description$'
```

which prints, for example:

```text
profile.orgrepo.description myorg/orgrepo: issues and pull requests, read and write
profile.repo2.description user/repo2: issues only
```

Pick the profile whose description covers the repository and the action. If none does, or two would do and the choice is not obvious, ask rather than guess: the account you run as signs the issue, the comment, or the pull request, and it cannot be un-signed afterwards.

## Run as a profile

```sh
gh-token orgrepo -- gh issue close 42
gh-token orgrepo -- gh pr comment 7 --body-file note.md
```

`gh-token <profile> -- <command>` exports that profile's token to the command and nothing else, so the identity stays in the command line instead of in global state.
Everything after `--` is run verbatim, so any `gh` (or other) invocation works. `gh-token --help` is the whole interface.
Prefer the default profile when it has access: pass no `gh-token` at all then, and just run `gh`.

## Rules

- One profile per token, one file per project. A fine grained token (`github_pat_…`) can only reach repositories of a single owner, so a repository of another owner needs its own profile.
- A classic token (`ghp_…`) spans owners but is all-or-nothing; if a task needs a permission the fine grained token lacks, report it instead of reaching for a broader credential.
- Do not add, edit, or reorder profiles. The file is the person's to own, and it holds credentials.
- Do not export `GH_TOKEN` in your shell: `gh` prefers it over the rendered configuration, which makes every later command in the session run as a different account than it appears to.
- The token authenticates the API call. It does not change commit authorship, which comes from `git config user.email` (git itself goes over the SSH agent, not over the token).

## If a command fails

- `gh: HTTP 403` / `Resource not accessible by personal access token`: the profile lacks that permission or that repository. Re-read the descriptions and try the other profile explicitly; if none fits, tell the person which permission to add, on which token, for which repository.
- `gh: command not found` or no output from `gh auth status`: the container was started from an image older than this feature, or the mount is missing. Report it; do not install anything.
- `gh-token: no /home/user/.config/gh-tokens.ini`: the host file does not exist for this project directory. Give the person the exact host path to create.

# tooling

Version-controlled shell functions.

## Setup

```sh
./install.sh   # adds `source .../zsh/init.zsh` to ~/.zshrc
exec zsh
```

## Layout

- `zsh/init.zsh` — entry point; sources every `zsh/functions/*.zsh`
- `zsh/functions/worktree.zsh` — `wt` (new, existing, go, remove, list, clean, setup), `cdwt`, `rmwt`, `prepare-worktree`, `sync-envs`
- `zsh/functions/ecosystem.zsh` — `set-path`, `what-path`

Add new functions by dropping a `*.zsh` file into `zsh/functions/`. Edits take effect in new shells (or `source ~/.zshrc`).

## `wt`

Works in any git repo. Worktrees go in `<worktree folder>/<repo>/<branch>`.

- **First run** asks for the worktree folder (and offers to create it), then saves it to
  `~/.config/wt/config` (`$XDG_CONFIG_HOME/wt/config`). Change it later with `wt setup`.
- **Base branch** for `wt new` is the repo's default branch: `origin/HEAD`, else what the
  remote reports, else `main`/`master`. Repos without an `origin` branch from the local branch.
- **Outside a repo**, every command asks which repo in the worktree folder to use.
- **New worktrees** get dependencies installed (pnpm, yarn, bun or npm, picked by lockfile;
  `--skip-install` skips it) and gitignored `.env` files copied from the main repo.

The config file is zsh, so it can also define a hook that runs in each new worktree:

```zsh
WT_DIR="$HOME/Projects/worktrees"

wt_post_create() {   # $1 = repo name, $2 = main repo path
  if [[ $1 == my-repo ]]; then
    ./scripts/bootstrap
  fi
}
```

## `wt clean`

Interactive cleanup of every worktree of the current repo (including nested ones).
Finished worktrees — merged, squash-merged, or remote branch deleted — are preselected.
Merged and squash-merged worktrees are force-removed even with uncommitted changes
(leftovers like `.superpowers/`); the confirm prompt lists them first. Unmerged
worktrees with changes are never preselected and git refuses to remove them.
Branches are kept, so no commits are lost. Afterwards it runs `pnpm store prune` (pnpm repos only)
and reports the disk space freed.

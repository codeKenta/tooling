# tooling

Version-controlled shell functions.

## Setup

```sh
./install.sh   # adds `source .../zsh/init.zsh` to ~/.zshrc
exec zsh
```

## Layout

- `zsh/init.zsh` — entry point; sources every `zsh/functions/*.zsh`
- `zsh/functions/worktree.zsh` — `wt` (new, existing, ls, rm, cd [interactive without a branch], clean), `cdwt`, `rmwt`, `prepare-worktree`, `sync-envs`, `set-path`

Add new functions by dropping a `*.zsh` file into `zsh/functions/`. Edits take effect in new shells (or `source ~/.zshrc`).

## `wt clean`

Interactive cleanup of every worktree of the current repo (including nested ones).
Finished worktrees — merged, squash-merged, or remote branch deleted — are preselected.
Merged and squash-merged worktrees are force-removed even with uncommitted changes
(leftovers like `.superpowers/`); the confirm prompt lists them first. Unmerged
worktrees with changes are never preselected and git refuses to remove them.
Branches are kept, so no commits are lost. Afterwards it runs `pnpm store prune`
and reports the disk space freed.

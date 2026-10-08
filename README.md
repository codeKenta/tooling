# tooling

Version-controlled shell functions.

## Setup

```sh
./install.sh   # adds `source .../zsh/init.zsh` to ~/.zshrc
exec zsh
```

## Layout

- `zsh/init.zsh` — entry point; sources every `zsh/functions/*.zsh`
- `zsh/functions/worktree.zsh` — `wt`, `cdwt`, `rmwt`, `prepare-worktree`, `sync-envs`, `set-path`

Add new functions by dropping a `*.zsh` file into `zsh/functions/`. Edits take effect in new shells (or `source ~/.zshrc`).

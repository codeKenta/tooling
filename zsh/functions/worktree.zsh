# Git worktree helpers that work for any repo.
#
# Worktrees live in $WT_DIR/<repo-name>/<branch>. WT_DIR comes from the config
# file (${XDG_CONFIG_HOME:-~/.config}/wt/config), written by first-run setup or
# `wt setup`. The config is plain zsh, so it can also define a hook:
#
#   wt_post_create() {   # runs inside a new worktree; $1 = repo name, $2 = main repo path
#     ...
#   }

_wt_config_file() {
  print -r -- "${XDG_CONFIG_HOME:-$HOME/.config}/wt/config"
}

# Loads the config, running first-time setup if WT_DIR isn't set yet.
_wt_load_config() {
  local f
  f="$(_wt_config_file)"
  [ -f "$f" ] && source "$f"
  [ -n "${WT_DIR:-}" ] || _wt_setup
}

# Asks where worktrees should live, offers to create the folder, and saves it.
_wt_setup() {
  local f
  f="$(_wt_config_file)"

  if [[ ! -t 0 ]]; then
    echo "❌ wt is not set up. Run 'wt setup' in an interactive shell, or write WT_DIR=... to $f"
    return 1
  fi

  local default="${WT_DIR:-}"
  if [ -z "$default" ]; then
    default="$HOME/worktrees"
    [ -d "$HOME/Projects/worktrees" ] && default="$HOME/Projects/worktrees"
  fi

  echo "🛠  wt setup: pick the folder where worktrees are created."
  echo "   Each repo gets its own subfolder: <folder>/<repo>/<branch>"

  local dir="${(D)default}"
  vared -p "Worktree folder (tab completes): " dir || return 1
  dir="${dir/#\~/$HOME}"
  if [ -z "$dir" ]; then
    echo "Cancelled"
    return 1
  fi
  dir="${dir:a}"

  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    echo "❌ $dir exists and is not a folder"
    return 1
  fi

  if [ ! -d "$dir" ]; then
    # Default yes: Enter or y creates it; any other key cancels.
    local reply
    read -k 1 "reply?${(D)dir} does not exist. Create it? [Y/n] "
    [[ "$reply" != $'\n' ]] && echo
    if [[ "$reply" != $'\n' && "$reply" != [yY] ]]; then
      echo "Cancelled"
      return 1
    fi
    mkdir -p "$dir" || return 1
  fi

  # Replace only the WT_DIR line so hooks and other settings in the file survive.
  mkdir -p "${f:h}" || return 1
  local -a lines
  [ -f "$f" ] && lines=("${(@f)$(grep -v '^WT_DIR=' "$f")}")
  print -rl -- "WT_DIR=${(qq)dir}" "${lines[@]}" > "$f"

  WT_DIR="$dir"
  echo "✅ Worktrees go in ${(D)dir} (saved to ${(D)f})"
}

# Prints the main worktree path of the repo containing $1 (default: cwd).
_wt_main_of() {
  git -C "${1:-.}" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p'
}

# Prints the main repo path for a repo folder under $WT_DIR.
_wt_main_for_dir() {
  local d="$1" m wt

  if [ -f "$d/.wt-main" ]; then
    m="$(<"$d/.wt-main")"
    if [ -d "$m" ] && git -C "$m" rev-parse --git-dir >/dev/null 2>&1; then
      print -r -- "$m"
      return 0
    fi
  fi

  # No marker (folder made before it existed): ask any worktree inside.
  # The .git check stops git from walking up into a parent repo.
  for wt in "$d"/*(N/); do
    [ -e "$wt/.git" ] || continue
    m="$(_wt_main_of "$wt")"
    if [ -n "$m" ]; then
      print -r -- "$m"
      return 0
    fi
  done
  return 1
}

# Picker over the repos that have a folder in $WT_DIR. Sets REPLY to the main repo path.
_wt_pick_repo() {
  local -a items mains
  local d m
  for d in "$WT_DIR"/*(N/); do
    m="$(_wt_main_for_dir "$d")" || continue
    items+=("${d:t}"$'\t'"${(D)m}")
    mains+=("$m")
  done

  if (( ${#mains} == 0 )); then
    echo "❌ Not inside a git repository, and no repos found in ${(D)WT_DIR}"
    echo "   cd into a repo and run wt there first."
    return 1
  fi

  echo "Not inside a git repository — pick one:"
  _wt_select "↑↓ move · enter select · q cancel" 36 "${items[@]}" || return 1
  REPLY="${mains[$REPLY]}"
}

# Sets the caller's MAIN, REPO_NAME and REPO_WORKTREES_DIR: from the current repo,
# or from a picker when run outside one.
_wt_resolve_repo() {
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    MAIN="$(_wt_main_of)"
  else
    _wt_pick_repo || return 1
    MAIN="$REPLY"
  fi

  REPO_NAME="${MAIN:t}"
  REPO_WORKTREES_DIR="$WT_DIR/$REPO_NAME"

  # Remember the main repo so the picker can find it from anywhere later.
  [ -d "$REPO_WORKTREES_DIR" ] && print -r -- "$MAIN" > "$REPO_WORKTREES_DIR/.wt-main"
  return 0
}

_wt_has_origin() {
  git -C "$1" remote get-url origin >/dev/null 2>&1
}

# Prints the default branch (main, master, …) of the repo at $1.
_wt_default_branch() {
  local main="$1" ref b

  if _wt_has_origin "$main"; then
    ref="$(git -C "$main" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"
    if [ -n "$ref" ]; then
      print -r -- "${ref#origin/}"
      return 0
    fi

    # origin/HEAD isn't set (e.g. repo was git init'ed, not cloned): ask the remote and cache it.
    ref="$(git -C "$main" remote show origin 2>/dev/null | sed -n 's/^ *HEAD branch: //p')"
    if [ -n "$ref" ] && [ "$ref" != "(unknown)" ]; then
      git -C "$main" remote set-head origin "$ref" >/dev/null 2>&1
      print -r -- "$ref"
      return 0
    fi

    for b in main master; do
      if git -C "$main" show-ref --verify --quiet "refs/remotes/origin/$b"; then
        print -r -- "$b"
        return 0
      fi
    done
  fi

  for b in main master; do
    if git -C "$main" show-ref --verify --quiet "refs/heads/$b"; then
      print -r -- "$b"
      return 0
    fi
  done

  echo "❌ Could not work out the default branch of $main" >&2
  return 1
}

# Prints the ref to branch from: origin/<branch> when there's an origin, else the local branch.
_wt_base_ref() {
  if _wt_has_origin "$1"; then
    print -r -- "origin/$2"
  else
    print -r -- "$2"
  fi
}

# Copies gitignored env files from the main repo into the current worktree,
# rewriting the main repo path to the worktree path. Run from the worktree root.
sync-envs() {
  # err_return (not errexit): errexit would kill the interactive shell on failure.
  # localoptions restores the caller's options when the function returns.
  setopt localoptions err_return no_unset pipe_fail

  local OLD_ROOT NEW_ROOT
  if ! NEW_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    echo "❌ Not inside a git repository"
    return 1
  fi
  OLD_ROOT="$(_wt_main_of)"

  if [ "$OLD_ROOT" = "$NEW_ROOT" ]; then
    echo "❌ This is the main repo; run sync-envs from a worktree"
    return 1
  fi

  echo "🔁 Syncing env files from:"
  echo "   $OLD_ROOT → $NEW_ROOT"

  # Directories to skip entirely. Worktrees nested inside the main repo are pruned so
  # their env files aren't copied over: the usual locations by name (covers stale or
  # unregistered ones), plus every registered worktree under it.
  local -a prune=(
    -name node_modules -o -name dist -o -name .nx -o -name .git
    -o -path "$OLD_ROOT/.worktrees" -o -path "$OLD_ROOT/.claude/worktrees"
  )
  local wt
  while IFS= read -r wt; do
    [[ "$wt" == "$OLD_ROOT"/* ]] && prune+=( -o -path "$wt" )
  done < <(git -C "$OLD_ROOT" worktree list --porcelain | sed -n 's/^worktree //p')

  find "$OLD_ROOT" \
    \( "${prune[@]}" \) -prune -o \
    -type f \
    \( -name ".env" -o -name ".env.*" -o -name "*.env" \) \
    ! -name "*.example" \
    -print \
    | while read -r src; do

      local rel="${src#$OLD_ROOT/}"
      local dest="$NEW_ROOT/$rel"

      mkdir -p "$(dirname "$dest")"

      if [ ! -e "$dest" ]; then
        sed "s|$OLD_ROOT|$NEW_ROOT|g" "$src" > "$dest"
        echo "✅ copied $rel"
      else
        echo "⏭ skipped $rel"
      fi
    done

  echo "🎉 Done"
}

# Installs JS dependencies with whichever package manager the lockfile points to.
# Does nothing in repos without one.
_wt_install() {
  local pm
  if [ -f pnpm-lock.yaml ]; then pm=pnpm
  elif [ -f yarn.lock ]; then pm=yarn
  elif [ -f bun.lock ] || [ -f bun.lockb ]; then pm=bun
  elif [ -f package-lock.json ]; then pm=npm
  else return 0
  fi

  if ! command -v "$pm" >/dev/null; then
    echo "⚠️  Found a $pm lockfile but $pm is not installed; skipping install"
    return 0
  fi

  echo "📦 $pm install"
  "$pm" install
}

# Gets a fresh worktree ready: install deps, copy env files, then run the
# user's wt_post_create hook if the config defines one. Run from the worktree root.
prepare-worktree() {
  local do_install=true
  [[ "${1:-}" == "--skip-install" ]] && do_install=false

  local main
  main="$(_wt_main_of)"

  if $do_install; then
    _wt_install || return 1
  fi
  sync-envs || return 1

  if (( $+functions[wt_post_create] )); then
    wt_post_create "${main:t}" "$main" || return 1
  fi
}

_wt_usage() {
  echo "Usage:"
  echo "  wt new [--skip-install] <branch-name> [base-branch]   (base defaults to the repo's main/master)"
  echo "  wt existing [--skip-install] <branch-name>"
  echo "  wt ls"
  echo "  wt rm [branch-name]   (no branch: pick interactively)"
  echo "  wt cd [branch-name]   (no branch: pick interactively)"
  echo "  wt clean"
  echo "  wt setup              (change the worktree folder)"
  echo
  echo "Outside a repo, wt asks which repo in ${(D)${WT_DIR:-<worktree folder>}} to use."
}

wt() {
  case "${1:-}" in
    setup) _wt_setup; return ;;
    new|existing|ls|rm|cd|clean) _wt_load_config || return 1 ;;
    *) _wt_load_config >/dev/null 2>&1; _wt_usage; return ;;
  esac

  local MAIN REPO_NAME REPO_WORKTREES_DIR
  _wt_resolve_repo || return 1

  case "$1" in
    new)
      local -a prepare_args=()
      local branch=""
      local base=""
      local -a pos_args=()

      local arg
      for arg in "${@:2}"; do
        case "$arg" in
          --skip-install) prepare_args=(--skip-install) ;;
          -i) ;; # install is the default now; accepted so old habits don't become a branch name
          *) pos_args+=("$arg") ;;
        esac
      done

      branch="${pos_args[1]:-}"
      base="${pos_args[2]:-}"

      if [ -z "$branch" ]; then
        echo "Usage: wt new [--skip-install] <branch-name> [base-branch]"
        return 1
      fi

      if [ -z "$base" ]; then
        base="$(_wt_default_branch "$MAIN")" || return 1
      fi

      local safe_branch="${branch//\//-}"
      local dir="$REPO_WORKTREES_DIR/$safe_branch"

      mkdir -p "$REPO_WORKTREES_DIR" || return 1
      print -r -- "$MAIN" > "$REPO_WORKTREES_DIR/.wt-main"

      local base_ref
      base_ref="$(_wt_base_ref "$MAIN" "$base")"

      if _wt_has_origin "$MAIN"; then
        git -C "$MAIN" fetch origin || return 1
        if ! git -C "$MAIN" show-ref --verify --quiet "refs/remotes/origin/$base"; then
          echo "❌ Base branch '$base' does not exist on origin"
          return 1
        fi
        # Fast-forward the local base branch too (fails harmlessly if it's checked out).
        git -C "$MAIN" branch -f "$base" "$base_ref" 2>/dev/null || true
      elif ! git -C "$MAIN" show-ref --verify --quiet "refs/heads/$base"; then
        echo "❌ Base branch '$base' does not exist"
        return 1
      fi

      git -C "$MAIN" worktree add -b "$branch" "$dir" "$base_ref" || return 1
      cd "$dir" || return 1

      prepare-worktree "${prepare_args[@]}"

      echo "✅ Created worktree:"
      echo "   branch: $branch"
      echo "   base:   $base_ref"
      echo "   dir:    $dir"
      ;;

    existing)
      local -a prepare_args=()
      local branch=""

      local arg
      for arg in "${@:2}"; do
        case "$arg" in
          --skip-install) prepare_args=(--skip-install) ;;
          -i) ;; # install is the default now; accepted so old habits don't become a branch name
          *) [ -z "$branch" ] && branch="$arg" ;;
        esac
      done

      if [ -z "$branch" ]; then
        echo "Usage: wt existing [--skip-install] <branch-name>"
        return 1
      fi

      local safe_branch="${branch//\//-}"
      local dir="$REPO_WORKTREES_DIR/$safe_branch"

      mkdir -p "$REPO_WORKTREES_DIR" || return 1
      print -r -- "$MAIN" > "$REPO_WORKTREES_DIR/.wt-main"

      _wt_has_origin "$MAIN" && git -C "$MAIN" fetch origin

      git -C "$MAIN" worktree add "$dir" "$branch" || return 1
      cd "$dir" || return 1

      prepare-worktree "${prepare_args[@]}"

      echo "✅ Added existing branch worktree:"
      echo "$dir"
      ;;

    ls)
      git -C "$MAIN" worktree list
      ;;

    rm)
      local branch="${2:-}"

      if [ -z "$branch" ]; then
        _wt_rm_pick "$MAIN" "$REPO_WORKTREES_DIR"
        return
      fi

      local safe_branch="${branch//\//-}"
      local dir="$REPO_WORKTREES_DIR/$safe_branch"

      # Step out first in case we're standing in the worktree being removed.
      cd "$MAIN" || return 1
      git worktree remove "$dir" || return 1
      git worktree prune

      echo "🧹 Removed worktree:"
      echo "$dir"
      ;;

    cd)
      local branch="${2:-}"

      if [ -z "$branch" ]; then
        _wt_cd_pick "$MAIN" "$REPO_WORKTREES_DIR"
        return
      fi

      local safe_branch="${branch//\//-}"
      cd "$REPO_WORKTREES_DIR/$safe_branch" || return 1
      ;;

    clean)
      local base
      base="$(_wt_default_branch "$MAIN")" || return 1
      cd "$MAIN" || return 1
      _wt_clean "$MAIN" "$(_wt_base_ref "$MAIN" "$base")" "$REPO_WORKTREES_DIR"
      ;;
  esac
}

# Prints "<preselect 0|1>\t<label>" for one worktree: does its branch look finished?
# Must run inside the repo.
_wt_clean_state() {
  local wt_path="$1" branch="$2" base="$3"
  local preselect=0 label

  if [ -z "$branch" ]; then
    label="detached"
  else
    local upstream track
    upstream="$(git for-each-ref --format='%(upstream:short)' "refs/heads/$branch")"
    track="$(git for-each-ref --format='%(upstream:track)' "refs/heads/$branch")"

    if [ "$(git rev-list --count "$base..$branch" 2>/dev/null)" = "0" ]; then
      # New branches track the base until first push, so zero commits there isn't "merged".
      if [ -z "$upstream" ] || [ "$upstream" = "$base" ]; then
        label="no commits"
      else
        preselect=1 label="merged"
      fi
    else
      # Squash merge: base contains a commit with the same diff as the whole branch.
      local squashed
      squashed="$(git commit-tree "$branch^{tree}" -p "$(git merge-base "$base" "$branch")" -m wt-clean 2>/dev/null)"
      if [ -n "$squashed" ] && [[ "$(git cherry "$base" "$squashed")" == -* ]]; then
        preselect=1 label="squash-merged"
      elif [ "$track" = "[gone]" ]; then
        preselect=1 label="remote gone"
      else
        label="active"
      fi
    fi
  fi

  if [ -n "$(git -C "$wt_path" status --porcelain 2>/dev/null | head -1)" ]; then
    # Merged work is in the base, so leftovers there get force-removed. Anything else is protected.
    [[ "$label" == (merged|squash-merged) ]] || preselect=0
    label="$label + changes"
  fi

  printf '%s\t%s\n' "$preselect" "$label"
}

# Interactive multi-select removal of finished worktrees, then pnpm store prune.
_wt_clean() {
  setopt localoptions noxtrace

  local main="$1" base="$2" wt_root="$3"

  _wt_has_origin "$main" && git fetch --prune --quiet origin
  git worktree prune

  local -a paths branches
  local line wt_path="" branch=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt_path="${line#worktree }"; branch="" ;;
      "branch refs/heads/"*) branch="${line#branch refs/heads/}" ;;
      "")
        if [ -n "$wt_path" ] && [ "$wt_path" != "$main" ]; then
          paths+=("$wt_path")
          branches+=("$branch")
        fi
        wt_path=""
        ;;
    esac
  done < <(git worktree list --porcelain; echo)

  local total=${#paths[@]}
  if (( total == 0 )); then
    echo "No worktrees to clean"
    return 0
  fi

  echo "🔍 Checking $total worktrees…"

  local -a names labels ages selected
  local i state name nw=0 lw=0 aw=0
  for (( i=1; i<=total; i++ )); do
    state="$(_wt_clean_state "${paths[$i]}" "${branches[$i]}" "$base")"
    selected+=("${state%%$'\t'*}")
    labels+=("${state#*$'\t'}")
    ages+=("$(git -C "${paths[$i]}" log -1 --format=%cr 2>/dev/null)")
    name="${paths[$i]#$wt_root/}"
    name="${name#$main/}"
    names+=("$name")
    (( ${#name} > nw )) && nw=${#name}
    (( ${#labels[$i]} > lw )) && lw=${#labels[$i]}
    (( ${#ages[$i]} > aw )) && aw=${#ages[$i]}
  done

  # Keep each row on one terminal line so redraws stay aligned.
  local max_nw=$(( ${COLUMNS:-120} - 1 - 6 - 2 - lw - 2 - aw ))
  (( max_nw < 12 )) && max_nw=12
  (( nw > max_nw )) && nw=$max_nw

  local idx=1 drawn=0

  _wt_clean_draw() {
    (( drawn )) && printf '\033[%dA' $(( total + 1 ))
    drawn=1
    printf '\033[J'
    printf "\033[2m  ↑↓ move · space toggle · a all/none · enter continue · q cancel\033[0m\n"
    local j n mark color
    for (( j=1; j<=total; j++ )); do
      n="${names[$j]}"
      (( ${#n} > nw )) && n="${n[1,nw-1]}…"
      (( selected[j] )) && mark="[x]" || mark="[ ]"
      case "${labels[$j]}" in
        *changes) color=31 ;;
        merged|squash-merged|"remote gone") color=32 ;;
        *) color=33 ;;
      esac
      if (( j == idx )); then
        printf "\033[1m▶ %s %-*s\033[0m  \033[%sm%-*s\033[0m  \033[2m%s\033[0m\n" "$mark" "$nw" "$n" "$color" "$lw" "${labels[$j]}" "${ages[$j]}"
      else
        printf "  %s %-*s  \033[%sm%-*s\033[0m  \033[2m%s\033[0m\n" "$mark" "$nw" "$n" "$color" "$lw" "${labels[$j]}" "${ages[$j]}"
      fi
    done
  }

  _wt_clean_draw

  local key rest
  while true; do
    rest=""
    IFS= read -rs -k1 key
    if [[ "$key" == $'\e' ]]; then
      IFS= read -rs -k2 -t 0.05 rest 2>/dev/null
      key="${key}${rest}"
    fi

    case "$key" in
      $'\e[A'|k) idx=$(( idx == 1 ? total : idx - 1 )) ;;
      $'\e[B'|j) idx=$(( idx == total ? 1 : idx + 1 )) ;;
      ' ') (( selected[idx] = 1 - selected[idx] )) ;;
      a)
        local all=1 v
        for v in "${selected[@]}"; do (( v )) || all=0; done
        for (( i=1; i<=total; i++ )); do (( selected[i] = 1 - all )); done
        ;;
      $'\n'|$'\r') break ;;
      q|$'\e'|$'\x03')
        printf '\033[%dA\033[J' $(( total + 1 ))
        unfunction _wt_clean_draw
        echo "Cancelled"
        return 0
        ;;
    esac

    _wt_clean_draw
  done

  unfunction _wt_clean_draw

  local -a to_remove forced_names risky_paths risky_names
  local -A force
  local p
  for (( i=1; i<=total; i++ )); do
    (( selected[i] )) || continue
    if [[ "${labels[$i]}" == (merged|squash-merged)" + changes" ]]; then
      force[${paths[$i]}]=1
      forced_names+=("${names[$i]}")
    elif [[ "${labels[$i]}" == *" + changes" ]]; then
      # Unmerged with changes: only removed if explicitly confirmed below.
      risky_paths+=("${paths[$i]}")
      risky_names+=("${names[$i]}  (${labels[$i]})")
      continue
    fi
    to_remove+=("${paths[$i]}")
  done

  if (( ${#to_remove} + ${#risky_paths} == 0 )); then
    echo "Nothing selected"
    return 0
  fi

  if (( ${#forced_names} > 0 )); then
    echo "⚠️  Merged, but uncommitted changes will be discarded:"
    printf '     %s\n' "${forced_names[@]}"
  fi

  if (( ${#risky_paths} > 0 )); then
    echo "⚠️  NOT merged — uncommitted changes are lost if forced:"
    printf '     %s\n' "${risky_names[@]}"
    # Default yes: Enter or y confirms; any other key skips them.
    local force_reply
    read -k 1 "force_reply?Force-remove these too? [Y/n] "
    [[ "$force_reply" != $'\n' ]] && echo
    if [[ "$force_reply" == $'\n' || "$force_reply" == [yY] ]]; then
      for p in "${risky_paths[@]}"; do
        force[$p]=1
        to_remove+=("$p")
      done
    fi
  fi

  if (( ${#to_remove} == 0 )); then
    echo "Nothing to remove"
    return 0
  fi

  # Default yes: Enter or y confirms; any other key cancels.
  local reply
  read -k 1 "reply?Remove ${#to_remove} worktree(s)? Branches are kept. [Y/n] "
  [[ "$reply" != $'\n' ]] && echo
  if [[ "$reply" != $'\n' && "$reply" != [yY] ]]; then
    echo "Cancelled"
    return 0
  fi

  local free_before free_after removed=0
  free_before="$(df -k "$main" | awk 'NR==2 {print $4}')"

  # Reverse sort puts nested worktrees before the worktree that contains them.
  for p in "${(@On)to_remove}"; do
    name="${p#$wt_root/}"
    name="${name#$main/}"
    if git worktree list --porcelain | grep -qF "worktree $p/"; then
      echo "⏭ skipped $name (contains another worktree)"
      continue
    fi
    # Deleting node_modules takes a while; show what's in progress.
    printf '⏳ removing %s…' "$name"
    if git worktree remove ${force[$p]:+--force} "$p"; then
      printf '\r\033[K🧹 removed %s%s\n' "$name" "${force[$p]:+ (forced)}"
      (( removed++ ))
    else
      printf '\r\033[K❌ failed %s\n' "$name"
    fi
  done

  git worktree prune

  if (( removed > 0 )) && [ -f "$main/pnpm-lock.yaml" ] && command -v pnpm >/dev/null; then
    echo "🧹 Pruning pnpm store…"
    pnpm store prune >/dev/null 2>&1 || echo "⚠️  pnpm store prune failed"
  fi

  free_after="$(df -k "$main" | awk 'NR==2 {print $4}')"
  local freed_kb=$(( free_after - free_before ))
  (( freed_kb < 0 )) && freed_kb=0  # free space drifts on its own; never report negative
  printf '🎉 Removed %d worktree(s), freed %.1f GB\n' "$removed" $(( freed_kb / 1048576.0 ))
}

# Single-select picker used by the repo, cd and rm pickers.
# Usage: _wt_select <hint> <ansi-color> <"name<TAB>detail">...
# An empty item draws a divider that navigation skips.
# Sets REPLY to the chosen index; returns 1 if cancelled.
_wt_select() {
  setopt localoptions noxtrace

  local hint="$1" color="$2"
  shift 2

  local -a names details
  local item w=0
  for item in "$@"; do
    names+=("${item%%$'\t'*}")
    if [[ "$item" == *$'\t'* ]]; then details+=("${item#*$'\t'}"); else details+=(""); fi
    (( ${#names[-1]} > w )) && w=${#names[-1]}
  done

  # Keep each row on one terminal line so redraws stay aligned.
  local max_w=$(( ${COLUMNS:-120} - 1 - 2 - 2 - 30 ))
  (( max_w < 20 )) && max_w=20
  (( w > max_w )) && w=$max_w

  local total=${#names} idx=1 drawn=0 cancelled=0 step key rest i n

  printf '\033[?25l'
  trap 'printf "\033[?25h"' EXIT

  while true; do
    (( drawn )) && printf '\033[%dA' $(( total + 1 ))
    drawn=1
    printf '\033[J\033[2m  %s\033[0m\n' "$hint"
    for (( i=1; i<=total; i++ )); do
      n="${names[$i]}"
      (( ${#n} > w )) && n="${n[1,w-1]}…"
      if [ -z "$n" ]; then
        printf '\033[2m  %s\033[0m\n' "${(l:w::─:)}"
      elif (( i == idx )); then
        printf '\033[1;%sm▶ %-*s\033[0m  \033[2m%s\033[0m\n' "$color" "$w" "$n" "${details[$i]}"
      else
        printf '  %-*s  \033[2m%s\033[0m\n' "$w" "$n" "${details[$i]}"
      fi
    done

    rest=""
    IFS= read -rs -k1 key
    if [[ "$key" == $'\e' ]]; then
      IFS= read -rs -k2 -t 0.05 rest 2>/dev/null
      key="${key}${rest}"
    fi

    step=0
    case "$key" in
      $'\e[A'|k) step=-1 ;;
      $'\e[B'|j) step=1 ;;
      $'\n'|$'\r') break ;;
      q|$'\e'|$'\x03') cancelled=1; break ;;
    esac

    # Wrap around and skip dividers.
    while (( step )); do
      idx=$(( (idx - 1 + step + total) % total + 1 ))
      [ -n "${names[$idx]}" ] && break
    done
  done

  printf '\033[%dA\033[J' $(( total + 1 ))
  (( cancelled )) && return 1
  REPLY=$idx
}

# Lists worktree dirs under $1 as "name<TAB>detail" for _wt_select.
_wt_select_items() {
  local dir="$1" d name branch age
  for d in "$dir"/*(N/); do
    name="$(basename "$d")"
    branch="$(git -C "$d" branch --show-current 2>/dev/null)"
    age="$(git -C "$d" log -1 --format=%cr 2>/dev/null)"
    if [ -n "$branch" ] && [ "${branch//\//-}" != "$name" ]; then
      printf '%s\t%s · %s\n' "$name" "$branch" "$age"
    else
      printf '%s\t%s\n' "$name" "$age"
    fi
  done
}

# Interactive cd: main repo row, divider, then each worktree dir under $2.
# Usage: _wt_cd_pick <main-repo> <worktrees-dir>
_wt_cd_pick() {
  setopt localoptions noxtrace

  local main_repo="$1" dir="$2"

  if [ ! -d "$main_repo" ]; then
    echo "Directory not found: $main_repo"
    return 1
  fi

  # Main repo first (labelled with its checked-out branch), then a divider and the worktrees.
  local main_branch
  main_branch="$(git -C "$main_repo" branch --show-current 2>/dev/null)"
  local -a items wt_items
  items=("$(basename "$main_repo") (${main_branch:-detached})"$'\t'"$(git -C "$main_repo" log -1 --format=%cr 2>/dev/null)")
  wt_items=("${(@f)$(_wt_select_items "$dir")}")
  [ -n "${wt_items[1]}" ] && items+=("" "${wt_items[@]}")

  _wt_select "↑↓ move · enter open · q cancel" 32 "${items[@]}" || return 0

  local name="${items[$REPLY]%%$'\t'*}"
  printf '\033[1m→ %s\033[0m\n' "$name"

  if (( REPLY == 1 )); then
    cd "$main_repo" || return 1
  else
    cd "$dir/$name" || return 1
  fi
}


# Shortcuts for the interactive pickers of the current repo (or a picked one outside a repo).
cdwt() { wt cd; }
rmwt() { wt rm; }

# Interactive removal of one worktree dir under $2.
# Usage: _wt_rm_pick <main-repo> <worktrees-dir>
_wt_rm_pick() {
  setopt localoptions noxtrace

  local main_repo="$1" dir="$2"

  local -a items
  [ -d "$dir" ] && items=("${(@f)$(_wt_select_items "$dir")}")

  if [ -z "${items[1]:-}" ]; then
    echo "No worktrees found in $dir"
    return 1
  fi

  _wt_select "↑↓ move · enter remove · q cancel" 31 "${items[@]}" || return 0

  local selected="${items[$REPLY]%%$'\t'*}"
  printf '\033[1;31m✗ %s\033[0m\n' "$selected"

  local selected_path="$dir/$selected"

  # Step out first in case we're standing in the worktree being removed.
  [[ "$PWD/" == "$selected_path/"* ]] && cd "$main_repo"

  if git -C "$main_repo" worktree remove "$selected_path"; then
    git -C "$main_repo" worktree prune
    echo "🧹 Removed worktree: $selected"
  else
    echo "❌ Failed to remove worktree: $selected"
    return 1
  fi
}

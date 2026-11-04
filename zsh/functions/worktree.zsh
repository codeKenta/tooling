set-path() {
  local output_file="$HOME/Projects/ecosystem/cwd-path.js"
  local escaped_path

  escaped_path=$(printf '%s' "$PWD" | sed 's/"/\\"/g')

  printf 'export const cwd_path = "%s";\n' "$escaped_path" > "$output_file"
}

sync-envs() {
  # err_return (not errexit): errexit would kill the interactive shell on failure.
  # localoptions restores the caller's options when the function returns.
  setopt localoptions err_return no_unset pipe_fail

  local MAIN="$HOME/Projects/shared-online-capabilities"

  if [ ! -d "$MAIN" ]; then
    echo "❌ MAIN path does not exist: $MAIN"
    return 1
  fi

  if [ ! -f "pnpm-workspace.yaml" ]; then
    echo "❌ Run this from the monorepo root"
    return 1
  fi

  local OLD_ROOT
  local NEW_ROOT

  OLD_ROOT="$(cd "$MAIN" && pwd)"
  NEW_ROOT="$(pwd)"

  echo "🔁 Syncing env files from:"
  echo "   $OLD_ROOT → $NEW_ROOT"

  # Directories to skip entirely. Worktrees nested inside MAIN are pruned so their
  # env files aren't copied over: the usual locations by name (covers stale or
  # unregistered ones), plus every registered worktree under MAIN.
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
        cp "$src" "$dest"
        sed -i '' "s|$OLD_ROOT|$NEW_ROOT|g" "$dest"
        echo "✅ copied $rel"
      else
        echo "⏭ skipped $rel"
      fi
    done

  echo "🎉 Done"
}

prepare-worktree() {
  local do_install=true
  [[ "$1" == "--skip-install" ]] && do_install=false

  if $do_install; then
    pnpm install && sync-envs && set-path
  else
    sync-envs && set-path
  fi
}

wt() {
  local WORKTREES_DIR="$HOME/Projects/worktrees"

  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "❌ Not inside a git repository"
    return 1
  fi

  local MAIN
  MAIN="$(git worktree list --porcelain | awk '/^worktree/{print $2; exit}')"

  local REPO_NAME
  REPO_NAME="$(basename "$MAIN")"

  local REPO_WORKTREES_DIR="$WORKTREES_DIR/$REPO_NAME"

  local BASE_BRANCH
  case "$REPO_NAME" in
    shared-online-capabilities)
      BASE_BRANCH="master"
      ;;
    *)
      BASE_BRANCH="main"
      ;;
  esac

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

      branch="${pos_args[1]}"
      base="${pos_args[2]:-$BASE_BRANCH}"

      if [ -z "$branch" ]; then
        echo "Usage: wt new [--skip-install] <branch-name> [base-branch]"
        return 1
      fi

      local safe_branch="${branch//\//-}"
      local dir="$REPO_WORKTREES_DIR/$safe_branch"

      mkdir -p "$REPO_WORKTREES_DIR"

      cd "$MAIN" || return 1
      git fetch origin

      if ! git show-ref --verify --quiet "refs/remotes/origin/$base"; then
        echo "❌ Base branch '$base' does not exist on origin"
        return 1
      fi

      git branch -f "$base" "origin/$base" 2>/dev/null || true
      git worktree add -b "$branch" "$dir" "origin/$base"
      cd "$dir" || return 1

      if [ "$REPO_NAME" = "shared-online-capabilities" ]; then
        prepare-worktree "${prepare_args[@]}"
      fi

      echo "✅ Created worktree:"
      echo "   branch: $branch"
      echo "   base:   $base"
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

      mkdir -p "$REPO_WORKTREES_DIR"

      cd "$MAIN" || return 1
      git fetch origin

      git worktree add "$dir" "$branch"
      cd "$dir" || return 1

      if [ "$REPO_NAME" = "shared-online-capabilities" ]; then
        prepare-worktree "${prepare_args[@]}"
      fi

      echo "✅ Added existing branch worktree:"
      echo "$dir"
      ;;

    ls)
      cd "$MAIN" || return 1
      git worktree list
      ;;

    rm)
      local branch="$2"

      if [ -z "$branch" ]; then
        echo "Usage: wt rm <branch-name>"
        return 1
      fi

      local safe_branch="${branch//\//-}"
      local dir="$REPO_WORKTREES_DIR/$safe_branch"

      cd "$MAIN" || return 1
      git worktree remove "$dir"
      git worktree prune

      echo "🧹 Removed worktree:"
      echo "$dir"
      ;;

    cd)
      local branch="$2"

      if [ -z "$branch" ]; then
        _wt_cd_pick "$MAIN" "$REPO_WORKTREES_DIR"
        return
      fi

      local safe_branch="${branch//\//-}"
      cd "$REPO_WORKTREES_DIR/$safe_branch" || return 1
      ;;

    clean)
      cd "$MAIN" || return 1
      _wt_clean "$MAIN" "origin/$BASE_BRANCH" "$REPO_WORKTREES_DIR"
      ;;

    *)
      echo "Usage:"
      echo "  wt new [--skip-install] <branch-name> [base-branch]"
      echo "  wt existing [--skip-install] <branch-name>"
      echo "  wt ls"
      echo "  wt rm <branch-name>"
      echo "  wt cd [branch-name]   (no branch: pick interactively)"
      echo "  wt clean"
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

  git fetch --prune --quiet origin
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

# Single-select picker used by cdwt and rmwt.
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

cdwt() {
  _wt_cd_pick "$HOME/Projects/shared-online-capabilities" "$HOME/Projects/worktrees/shared-online-capabilities"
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

rmwt() {
  setopt localoptions noxtrace

  local dir="$HOME/Projects/worktrees/shared-online-capabilities"
  local main_repo="$HOME/Projects/shared-online-capabilities"

  if [ ! -d "$dir" ]; then
    echo "Directory not found: $dir"
    return 1
  fi

  local -a items
  items=("${(@f)$(_wt_select_items "$dir")}")

  if [ -z "${items[1]}" ]; then
    echo "No worktrees found in $dir"
    return 1
  fi

  _wt_select "↑↓ move · enter remove · q cancel" 31 "${items[@]}" || return 0

  local selected="${items[$REPLY]%%$'\t'*}"
  printf '\033[1;31m✗ %s\033[0m\n' "$selected"

  local selected_path="$dir/$selected"

  if git -C "$main_repo" worktree remove "$selected_path"; then
    git -C "$main_repo" worktree prune
    echo "🧹 Removed worktree: $selected"
  else
    echo "❌ Failed to remove worktree: $selected"
    return 1
  fi
}

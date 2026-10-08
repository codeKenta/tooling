set-path() {
  local output_file="/Users/kenneth.osterholm/Projects/ecosystem/cwd-path.js"
  local escaped_path

  escaped_path=$(printf '%s' "$PWD" | sed 's/"/\\"/g')

  printf 'export const cwd_path = "%s";\n' "$escaped_path" > "$output_file"
}

sync-envs() {
  # err_return (not errexit): errexit would kill the interactive shell on failure.
  # localoptions restores the caller's options when the function returns.
  setopt localoptions err_return no_unset pipe_fail

  local MAIN="/Users/kenneth.osterholm/Projects/shared-online-capabilities"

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

  find "$OLD_ROOT" \
    -type f \
    \( -name ".env" -o -name ".env.*" -o -name "*.env" \) \
    ! -name "*.example" \
    ! -path "*/node_modules/*" \
    ! -path "*/dist/*" \
    ! -path "*/.nx/*" \
    ! -path "*/.git/*" \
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
  local WORKTREES_DIR="/Users/kenneth.osterholm/Projects/worktrees"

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
        echo "Usage: wt cd <branch-name>"
        return 1
      fi

      local safe_branch="${branch//\//-}"
      cd "$REPO_WORKTREES_DIR/$safe_branch" || return 1
      ;;

    *)
      echo "Usage:"
      echo "  wt new [--skip-install] <branch-name> [base-branch]"
      echo "  wt existing [--skip-install] <branch-name>"
      echo "  wt ls"
      echo "  wt rm <branch-name>"
      echo "  wt cd <branch-name>"
      ;;
  esac
}

cdwt() {
  setopt localoptions noxtrace

  local dir="/Users/kenneth.osterholm/Projects/worktrees/shared-online-capabilities"

  if [ ! -d "$dir" ]; then
    echo "Directory not found: $dir"
    return 1
  fi

  local -a names
  for d in "$dir"/*/; do
    [ -d "$d" ] && names+=("$(basename "${d%/}")")
  done

  if [ ${#names[@]} -eq 0 ]; then
    echo "No worktrees found in $dir"
    return 1
  fi

  local idx=1
  local total=${#names[@]}
  local i

  # Save cursor position before first draw
  printf '\033[s'

  _cdwt_draw() {
    printf '\033[u\033[J'
    printf "\033[2m  ↑↓ navigate · enter to open\033[0m\n"
    for (( i=1; i<=total; i++ )); do
      if (( i == idx )); then
        printf "\033[1;32m  ▶  %s\033[0m\n" "${names[$i]}"
      else
        printf "\033[2m     %s\033[0m\n" "${names[$i]}"
      fi
    done
  }

  _cdwt_draw

  while true; do
    local key rest
    IFS= read -rs -k1 key
    if [[ "$key" == $'\e' ]]; then
      IFS= read -rs -k2 -t 0.05 rest 2>/dev/null
      key="${key}${rest}"
    fi

    case "$key" in
      $'\e[A') idx=$(( idx == 1 ? total : idx - 1 )) ;;
      $'\e[B') idx=$(( idx == total ? 1 : idx + 1 )) ;;
      $'\n'|$'\r')
        printf '\033[u\033[J'
        printf "\033[1m  → %s\033[0m\n" "${names[$idx]}"
        break
        ;;
      $'\x03')
        printf '\033[u\033[J'
        unfunction _cdwt_draw
        return 0
        ;;
    esac

    _cdwt_draw
  done

  unfunction _cdwt_draw
  cd "$dir/${names[$idx]}" || return 1
}

rmwt() {
  setopt localoptions noxtrace

  local dir="/Users/kenneth.osterholm/Projects/worktrees/shared-online-capabilities"
  local main_repo="/Users/kenneth.osterholm/Projects/shared-online-capabilities"

  if [ ! -d "$dir" ]; then
    echo "Directory not found: $dir"
    return 1
  fi

  local -a names
  for d in "$dir"/*/; do
    [ -d "$d" ] && names+=("$(basename "${d%/}")")
  done

  if [ ${#names[@]} -eq 0 ]; then
    echo "No worktrees found in $dir"
    return 1
  fi

  local idx=1
  local total=${#names[@]}
  local i
  local selected=""

  printf '\033[s'

  _rmwt_draw() {
    printf '\033[u\033[J'
    printf "\033[2m  ↑↓ navigate · enter to remove\033[0m\n"
    for (( i=1; i<=total; i++ )); do
      if (( i == idx )); then
        printf "\033[1;31m  ▶  %s\033[0m\n" "${names[$i]}"
      else
        printf "\033[2m     %s\033[0m\n" "${names[$i]}"
      fi
    done
  }

  _rmwt_draw

  while true; do
    local key rest
    IFS= read -rs -k1 key
    if [[ "$key" == $'\e' ]]; then
      IFS= read -rs -k2 -t 0.05 rest 2>/dev/null
      key="${key}${rest}"
    fi

    case "$key" in
      $'\e[A') idx=$(( idx == 1 ? total : idx - 1 )) ;;
      $'\e[B') idx=$(( idx == total ? 1 : idx + 1 )) ;;
      $'\n'|$'\r')
        selected="${names[$idx]}"
        printf '\033[u\033[J'
        printf "\033[1;31m  ✗ %s\033[0m\n" "$selected"
        break
        ;;
      $'\x03')
        printf '\033[u\033[J'
        unfunction _rmwt_draw
        return 0
        ;;
    esac

    _rmwt_draw
  done

  unfunction _rmwt_draw

  [ -z "$selected" ] && return 0

  local selected_path="$dir/$selected"

  if git -C "$main_repo" worktree remove "$selected_path"; then
    git -C "$main_repo" worktree prune
    echo "🧹 Removed worktree: $selected"
  else
    echo "❌ Failed to remove worktree: $selected"
    return 1
  fi
}

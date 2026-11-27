# Git worktree helpers that work for any repo.
#
# Worktrees live in $WT_DIR/<repo-name>/<branch>. WT_DIR comes from the config
# file (${XDG_CONFIG_HOME:-~/.config}/wt/config), written by first-run setup or
# `wt setup`. The config is plain zsh, so it can also define a hook:
#
#   wt_post_create() {   # runs inside a new worktree; $1 = repo name, $2 = main repo path
#     ...
#   }

# ── Output style ─────────────────────────────────────────────────────────────
# Colors are on only when stdout is a terminal and NO_COLOR is unset. Every
# public entry point re-checks, so piping `wt list` gives plain text.

# Cool 256-color palette: sky cyan accent, electric blue, violet prompts, mint for
# success, pink for errors, amber for warnings, slate gray for secondary text.
_wt_init_style() {
  if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    typeset -g _wt_0=$'\e[0m' _wt_b=$'\e[1m' _wt_d=$'\e[38;5;244m' \
      _wt_cyn=$'\e[38;5;81m' _wt_blu=$'\e[38;5;75m' _wt_mag=$'\e[38;5;141m' \
      _wt_grn=$'\e[38;5;85m' _wt_red=$'\e[38;5;204m' _wt_ylw=$'\e[38;5;221m'
  else
    typeset -g _wt_0= _wt_b= _wt_d= _wt_cyn= _wt_blu= _wt_mag= _wt_grn= _wt_red= _wt_ylw=
  fi
}
_wt_init_style

_wt_ok()   { print -r -- "${_wt_grn}✓${_wt_0} $*"; }
_wt_err()  { print -r -- "${_wt_red}✗${_wt_0} $*" >&2; }
_wt_warn() { print -r -- "${_wt_ylw}!${_wt_0} $*"; }
_wt_step() { print -r -- "${_wt_cyn}›${_wt_0} $*"; }
_wt_note() { print -r -- "  ${_wt_d}$*${_wt_0}"; }
_wt_kv()   { print -r -- "  ${_wt_d}${(r:7:)1}${_wt_0} $2"; }

# Yes/no question where Enter means yes. Returns 0 for yes.
_wt_confirm() {
  local reply
  print -rn -- "${_wt_mag}?${_wt_0} ${_wt_b}$1${_wt_0} ${_wt_d}(Y/n)${_wt_0} "
  read -k 1 reply
  [[ "$reply" != $'\n' ]] && echo
  [[ "$reply" == $'\n' || "$reply" == [yY] ]]
}

# Runs a command behind a spinner and replaces it with a ✓/✗ line and the time taken.
# The command's output is shown only if it fails.
# Usage: _wt_spin <doing-message> <done-message> <command> [args...]
_wt_spin() {
  setopt localoptions localtraps nomonitor nonotify noxtrace

  local msg="$1" done_msg="$2"
  shift 2
  local log rc start=$SECONDS
  log="$(mktemp "${TMPDIR:-/tmp}/wt.XXXXXX")" || return 1

  if [[ -t 1 ]]; then
    "$@" </dev/null >"$log" 2>&1 &
    local pid=$! i=0 took
    local -a frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    trap 'kill $pid 2>/dev/null' INT
    printf '\e[?25l'
    while kill -0 $pid 2>/dev/null; do
      took=$(( SECONDS - start ))
      printf '\r\e[K%s%s%s %s…' "$_wt_blu" "${frames[i % 10 + 1]}" "$_wt_0" "$msg"
      (( took >= 2 )) && printf ' %s%ds%s' "$_wt_d" "$took" "$_wt_0"
      (( i++ ))
      sleep 0.06
    done
    wait $pid
    rc=$?
    printf '\r\e[K\e[?25h'
  else
    "$@" </dev/null >"$log" 2>&1
    rc=$?
  fi

  local took=$(( SECONDS - start )) suffix=""
  (( took >= 2 )) && suffix=" ${_wt_d}${took}s${_wt_0}"
  if (( rc == 0 )); then
    _wt_ok "$done_msg$suffix"
  else
    _wt_err "$msg failed"
    sed 's/^/    /' "$log" >&2
  fi
  rm -f "$log"
  return $rc
}

# ── Config & first-time setup ────────────────────────────────────────────────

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
    _wt_err "wt is not set up yet"
    _wt_note "Run 'wt setup' in a terminal, or put WT_DIR=<folder> in ${(D)f}"
    return 1
  fi

  local default="${WT_DIR:-}"
  if [ -z "$default" ]; then
    default="$HOME/worktrees"
    [ -d "$HOME/Projects/worktrees" ] && default="$HOME/Projects/worktrees"
  fi

  echo
  print -r -- "  ${_wt_mag}◆${_wt_0} ${_wt_b}${_wt_cyn}wt${_wt_0} ${_wt_b}setup${_wt_0}"
  _wt_note "Pick the folder where worktrees are created."
  _wt_note "Each repo gets its own subfolder: <folder>/<repo>/<branch>"
  echo

  local dir="${(D)default}"
  vared -p "%F{141}?%f %BWorktree folder%b %F{244}›%f " dir || return 1
  dir="${dir/#\~/$HOME}"
  if [ -z "$dir" ]; then
    _wt_note "Cancelled"
    return 1
  fi
  dir="${dir:a}"

  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    _wt_err "${(D)dir} exists and is not a folder"
    return 1
  fi

  if [ ! -d "$dir" ]; then
    if ! _wt_confirm "${(D)dir} does not exist. Create it?"; then
      _wt_note "Cancelled"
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
  _wt_ok "Worktrees go in ${_wt_b}${(D)dir}${_wt_0}"
  _wt_note "Saved to ${(D)f} · change it with: wt setup"
  echo
}

# ── Repo resolution ──────────────────────────────────────────────────────────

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

# Fills the caller's `names` and `mains` arrays with the repos that have a folder
# in $WT_DIR, skipping the main repo path $1 if given.
_wt_known_repos() {
  local skip="${1:-}" d m
  for d in "$WT_DIR"/*(N/); do
    m="$(_wt_main_for_dir "$d")" || continue
    [ "$m" = "$skip" ] && continue
    names+=("${d:t}")
    mains+=("$m")
  done
}

# Picker over the repos that have a folder in $WT_DIR. Sets REPLY to the main repo path.
# With --add, a last row opens a folder browser to add a repo that has no worktrees yet.
_wt_pick_repo() {
  local add=0
  [[ "${1:-}" == --add ]] && add=1

  local -a items names mains
  local i here
  _wt_known_repos

  # The repo we're in is always an option, even before it has a worktree folder.
  here="$(_wt_main_of 2>/dev/null)"
  if [ -n "$here" ] && (( ! ${mains[(Ie)$here]} )); then
    names=("${here:t}" "${names[@]}")
    mains=("$here" "${mains[@]}")
  fi

  for (( i=1; i<=${#mains}; i++ )); do
    items+=("${names[$i]}"$'\t'"${(D)mains[$i]}")
  done

  if (( ${#mains} == 0 )); then
    if (( add )); then
      _wt_browse_repo
      return
    fi
    _wt_err "Not inside a git repository, and no repos found in ${(D)WT_DIR}"
    _wt_note "cd into a repo and run wt there first."
    return 1
  fi

  (( add )) && items+=("" "+ add repo"$'\t'"browse for a repo without worktrees")

  # Start on the repo we're in, if any.
  local _wt_start=1
  [ -n "$here" ] && (( ${mains[(Ie)$here]} )) && _wt_start=${mains[(Ie)$here]}

  _wt_select "Which repo?" "↑↓ move · enter select · q cancel" "$_wt_mag" "${items[@]}" || return 1
  if (( REPLY > ${#mains} )); then
    _wt_browse_repo
    return
  fi
  REPLY="${mains[$REPLY]}"
}

# Folder browser for picking a git repo, starting in the folder that holds $WT_DIR.
# ↑↓ move · → open folder · ← parent folder · enter picks a repo (or opens a folder).
# Sets REPLY to the repo's main path; returns 1 if cancelled.
_wt_browse_repo() {
  setopt localoptions noxtrace

  local cur="${WT_DIR:h}" came_from=""
  [ -d "$cur" ] || cur="$HOME"

  local -a known_mains
  () { local -a names mains; _wt_known_repos; known_mains=("${mains[@]}"); }

  local -a dirs labels details
  local idx top drawn=0 cancelled=0 picked="" key rest d i n w rows lines

  printf '\033[?25l'
  trap 'printf "\033[?25h"' EXIT

  while true; do
    # (Re)list the current folder: visible subfolders, repos marked.
    dirs=() labels=() details=()
    for d in "$cur"/*(N/); do
      [ "${d:A}" = "${WT_DIR:A}" ] && continue
      dirs+=("$d")
      if [ -e "$d/.git" ]; then
        labels+=("$d:t")
        if (( ${known_mains[(Ie)${d:A}]} )); then details+=("git repo · added"); else details+=("git repo"); fi
      else
        labels+=("$d:t/")
        details+=("")
      fi
    done

    idx=1
    if [ -n "$came_from" ]; then
      i=${dirs[(Ie)$came_from]}
      (( i )) && idx=$i
      came_from=""
    fi
    top=1

    # Inner loop: move within this folder until we change folder or finish.
    while true; do
      rows=$(( ${LINES:-24} - 4 ))
      (( rows > 15 )) && rows=15
      (( rows < 3 )) && rows=3
      (( idx < top )) && top=$idx
      (( idx >= top + rows )) && top=$(( idx - rows + 1 ))

      w=0
      for n in "${labels[@]}"; do (( ${#n} > w )) && w=${#n}; done
      (( w > ${COLUMNS:-80} - 30 )) && w=$(( ${COLUMNS:-80} - 30 ))
      (( w < 10 )) && w=10

      (( drawn )) && printf '\033[%dA' "$drawn"
      printf '\033[J'
      _wt_picker_header "Add which repo?" "←→ folders · ↑↓ move · enter select · q cancel"
      printf '  %s%s%s\n' "$_wt_d" "${(D)cur}" "$_wt_0"
      lines=2
      if (( ${#dirs} == 0 )); then
        printf '  %s(no folders · ← to go back)%s\n' "$_wt_d" "$_wt_0"
        lines=3
      fi
      for (( i=top; i<=${#dirs} && i<top+rows; i++ )); do
        n="${labels[$i]}"
        (( ${#n} > w )) && n="${n[1,w-1]}…"
        if (( i == idx )); then
          printf '%s❯%s %s%s%-*s%s  %s%s%s\n' "$_wt_mag" "$_wt_0" "$_wt_b" "$_wt_mag" "$w" "$n" "$_wt_0" "$_wt_d" "${details[$i]}" "$_wt_0"
        else
          printf '  %-*s  %s%s%s\n' "$w" "$n" "$_wt_d" "${details[$i]}" "$_wt_0"
        fi
        (( lines++ ))
      done
      if (( ${#dirs} > rows )); then
        printf '  %s%d–%d of %d%s\n' "$_wt_d" "$top" "$(( top + rows - 1 > ${#dirs} ? ${#dirs} : top + rows - 1 ))" "${#dirs}" "$_wt_0"
        (( lines++ ))
      fi
      drawn=$lines

      rest=""
      IFS= read -rs -k1 key || key=q
      if [[ "$key" == $'\e' ]]; then
        IFS= read -rs -k2 -t 0.05 rest 2>/dev/null
        key="${key}${rest}"
      fi

      case "$key" in
        $'\e[A'|k) (( ${#dirs} )) && idx=$(( (idx - 2 + ${#dirs}) % ${#dirs} + 1 )) ;;
        $'\e[B'|j) (( ${#dirs} )) && idx=$(( idx % ${#dirs} + 1 )) ;;
        $'\e[C'|l)
          # Repos are what we're picking, so → only opens plain folders.
          (( ${#dirs} )) && [ ! -e "${dirs[$idx]}/.git" ] && { cur="${dirs[$idx]}"; break; } ;;
        $'\e[D'|h)
          [ "$cur" != / ] && { came_from="$cur"; cur="${cur:h}"; break; } ;;
        $'\n'|$'\r')
          (( ${#dirs} )) || continue
          if [ -e "${dirs[$idx]}/.git" ]; then picked="${dirs[$idx]}"; else cur="${dirs[$idx]}"; break; fi ;;
        q|$'\e'|$'\x03') cancelled=1 ;;
      esac
      [[ -n "$picked" ]] || (( cancelled )) && break 2
    done
  done

  printf '\033[%dA\033[J\033[?25h' "$drawn"
  if (( cancelled )); then
    _wt_note "Cancelled"
    return 1
  fi

  # A worktree was picked: use its main repo.
  local m
  m="$(_wt_main_of "$picked")"
  REPLY="${m:-$picked}"
  _wt_answer "Add which repo?" "${(D)REPLY}"
}

# Sets the caller's MAIN, REPO_NAME and REPO_WORKTREES_DIR: from main repo path $1
# if given, else from the current repo, or from a picker when run outside one.
_wt_resolve_repo() {
  if [ -n "${1:-}" ]; then
    MAIN="$1"
  elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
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

  _wt_err "Could not work out the default branch of ${(D)main}"
  _wt_note "Pass one explicitly: wt new <branch> <base-branch>"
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

# ── Preparing a new worktree ─────────────────────────────────────────────────

# Copies gitignored env files from the main repo into the current worktree,
# rewriting the main repo path to the worktree path. Run from the worktree root.
sync-envs() {
  # err_return (not errexit): errexit would kill the interactive shell on failure.
  # localoptions restores the caller's options when the function returns.
  setopt localoptions err_return no_unset pipe_fail
  _wt_init_style

  local OLD_ROOT NEW_ROOT
  if ! NEW_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    _wt_err "Not inside a git repository"
    return 1
  fi
  OLD_ROOT="$(_wt_main_of)"

  if [ "$OLD_ROOT" = "$NEW_ROOT" ]; then
    _wt_err "This is the main repo; run sync-envs from a worktree"
    return 1
  fi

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

  local -a copied skipped
  local src rel dest
  # The last pipeline stage runs in this shell in zsh, so the arrays survive the loop.
  find "$OLD_ROOT" \
    \( "${prune[@]}" \) -prune -o \
    -type f \
    \( -name ".env" -o -name ".env.*" -o -name "*.env" \) \
    ! -name "*.example" \
    -print \
    | while IFS= read -r src; do
      rel="${src#$OLD_ROOT/}"
      dest="$NEW_ROOT/$rel"

      if [ -e "$dest" ]; then
        skipped+=("$rel")
        continue
      fi
      mkdir -p "$(dirname "$dest")"
      sed "s|$OLD_ROOT|$NEW_ROOT|g" "$src" > "$dest"
      copied+=("$rel")
    done

  if (( ${#copied} + ${#skipped} == 0 )); then
    _wt_ok "No env files to copy"
    return 0
  fi

  local n=${#copied}
  _wt_ok "Copied $n env file$( (( n == 1 )) || print s) from ${(D)OLD_ROOT}"
  for rel in "${copied[@]}"; do _wt_note "+ $rel"; done
  (( ${#skipped} )) && _wt_note "${#skipped} already present"
  return 0
}

# Prints the package manager whose lockfile is in the current directory, if any.
_wt_pm() {
  if [ -f pnpm-lock.yaml ]; then print pnpm
  elif [ -f yarn.lock ]; then print yarn
  elif [ -f bun.lock ] || [ -f bun.lockb ]; then print bun
  elif [ -f package-lock.json ]; then print npm
  fi
}

# Gets a fresh worktree ready: install deps, copy env files, then run the
# user's wt_post_create hook if the config defines one. Run from the worktree root.
prepare-worktree() {
  _wt_init_style

  local do_install=true
  [[ "${1:-}" == "--skip-install" ]] && do_install=false

  local main pm
  main="$(_wt_main_of)"

  if $do_install; then
    pm="$(_wt_pm)"
    if [ -n "$pm" ]; then
      if command -v "$pm" >/dev/null; then
        _wt_spin "Installing dependencies" "Installed dependencies ${_wt_d}($pm)${_wt_0}" "$pm" install || return 1
      else
        _wt_warn "Found a $pm lockfile but $pm is not installed — skipped install"
      fi
    fi
  fi

  sync-envs || return 1

  if (( $+functions[wt_post_create] )); then
    _wt_step "Running wt_post_create"
    wt_post_create "${main:t}" "$main" || return 1
  fi
}

# ── wt ───────────────────────────────────────────────────────────────────────

# One help row: cyan command, dim args, description; padded on the plain text.
_wt_help_row() {
  local cmd="$1" args="$2" desc="$3" note="${4:-}"
  local plain="$cmd${args:+ $args}"
  print -r -- "    ${_wt_cyn}${cmd}${_wt_0}${args:+ ${_wt_d}${args}${_wt_0}}${(l:24-${#plain}:: :)}${desc}${note:+ ${_wt_d}${note}${_wt_0}}"
}

_wt_usage() {
  local b="$_wt_b" d="$_wt_d" o="$_wt_0"
  local dir="${WT_DIR:+${(D)WT_DIR}}"

  echo
  print -r -- "  ${_wt_mag}◆${o} ${b}${_wt_cyn}wt${o}  ${d}git worktrees for any repo${o}"
  echo
  print -r -- "  ${b}USAGE${o}"
  print -r -- "    wt ${_wt_cyn}<command>${o} ${d}[args]${o}"
  echo
  print -r -- "  ${b}COMMANDS${o}"
  _wt_help_row new      "[branch] [base]" "Worktree for a new or existing branch" "(pickers without a branch)"
  _wt_help_row go       "[branch]"        "Go to a worktree" "(picker lists other repos too)"
  _wt_help_row go       "-r [repo] [branch]" "Go to a worktree of another repo"
  _wt_help_row remove   "[branch]"        "Remove a worktree" "(picker without a branch)"
  _wt_help_row list     ""                "List this repo's worktrees"
  _wt_help_row clean    ""                "Pick finished worktrees to remove"
  _wt_help_row setup    ""                "Choose the worktree folder"
  echo
  print -r -- "  ${b}OPTIONS${o}"
  _wt_help_row --skip-install "" "Don't install dependencies" "(new)"
  echo
  print -r -- "  ${d}Outside a repo, wt asks which repo to use.${o}"
  print -r -- "  ${d}Folder: ${dir:-not set up yet} · config: ${(D)$(_wt_config_file)}${o}"
  echo
}

# Prints the path of the worktree that has branch $2 checked out in repo $1.
_wt_worktree_of() {
  git -C "$1" worktree list --porcelain 2>/dev/null | awk -v ref="refs/heads/$2" '
    /^worktree / { wt = substr($0, 10) }
    $0 == "branch " ref { print wt; exit }'
}

# Picker of local branches that have no worktree yet, newest first, below a
# "new branch" row. Picking that row (or having no free branches) asks for a name.
# Sets REPLY to the branch name.
_wt_pick_branch() {
  local main="$1" b age
  local -a used items
  used=("${(@f)$(git -C "$main" worktree list --porcelain | sed -n 's|^branch refs/heads/||p')}")

  while IFS=$'\t' read -r b age; do
    (( ${used[(Ie)$b]} )) && continue
    items+=("$b"$'\t'"$age")
    (( ${#items} >= 20 )) && break
  done < <(git -C "$main" for-each-ref --sort=-committerdate \
             --format=$'%(refname:short)\t%(committerdate:relative)' refs/heads)

  if (( ${#items} )); then
    _wt_select "Which branch?" "↑↓ move · enter select · q cancel" "$_wt_mag" \
      "+ new branch"$'\t'"type a name" "" "${items[@]}" || return 1
    if (( REPLY > 1 )); then
      REPLY="${items[$(( REPLY - 2 ))]%%$'\t'*}"
      return 0
    fi
  fi

  local name=""
  vared -p "%F{141}?%f %BBranch name%b %F{244}›%f " name || return 1
  name="${name//[[:space:]]/}"
  if [ -z "$name" ]; then
    _wt_note "Cancelled"
    return 1
  fi
  REPLY="$name"
}

# wt new [branch] [base] [--skip-install]
# Without a branch: pick the repo, then the branch. Then:
#   branch already has a worktree → offer to go there
#   branch exists (locally or on origin) → check it out in a new worktree
#   otherwise → create it from base (default: the repo's default branch)
# Expects the caller's MAIN, REPO_NAME, REPO_WORKTREES_DIR (set here when picking).
_wt_new() {
  local branch="$1" base="$2"
  shift 2
  local -a prepare_args=("$@")

  if [ -z "$branch" ]; then
    if [[ ! -t 0 ]]; then
      _wt_err "Missing branch name"
      _wt_note "Usage: wt new [--skip-install] <branch> [base-branch]"
      return 1
    fi
    _wt_pick_repo --add || return 0
    _wt_resolve_repo "$REPLY" || return 1
    _wt_pick_branch "$MAIN" || return 0
    branch="$REPLY"
  fi

  if ! git check-ref-format --branch "$branch" >/dev/null 2>&1; then
    _wt_err "'$branch' is not a valid branch name"
    return 1
  fi

  local dir="$REPO_WORKTREES_DIR/${branch//\//-}"
  local existing_wt
  existing_wt="$(_wt_worktree_of "$MAIN" "$branch")"
  [ -z "$existing_wt" ] && [ -d "$dir" ] && existing_wt="$dir"

  if [ -n "$existing_wt" ]; then
    _wt_warn "${_wt_cyn}${branch}${_wt_0} already has a worktree at ${(D)existing_wt}"
    if [[ -t 0 ]] && _wt_confirm "Go to it?"; then
      cd "$existing_wt"
      return
    fi
    return 1
  fi
  if [ -e "$dir" ]; then
    _wt_err "${(D)dir} already exists and is not a folder"
    return 1
  fi

  mkdir -p "$REPO_WORKTREES_DIR" || return 1
  print -r -- "$MAIN" > "$REPO_WORKTREES_DIR/.wt-main"

  echo
  _wt_step "Worktree for ${_wt_b}${REPO_NAME}${_wt_0} ${_wt_d}·${_wt_0} ${_wt_cyn}${branch}${_wt_0}"

  local has_origin=0
  if _wt_has_origin "$MAIN"; then
    has_origin=1
    _wt_spin "Fetching origin" "Fetched origin" git -C "$MAIN" fetch --quiet origin || return 1
  fi

  if git -C "$MAIN" show-ref --verify --quiet "refs/heads/$branch" ||
     { (( has_origin )) && git -C "$MAIN" show-ref --verify --quiet "refs/remotes/origin/$branch"; }; then
    # Existing branch: check it out (git sets up tracking for an origin-only branch).
    [ -n "$base" ] && _wt_note "$branch already exists; ignoring base $base"
    _wt_spin "Checking out $branch" "Checked out existing ${_wt_cyn}${branch}${_wt_0}" \
      git -C "$MAIN" worktree add --quiet "$dir" "$branch" || return 1
    cd "$dir" || return 1
    prepare-worktree "${prepare_args[@]}" || return 1
    _wt_ready "$branch" "" "$dir"
    return
  fi

  # New branch from base.
  if [ -z "$base" ]; then
    base="$(_wt_default_branch "$MAIN")" || return 1
  fi
  local base_ref
  base_ref="$(_wt_base_ref "$MAIN" "$base")"

  if (( has_origin )); then
    if ! git -C "$MAIN" show-ref --verify --quiet "refs/remotes/origin/$base"; then
      _wt_err "Base branch '$base' does not exist on origin"
      return 1
    fi
    # Fast-forward the local base branch too (fails harmlessly if it's checked out).
    git -C "$MAIN" branch -f "$base" "$base_ref" >/dev/null 2>&1 || true
  elif ! git -C "$MAIN" show-ref --verify --quiet "refs/heads/$base"; then
    _wt_err "Base branch '$base' does not exist"
    return 1
  fi

  _wt_spin "Creating $branch" "Created ${_wt_cyn}${branch}${_wt_0} ${_wt_d}from${_wt_0} $base_ref" \
    git -C "$MAIN" worktree add --quiet -b "$branch" "$dir" "$base_ref" || return 1
  cd "$dir" || return 1
  prepare-worktree "${prepare_args[@]}" || return 1
  _wt_ready "$branch" "$base_ref" "$dir"
}

# Prints the "ready" summary after a worktree is created.
_wt_ready() {
  local branch="$1" base="$2" dir="$3"
  echo
  print -r -- "${_wt_grn}✓${_wt_0} ${_wt_b}${branch}${_wt_0} is ready"
  _wt_kv branch "${_wt_cyn}${branch}${_wt_0}"
  [ -n "$base" ] && _wt_kv base "$base"
  _wt_kv path "${(D)dir}"
}

# Table of the repo's worktrees: main repo, divider, then the rest. ▶ marks where you are.
_wt_ls() {
  local main="$1" wt_root="$2"

  local -a paths branches
  local line wt_path="" branch=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt_path="${line#worktree }"; branch="" ;;
      "branch refs/heads/"*) branch="${line#branch refs/heads/}" ;;
      "")
        if [ -n "$wt_path" ]; then
          paths+=("$wt_path")
          branches+=("$branch")
        fi
        wt_path=""
        ;;
    esac
  done < <(git -C "$main" worktree list --porcelain; echo)

  local here
  here="$(git rev-parse --show-toplevel 2>/dev/null)"

  local -a names states ages
  local i p name n ab state nw=0 bw=0 sw=0
  for (( i=1; i<=${#paths}; i++ )); do
    p="${paths[$i]}"
    if (( i == 1 )); then
      name="${main:t}"
    else
      name="${p#$wt_root/}"
      name="${name#$main/}"
    fi
    names+=("$name")

    if [ ! -d "$p" ]; then
      state="missing"
    else
      n="$(git -C "$p" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
      (( n > 0 )) && state="● $n changed" || state="clean"
      ab="$(git -C "$p" rev-list --left-right --count '@{upstream}...HEAD' 2>/dev/null)"
      if [ -n "$ab" ]; then
        [ "${ab##*[[:space:]]}" != 0 ] && state+=" ↑${ab##*[[:space:]]}"
        [ "${ab%%[[:space:]]*}" != 0 ] && state+=" ↓${ab%%[[:space:]]*}"
      fi
    fi
    states+=("$state")
    ages+=("$(git -C "$p" log -1 --format=%cr 2>/dev/null)")

    [[ -z "${branches[$i]}" ]] && branches[$i]="(detached)"
    (( ${#name} > nw )) && nw=${#name}
    (( ${#branches[$i]} > bw )) && bw=${#branches[$i]}
    (( ${#state} > sw )) && sw=${#state}
  done

  local count=$(( ${#paths} - 1 ))
  print -r -- "${_wt_mag}◆${_wt_0} ${_wt_b}${main:t}${_wt_0}  ${_wt_d}${count} worktree$( (( count == 1 )) || print s) · ${(D)wt_root}${_wt_0}"

  local mark scolor
  for (( i=1; i<=${#paths}; i++ )); do
    if (( i == 2 )); then
      print -r -- "  ${_wt_d}${(l:nw+bw+sw+6::─:)}${_wt_0}"
    fi
    if [ "${paths[$i]}" = "$here" ]; then
      mark="${_wt_grn}▶${_wt_0}"
    else
      mark=" "
    fi
    case "${states[$i]}" in
      clean*) scolor="$_wt_d" ;;
      missing) scolor="$_wt_red" ;;
      *) scolor="$_wt_ylw" ;;
    esac
    printf '%s %s%-*s%s  %s%-*s%s  %s%-*s%s  %s%s%s\n' \
      "$mark" "$_wt_b" "$nw" "${names[$i]}" "$_wt_0" \
      "$_wt_blu" "$bw" "${branches[$i]}" "$_wt_0" \
      "$scolor" "$sw" "${states[$i]}" "$_wt_0" \
      "$_wt_d" "${ages[$i]}" "$_wt_0"
  done
}

# Removes the worktree at $2 (of repo $1) behind a spinner, stepping out of it first.
_wt_remove() {
  local main="$1" dir="$2" name="${2:t}"

  if [[ "$PWD/" == "$dir/"* ]]; then
    cd "$main" || return 1
    _wt_note "Moved to ${(D)main}"
  fi

  _wt_spin "Removing $name" "Removed ${_wt_b}$name${_wt_0}" git -C "$main" worktree remove "$dir" || return 1
  git -C "$main" worktree prune
}

wt() {
  _wt_init_style

  case "${1:-}" in
    setup) _wt_setup; return ;;
    new|list|remove|go|clean) _wt_load_config || return 1 ;;
    "") _wt_load_config >/dev/null 2>&1; _wt_usage; return 0 ;;
    help|-h|--help) _wt_load_config >/dev/null 2>&1; _wt_usage; return 0 ;;
    cd|rm|ls|existing)
      local -A renamed=(cd go rm remove ls list existing new)
      _wt_err "'wt $1' is now 'wt ${renamed[$1]}'"
      return 1
      ;;
    *)
      _wt_err "Unknown command: $1"
      _wt_note "Run 'wt' to see all commands"
      return 1
      ;;
  esac

  local MAIN REPO_NAME REPO_WORKTREES_DIR

  # wt go -r [repo] [branch]: go to a worktree of another repo.
  if [[ "$1" == go && ( "${2:-}" == -r || "${2:-}" == --repo ) ]]; then
    _wt_go_repo "${@:3}"
    return
  fi

  # wt new without a branch picks the repo itself (_wt_new).
  local needs_repo=1 a
  if [[ "$1" == new ]]; then
    needs_repo=0
    for a in "${@:2}"; do [[ "$a" != -* ]] && needs_repo=1; done
  fi
  if (( needs_repo )); then
    _wt_resolve_repo || return 1
  fi

  case "$1" in
    new)
      local -a prepare_args=() pos_args=()
      local arg
      for arg in "${@:2}"; do
        case "$arg" in
          --skip-install) prepare_args=(--skip-install) ;;
          -i) ;; # install is the default now; accepted so old habits don't become a branch name
          *) pos_args+=("$arg") ;;
        esac
      done
      _wt_new "${pos_args[1]:-}" "${pos_args[2]:-}" "${prepare_args[@]}"
      ;;

    list)
      _wt_ls "$MAIN" "$REPO_WORKTREES_DIR"
      ;;

    remove)
      local branch="${2:-}"

      if [ -z "$branch" ]; then
        _wt_rm_pick "$MAIN" "$REPO_WORKTREES_DIR"
        return
      fi

      local dir="$REPO_WORKTREES_DIR/${branch//\//-}"
      if [ ! -d "$dir" ]; then
        _wt_err "No worktree for '$branch' in ${(D)REPO_WORKTREES_DIR}"
        _wt_note "Run 'wt remove' to pick one"
        return 1
      fi

      _wt_remove "$MAIN" "$dir"
      ;;

    go)
      local branch="${2:-}"

      if [ -z "$branch" ]; then
        _wt_cd_pick "$MAIN" "$REPO_WORKTREES_DIR" --others
        return
      fi

      _wt_go_branch "$REPO_WORKTREES_DIR" "$branch"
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

  if _wt_has_origin "$main"; then
    _wt_spin "Fetching origin" "Fetched origin" git fetch --prune --quiet origin || return 1
  fi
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
    _wt_ok "No worktrees to clean"
    return 0
  fi

  local -a names labels ages selected
  local i state name nw=0 lw=0 aw=0
  for (( i=1; i<=total; i++ )); do
    printf '\r\e[K%s›%s Checking worktrees %s%d/%d%s' "$_wt_cyn" "$_wt_0" "$_wt_d" "$i" "$total" "$_wt_0"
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
  printf '\r\e[K'

  # Keep each row on one terminal line so redraws stay aligned.
  local max_nw=$(( ${COLUMNS:-120} - 1 - 4 - 2 - lw - 2 - aw ))
  (( max_nw < 12 )) && max_nw=12
  (( nw > max_nw )) && nw=$max_nw

  local idx=1 drawn=0
  local title="Remove which worktrees?"

  _wt_clean_draw() {
    (( drawn )) && printf '\033[%dA' $(( total + 1 ))
    drawn=1
    printf '\033[J'
    _wt_picker_header "$title" "↑↓ move · space toggle · a all · enter confirm · q cancel"
    local j n mark color
    for (( j=1; j<=total; j++ )); do
      n="${names[$j]}"
      (( ${#n} > nw )) && n="${n[1,nw-1]}…"
      (( selected[j] )) && mark="${_wt_grn}◉${_wt_0}" || mark="${_wt_d}○${_wt_0}"
      case "${labels[$j]}" in
        *changes) color="$_wt_red" ;;
        merged|squash-merged|"remote gone") color="$_wt_grn" ;;
        *) color="$_wt_ylw" ;;
      esac
      if (( j == idx )); then
        printf '%s❯%s %s %s%s%-*s%s  %s%-*s%s  %s%s%s\n' "$_wt_cyn" "$_wt_0" "$mark" "$_wt_b" "$_wt_cyn" "$nw" "$n" "$_wt_0" "$color" "$lw" "${labels[$j]}" "$_wt_0" "$_wt_d" "${ages[$j]}" "$_wt_0"
      else
        printf '  %s %-*s  %s%-*s%s  %s%s%s\n' "$mark" "$nw" "$n" "$color" "$lw" "${labels[$j]}" "$_wt_0" "$_wt_d" "${ages[$j]}" "$_wt_0"
      fi
    done
  }

  printf '\033[?25l'
  _wt_clean_draw

  local key rest
  while true; do
    rest=""
    IFS= read -rs -k1 key || key=q  # stdin closed: treat as cancel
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
        printf '\033[%dA\033[J\033[?25h' $(( total + 1 ))
        unfunction _wt_clean_draw
        _wt_note "Cancelled"
        return 0
        ;;
    esac

    _wt_clean_draw
  done

  printf '\033[%dA\033[J\033[?25h' $(( total + 1 ))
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
      risky_names+=("${names[$i]}  ${_wt_d}${labels[$i]}${_wt_0}")
      continue
    fi
    to_remove+=("${paths[$i]}")
  done

  local n_sel=$(( ${#to_remove} + ${#risky_paths} ))
  if (( n_sel == 0 )); then
    _wt_note "Nothing selected"
    return 0
  fi
  _wt_answer "$title" "$n_sel selected"

  if (( ${#forced_names} > 0 )); then
    _wt_warn "Merged, but their uncommitted changes will be discarded:"
    for name in "${forced_names[@]}"; do print -r -- "    $name"; done
  fi

  if (( ${#risky_paths} > 0 )); then
    _wt_warn "${_wt_b}Not merged${_wt_0} — uncommitted changes are lost if forced:"
    for name in "${risky_names[@]}"; do print -r -- "    $name"; done
    if _wt_confirm "Force-remove these too?"; then
      for p in "${risky_paths[@]}"; do
        force[$p]=1
        to_remove+=("$p")
      done
    fi
  fi

  if (( ${#to_remove} == 0 )); then
    _wt_note "Nothing to remove"
    return 0
  fi

  local n_rm=${#to_remove}
  if ! _wt_confirm "Remove $n_rm worktree$( (( n_rm == 1 )) || print s)? Branches are kept."; then
    _wt_note "Cancelled"
    return 0
  fi

  local free_before free_after removed=0
  free_before="$(df -k "$main" | awk 'NR==2 {print $4}')"

  # Reverse sort puts nested worktrees before the worktree that contains them.
  for p in "${(@On)to_remove}"; do
    name="${p#$wt_root/}"
    name="${name#$main/}"
    if git worktree list --porcelain | grep -qF "worktree $p/"; then
      _wt_warn "Skipped $name ${_wt_d}(contains another worktree)${_wt_0}"
      continue
    fi
    if _wt_spin "Removing $name" "Removed $name${force[$p]:+ ${_wt_d}(forced)${_wt_0}}" git worktree remove ${force[$p]:+--force} "$p"; then
      (( removed++ ))
    fi
  done

  git worktree prune

  if (( removed > 0 )) && [ -f "$main/pnpm-lock.yaml" ] && command -v pnpm >/dev/null; then
    _wt_spin "Pruning pnpm store" "Pruned pnpm store" pnpm store prune || true
  fi

  free_after="$(df -k "$main" | awk 'NR==2 {print $4}')"
  local freed_kb=$(( free_after - free_before ))
  (( freed_kb < 0 )) && freed_kb=0  # free space drifts on its own; never report negative
  echo
  local freed
  if (( freed_kb >= 1048576 )); then
    freed="$(printf '%.1f GB' $(( freed_kb / 1048576.0 )))"
  else
    freed="$(( freed_kb / 1024 )) MB"
  fi
  printf '%s✓%s %sRemoved %d worktree%s%s %s· freed %s%s\n' \
    "$_wt_grn" "$_wt_0" "$_wt_b" "$removed" "$( (( removed == 1 )) || print s)" "$_wt_0" \
    "$_wt_d" "$freed" "$_wt_0"
}

# Picker title line: "? <title>  <hint>", dropping the hint if it wouldn't fit on one line.
_wt_picker_header() {
  local title="$1" hint="$2"
  if (( 2 + ${#title} + 2 + ${#hint} < ${COLUMNS:-80} )); then
    printf '%s?%s %s%s%s  %s%s%s\n' "$_wt_mag" "$_wt_0" "$_wt_b" "$title" "$_wt_0" "$_wt_d" "$hint" "$_wt_0"
  else
    printf '%s?%s %s%s%s\n' "$_wt_mag" "$_wt_0" "$_wt_b" "$title" "$_wt_0"
  fi
}

# Replaces a finished picker with its answer: "✓ <title> <answer>".
_wt_answer() {
  print -r -- "${_wt_grn}✓${_wt_0} ${_wt_b}$1${_wt_0} ${_wt_cyn}$2${_wt_0}"
}

# Single-select picker used by the repo, cd and rm pickers.
# Usage: _wt_select <title> <hint> <color-escape> <"name<TAB>detail">...
# An empty item draws a divider that navigation skips.
# The cursor starts on item $_wt_start if the caller sets it (local), else on item 1.
# Sets REPLY to the chosen index; returns 1 if cancelled.
_wt_select() {
  setopt localoptions noxtrace

  local title="$1" hint="$2" color="$3"
  shift 3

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
  if [[ "${_wt_start:-}" == <-> ]] && (( _wt_start >= 1 && _wt_start <= total )) && [ -n "${names[$_wt_start]}" ]; then
    idx=$_wt_start
  fi

  printf '\033[?25l'
  trap 'printf "\033[?25h"' EXIT

  while true; do
    (( drawn )) && printf '\033[%dA' $(( total + 1 ))
    drawn=1
    printf '\033[J'
    _wt_picker_header "$title" "$hint"
    for (( i=1; i<=total; i++ )); do
      n="${names[$i]}"
      (( ${#n} > w )) && n="${n[1,w-1]}…"
      if [ -z "$n" ]; then
        printf '  %s%s%s\n' "$_wt_d" "${(l:w::─:)}" "$_wt_0"
      elif (( i == idx )); then
        printf '%s❯%s %s%s%-*s%s  %s%s%s\n' "$color" "$_wt_0" "$_wt_b" "$color" "$w" "$n" "$_wt_0" "$_wt_d" "${details[$i]}" "$_wt_0"
      else
        printf '  %-*s  %s%s%s\n' "$w" "$n" "$_wt_d" "${details[$i]}" "$_wt_0"
      fi
    done

    rest=""
    IFS= read -rs -k1 key || key=q  # stdin closed: treat as cancel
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

  printf '\033[%dA\033[J\033[?25h' $(( total + 1 ))
  if (( cancelled )); then
    _wt_note "Cancelled"
    return 1
  fi
  _wt_answer "$title" "${names[$idx]}"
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

# cd into the worktree of branch $2 under worktrees dir $1.
_wt_go_branch() {
  local dir="$1/${2//\//-}"
  if [ ! -d "$dir" ]; then
    _wt_err "No worktree for '$2' in ${(D)1}"
    _wt_note "Run 'wt go' to pick one"
    return 1
  fi
  cd "$dir"
}

# wt go -r [repo] [branch]: picks the repo (or finds it by folder name), then the
# worktree (or goes straight to the branch).
_wt_go_repo() {
  local want="${1:-}" branch="${2:-}" main=""

  if [ -z "$want" ]; then
    _wt_pick_repo || return 0
    main="$REPLY"
  else
    local -a names mains
    _wt_known_repos
    local i=${names[(Ie)$want]}
    if (( i == 0 )); then
      _wt_err "No repo named '$want' in ${(D)WT_DIR}"
      _wt_note "Run 'wt go -r' to pick one"
      return 1
    fi
    main="${mains[$i]}"
  fi

  local wdir="$WT_DIR/${main:t}"
  if [ -n "$branch" ]; then
    _wt_go_branch "$wdir" "$branch"
  else
    _wt_cd_pick "$main" "$wdir"
  fi
}

# Interactive cd: main repo row, divider, then each worktree dir under $2.
# With --others as $3, the other known repos follow after another divider;
# picking one opens that repo's picker.
# Usage: _wt_cd_pick <main-repo> <worktrees-dir> [--others]
_wt_cd_pick() {
  setopt localoptions noxtrace

  local main_repo="$1" dir="$2" others="${3:-}"

  if [ ! -d "$main_repo" ]; then
    _wt_err "Folder not found: ${(D)main_repo}"
    return 1
  fi

  # Main repo first (labelled with its checked-out branch), then a divider and the worktrees.
  local main_branch
  main_branch="$(git -C "$main_repo" branch --show-current 2>/dev/null)"
  local -a items wt_items
  items=("${main_repo:t} (${main_branch:-detached})"$'\t'"$(git -C "$main_repo" log -1 --format=%cr 2>/dev/null)")
  [ -d "$dir" ] && wt_items=("${(@f)$(_wt_select_items "$dir")}")
  [ -n "${wt_items[1]:-}" ] && items+=("" "${wt_items[@]}")

  # Other repos go last; remember where they start so a pick can be told apart.
  local -a names mains
  local first_other=0 i
  if [ -n "$others" ]; then
    _wt_known_repos "$main_repo"
    if (( ${#mains} )); then
      items+=("")
      first_other=$(( ${#items} + 1 ))
      for (( i=1; i<=${#mains}; i++ )); do
        items+=("↪ ${names[$i]}"$'\t'"other repo · ${(D)mains[$i]}")
      done
    fi
  fi

  # Start on the worktree we're in (main repo row if we're in the main repo or elsewhere).
  local _wt_start=1 top
  top="$(git rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "$top" ] && [ "${top:h}" = "${dir:A}" ]; then
    for (( i=3; i<=${#items}; i++ )); do
      [ "${items[$i]%%$'\t'*}" = "${top:t}" ] && { _wt_start=$i; break; }
    done
  fi

  _wt_select "Open which worktree?" "↑↓ move · enter open · q cancel" "$_wt_cyn" "${items[@]}" || return 0

  if (( first_other && REPLY >= first_other )); then
    local other="${mains[$(( REPLY - first_other + 1 ))]}"
    _wt_cd_pick "$other" "$WT_DIR/${other:t}"
  elif (( REPLY == 1 )); then
    cd "$main_repo" || return 1
  else
    cd "$dir/${items[$REPLY]%%$'\t'*}" || return 1
  fi
}

# Shortcuts for the interactive pickers of the current repo (or a picked one outside a repo).
cdwt() { wt go; }
rmwt() { wt remove; }

# Interactive removal of one worktree dir under $2.
# Usage: _wt_rm_pick <main-repo> <worktrees-dir>
_wt_rm_pick() {
  setopt localoptions noxtrace

  local main_repo="$1" dir="$2"

  local -a items
  [ -d "$dir" ] && items=("${(@f)$(_wt_select_items "$dir")}")

  if [ -z "${items[1]:-}" ]; then
    _wt_ok "No worktrees to remove in ${(D)dir}"
    return 0
  fi

  _wt_select "Remove which worktree?" "↑↓ move · enter remove · q cancel" "$_wt_red" "${items[@]}" || return 0

  _wt_remove "$main_repo" "$dir/${items[$REPLY]%%$'\t'*}"
}

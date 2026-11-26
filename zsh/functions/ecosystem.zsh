# Helpers for the ecosystem tool: record/read the current directory in
# ~/Projects/ecosystem/cwd-path.js.

set-path() {
  local output_file="$HOME/Projects/ecosystem/cwd-path.js"
  local escaped_path

  escaped_path=$(printf '%s' "$PWD" | sed 's/"/\\"/g')

  printf 'export const cwd_path = "%s";\n' "$escaped_path" > "$output_file"
}

what-path() {
  local f="$HOME/Projects/ecosystem/cwd-path.js"
  [[ -f $f ]] && cat "$f" || echo "what-path: $f not found" >&2
}

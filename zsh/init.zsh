# Entry point for tooling shell functions. Source this from ~/.zshrc:
#   source "$HOME/Projects/tooling/zsh/init.zsh"

TOOLING_ZSH_DIR="${${(%):-%x}:A:h}"

for _tooling_file in "$TOOLING_ZSH_DIR"/functions/*.zsh(N); do
  source "$_tooling_file"
done
unset _tooling_file

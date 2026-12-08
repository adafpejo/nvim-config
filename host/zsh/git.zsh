
git-fworktree () {
  cd "$(git worktree list | fzf | awk '{print $1}')"
}

alias g-fuck-push="g add . && g amend --no-edit && g po HEAD --force"
alias g='git'

alias gl='git pull'
alias gpr='git pull --rebase'

alias gf='git fetch'

g-up() {
  branch=${1:-"master"}
  g fetch origin && g rebase origin/$branch
}
g-save() {
  g acm "chore: [save]"
  g po HEAD
}
g-pf() {
  g po HEAD --force
}


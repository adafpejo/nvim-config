# wt / wtclose — git worktree helpers (zsh-safe)
# NOTE: never use a local var named `path` in zsh — it's tied to $PATH and
# declaring it local blanks out PATH inside the function.
#
# Layout:
#   ~/_git/wt/<feature>/<repo>   one worktree per repo, branch wt-<feature>
# Open nvim in ~/_git/wt/<feature> to work across those checkouts together.
#
# wt <feature> [repo ...]
#   With no repos, uses the current repository.
#   A bare repo name is ~/_git/<name>, then ~/_git/_ext/<name>.
#   Paths and "." are accepted. From a repo under ~/_git, that repo is
#   included along with any names you pass. Lands in the feature directory.
#   Running wt again adds repos that are not there yet.
#
# wtclose
#   Inside one worktree: remove it and stay in the feature directory.
#   In the feature directory: remove every worktree in it.
# wtclose all
#   Same full teardown from anywhere under that feature directory.
# Branches are kept. Remove still uses --force, same as before.

_wt_git_home() {
  printf '%s\n' "${WT_GIT_HOME:-$HOME/_git}"
}

_wt_root() {
  if [[ -n "${WT_ROOT:-}" ]]; then
    printf '%s\n' "$WT_ROOT"
    return
  fi
  printf '%s/wt\n' "$(_wt_git_home)"
}

_wt_slug() {
  local slug
  slug="$(printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | tr ' ' '-' \
    | sed -E 's/[^a-z0-9-]//g; s/-+/-/g; s/^-+//; s/-+$//' \
    | cut -c1-40)"
  [[ -z "$slug" ]] && slug="worktree"
  printf '%s\n' "$slug"
}

_wt_main_worktree() {
  git -C "$1" worktree list --porcelain \
    | awk 'NR==1 { sub(/^worktree /, ""); print; exit }'
}

_wt_repo_name() {
  basename "$(_wt_main_worktree "$1")"
}

_wt_common() {
  local common
  common="$(git -C "$1" rev-parse --git-common-dir)"
  if [[ "$common" != /* ]]; then
    common="$(cd "$1" && cd "$common" && pwd)"
  fi
  printf '%s\n' "$common"
}

_wt_is_managed_repo() {
  local main home root
  main="$(_wt_main_worktree "$1")"
  main="${main:A}"
  home="$(_wt_git_home)"
  home="${home:A}"
  root="$(_wt_root)"
  root="${root:A}"
  [[ "$main" == "$home"/* && "$main" != "$root"/* ]]
}

_wt_feature_of() {
  local dir root rest feature
  dir="${1:A}"
  root="$(_wt_root)"
  root="${root:A}"
  [[ "$dir" == "$root"/* ]] || return 1
  rest="${dir#"$root"/}"
  feature="${rest%%/*}"
  [[ -n "$feature" ]] || return 1
  printf '%s\n' "${root}/${feature}"
}

_wt_resolve_repo() {
  local spec="$1"
  local candidate="" toplevel

  if [[ "$spec" == "." ]]; then
    toplevel="$(git rev-parse --show-toplevel 2>/dev/null)" || {
      echo "error: '.' is not inside a git repository" >&2
      return 1
    }
    printf '%s\n' "$toplevel"
    return 0
  fi

  if [[ "$spec" != /* && "$spec" != */* ]]; then
    if [[ -d "$(_wt_git_home)/$spec" ]]; then
      candidate="$(_wt_git_home)/$spec"
    elif [[ -d "$(_wt_git_home)/_ext/$spec" ]]; then
      candidate="$(_wt_git_home)/_ext/$spec"
    fi
  fi

  if [[ -z "$candidate" ]]; then
    if [[ -d "$spec" ]]; then
      candidate="${spec:A}"
    else
      echo "error: repo not found: $spec" >&2
      return 1
    fi
  fi

  toplevel="$(git -C "$candidate" rev-parse --show-toplevel 2>/dev/null)" || {
    echo "error: not a git repository: $candidate" >&2
    return 1
  }
  printf '%s\n' "$toplevel"
}

_wt_base() {
  local repo="$1"
  local ref
  for ref in master main; do
    if git -C "$repo" show-ref --verify --quiet "refs/heads/$ref"; then
      printf '%s\n' "$ref"
      return 0
    fi
  done
  for ref in master main; do
    if git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/$ref"; then
      printf '%s\n' "origin/$ref"
      return 0
    fi
  done
  return 1
}

_wt_feature_has_worktrees() {
  setopt LOCAL_OPTIONS NULL_GLOB
  local child
  for child in "$1"/*; do
    [[ -d "$child" ]] || continue
    if git -C "$child" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

_wt_add_one() {
  local repo="$1"
  local slug="$2"
  local container="$3"
  local name dest branch base c1 c2

  name="$(_wt_repo_name "$repo")"
  dest="${container:A}/${name}"
  branch="wt-${slug}"

  if [[ -e "$dest" ]]; then
    if [[ -d "$dest" ]] && git -C "$dest" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      c1="$(_wt_common "$repo")"
      c2="$(_wt_common "$dest")"
      if [[ "$c1" == "$c2" ]]; then
        echo ">> already present: $dest"
        return 0
      fi
    fi
    echo "error: path exists and is not a worktree of ${name}: $dest" >&2
    return 1
  fi

  if git -C "$repo" show-ref --verify --quiet "refs/heads/${branch}"; then
    echo ">> attaching ${name}: $dest (branch $branch)"
    git -C "$repo" worktree add "$dest" "$branch" || return 1
    return 0
  fi

  base="$(_wt_base "$repo")" || {
    echo "error: no master or main branch in ${name}" >&2
    return 1
  }
  echo ">> creating ${name}: $dest (branch $branch from $base)"
  git -C "$repo" worktree add -b "$branch" "$dest" "$base" || return 1
}

_wt_remove_worktree() {
  local wt_path="${1:A}"
  local land="${2:-}"
  local main_root
  main_root="$(_wt_main_worktree "$wt_path")"
  main_root="${main_root:A}"
  if [[ "$wt_path" == "$main_root" ]]; then
    echo "in the root git repo — nothing to close"
    return 0
  fi
  if [[ -n "$land" ]]; then
    cd "$land" || return 1
  else
    cd "$main_root" || return 1
  fi
  echo ">> removing worktree: $wt_path"
  git -C "$main_root" worktree remove "$wt_path" --force
}

_wt_close_feature() {
  setopt LOCAL_OPTIONS NULL_GLOB
  local feature_dir="$1"
  local child home
  local -a children
  [[ -d "$feature_dir" ]] || {
    echo "error: no feature dir: $feature_dir" >&2
    return 1
  }
  for child in "$feature_dir"/*; do
    [[ -d "$child" ]] || continue
    if git -C "$child" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      children+=("${child:A}")
    fi
  done
  home="$(_wt_git_home)"
  cd "$home" || return 1
  for child in "${children[@]}"; do
    _wt_remove_worktree "$child" "$home" || return 1
  done
  if rmdir "$feature_dir" 2>/dev/null; then
    echo ">> removed $feature_dir"
  else
    echo ">> left $feature_dir (not empty)"
    cd "$feature_dir" || return 1
  fi
}

wt() {
  local feature="$1"
  if [[ -z "$feature" ]]; then
    echo "usage: wt <feature> [repo ...]" >&2
    echo "  repo: ~/_git/<name>, a path, or . for the current repo" >&2
    return 1
  fi
  shift

  local slug container
  local -a specs repos
  local -A seen
  local spec resolved repo failed common

  slug="$(_wt_slug "$feature")"
  container="$(_wt_root)/${slug}"

  if (( $# == 0 )); then
    specs=(".")
  else
    specs=("$@")
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      resolved="$(git rev-parse --show-toplevel)"
      if _wt_is_managed_repo "$resolved"; then
        specs=("$resolved" "${specs[@]}")
      fi
    fi
  fi

  for spec in "${specs[@]}"; do
    resolved="$(_wt_resolve_repo "$spec")" || return 1
    common="$(_wt_common "$resolved")"
    if (( ${+seen[$common]} )); then
      continue
    fi
    seen[$common]=1
    repos+=("$resolved")
  done

  mkdir -p "$container" || return 1
  container="${container:A}"

  failed=0
  for repo in "${repos[@]}"; do
    _wt_add_one "$repo" "$slug" "$container" || failed=1
  done

  if (( failed )) && ! _wt_feature_has_worktrees "$container"; then
    rmdir "$container" 2>/dev/null || true
    return 1
  fi

  cd "$container" || return 1
  echo ">> feature: $container"
  return "$failed"
}

wtclose() {
  local arg="${1:-}"
  local here feature_dir repo_root main_root

  if [[ -n "$arg" && "$arg" != "all" ]]; then
    echo "usage: wtclose [all]" >&2
    return 1
  fi

  here="${PWD:A}"

  if [[ "$arg" == "all" ]]; then
    feature_dir="$(_wt_feature_of "$here")" || {
      echo "error: wtclose all must be run inside ~/_git/wt/<feature>" >&2
      return 1
    }
    _wt_close_feature "$feature_dir"
    return
  fi

  feature_dir="$(_wt_feature_of "$here")" || feature_dir=""
  if [[ -n "$feature_dir" && "$here" == "$feature_dir" ]]; then
    _wt_close_feature "$feature_dir"
    return
  fi

  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "error: not inside a git repository" >&2
    return 1
  fi

  repo_root="$(git rev-parse --show-toplevel)"
  feature_dir="$(_wt_feature_of "$repo_root")" || feature_dir=""

  if [[ -n "$feature_dir" && "$repo_root" != "$feature_dir" ]]; then
    main_root="$(_wt_main_worktree "$repo_root")"
    _wt_remove_worktree "$repo_root" "$feature_dir" || return 1
    if ! _wt_feature_has_worktrees "$feature_dir"; then
      if rmdir "$feature_dir" 2>/dev/null; then
        echo ">> removed $feature_dir"
        cd "$main_root" || return 1
      fi
    fi
    return 0
  fi

  _wt_remove_worktree "$repo_root" || return 1
}

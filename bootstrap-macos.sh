#!/usr/bin/env bash
# Install or refresh the macOS side of this repo.
# Safe to run again: upgrades Brewfile packages, installs and upgrades the
# mise tools in mise.toml, and rewrites the marked block in ~/.zshrc.
# Does not remove packages that are not in the Brewfile.
set -euo pipefail

export NONINTERACTIVE=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_ENV_HINTS=1
export MISE_YES=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CONFIG="${HOME}/.config/nvim"
MARK_BEGIN="# >>> nvim-config >>>"
MARK_END="# <<< nvim-config <<<"

log() { printf '\n== %s\n' "$*"; }

if [[ ! -d "$CONFIG" ]] || [[ "$ROOT" != "$(cd "$CONFIG" && pwd -P)" ]]; then
  echo "This repo has to live at ${CONFIG}."
  echo "  git clone git@github.com:adafpejo/nvim-config.git ${CONFIG}"
  echo "  ${CONFIG}/bootstrap-macos.sh"
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Xcode Command Line Tools are not installed."
  echo "Finish the installer dialog, then run this script again."
  xcode-select --install || true
  exit 1
fi

if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
elif ! command -v brew >/dev/null 2>&1; then
  log "Installing Homebrew"
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi

# Login shells need brew on PATH. Skip when any shellenv line is already present.
zprofile="${HOME}/.zprofile"
touch "$zprofile"
if ! grep -q 'brew shellenv' "$zprofile"; then
  printf '\n# >>> nvim-config brew >>>\neval "$(%s shellenv)"\n# <<< nvim-config brew <<<\n' "$(command -v brew)" >> "$zprofile"
fi

log "Updating Homebrew"
brew update

log "Installing and upgrading Brewfile packages"
brew bundle --file "${ROOT}/Brewfile" --upgrade

log "mise"
mkdir -p "${HOME}/.config/mise/conf.d"
ln -sfn "${ROOT}/mise.toml" "${HOME}/.config/mise/conf.d/nvim.toml"
mise trust -y "${ROOT}/mise.toml" >/dev/null
export HOMEBREW_PREFIX="$(brew --prefix)"
eval "$(mise activate bash)"
mise install -y
mise upgrade -y

log "Shell helpers"
chmod +x "${ROOT}/host/bin/"*
mkdir -p "${HOME}/_git" "${HOME}/_my"

log "Updating ~/.zshrc"
python3 - "${HOME}/.zshrc" "$MARK_BEGIN" "$MARK_END" <<'PY'
import pathlib, sys
path, begin, end = sys.argv[1:]
file = pathlib.Path(path)
text = file.read_text() if file.exists() else ""
block = """{begin}
export PATH="$HOME/.config/nvim/host/bin:$PATH"
eval "$(mise activate zsh)"
source "$HOME/.config/nvim/host/zsh/zsh.zsh"
{end}""".format(begin=begin, end=end)
if begin in text and end in text:
    pre, rest = text.split(begin, 1)
    _, post = rest.split(end, 1)
    new = pre.rstrip() + "\n\n" + block + "\n" + post.lstrip("\n")
else:
    base = text.rstrip()
    new = (base + "\n\n" if base else "") + block + "\n"
if not new.endswith("\n"):
    new += "\n"
file.write_text(new)
PY

nvim_ver="$(nvim --version | awk 'NR==1 { print $2 }' | sed 's/^v//')"
major="${nvim_ver%%.*}"
rest="${nvim_ver#*.}"
minor="${rest%%.*}"
if [[ "$major" -lt 0 ]] || { [[ "$major" -eq 0 ]] && [[ "$minor" -lt 11 ]]; }; then
  echo "Neovim ${nvim_ver} is too old. This config needs 0.11 or newer."
  exit 1
fi

lua_bin="$(mise which lua)"
lua_ver="$("$lua_bin" -v 2>&1 || true)"
case "$lua_ver" in
  *5.4*) ;;
  *)
    echo "mise lua is ${lua_ver}, and luacheck needs Lua 5.4."
    exit 1
    ;;
esac

for tool in go node php cargo tree-sitter; do
  if ! mise which "$tool" >/dev/null 2>&1; then
    echo "mise did not install ${tool}."
    exit 1
  fi
done

cat <<EOF

Ready.
  Neovim ${nvim_ver}
  $(mise ls --current)

Open a new terminal so ~/.zshrc is picked up.
Run tests with: mise run test
The first nvim launch installs Mason language tools and needs the network.

Not installed on purpose (add them yourself when you need them):
  deno, yt-dlp          getsong / getsubs
  Ghostty or Kitty      image previews inside nvim
  gcloud, kubectl, helm, terraform, docker, a JDK
EOF

#!/usr/bin/env bash
# Install or refresh the macOS side of this repo.
# Safe to run again: upgrades Brewfile packages, updates Rust, and rewrites
# the marked block in ~/.zshrc. Does not remove packages that are not in the Brewfile.
set -euo pipefail

export NONINTERACTIVE=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_ENV_HINTS=1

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

log "Rustup"
if [[ -x "${HOME}/.cargo/bin/rustup" ]]; then
  "${HOME}/.cargo/bin/rustup" self update || true
  "${HOME}/.cargo/bin/rustup" update stable
  "${HOME}/.cargo/bin/rustup" component add rustfmt clippy
else
  curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | \
    sh -s -- -y --no-modify-path --default-toolchain stable --profile default
fi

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
[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"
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

lua54=""
for candidate in /opt/homebrew/opt/lua@5.4/bin/lua5.4 /usr/local/opt/lua@5.4/bin/lua5.4; do
  if [[ -x "$candidate" ]]; then
    lua54="$candidate"
    break
  fi
done
if [[ -z "$lua54" ]]; then
  echo "lua5.4 is not at the Homebrew keg path this config checks."
  exit 1
fi

cat <<EOF

Ready.
  Neovim ${nvim_ver}
  lua5.4 ${lua54}
  cargo  ${HOME}/.cargo/bin

Open a new terminal so ~/.zshrc is picked up.
The first nvim launch installs Mason language tools and needs the network.

Not installed on purpose (add them yourself when you need them):
  deno, yt-dlp          getsong / getsubs
  Ghostty or Kitty      image previews inside nvim
  gcloud, kubectl, helm, terraform, docker, mise, a JDK
EOF

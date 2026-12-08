alias 2..='cd ../..'
alias 3..='cd ../../..'
alias 4..='cd ../../../..'
alias 5..='cd ../../../../..'

alias q='exit'

# alias screen='screen -U'
# alias tmux="tmux -2 -f '$XDG_CONFIG_HOME/tmux/tmux.conf'"
# alias tmuxa='tmux attach || tmux new-session'

# nvim <3
export EDITOR="nvim"

alias vi="nvim --noplugins"
alias vim="$EDITOR"
alias nvimdev="NVIM_APPNAME=nvim-tree-git nvim"

if [[ "$EDITOR" == nvim ]]; then
  alias vimdiff='nvim -d'
fi

if [ -z ${EVANHAHN_IS_SOURCING_ZSH_FROM_ANOTHER_SHELL+x} ]; then
  alias mv='nocorrect mv -i -v'
  alias cp='nocorrect cp -i -v'
  alias mkdir='nocorrect mkdir -p -v'
  alias ln='nocorrect ln -v'
fi

alias ,,='cd ..'
alias ..l='cd .. && ls'
alias :q='exit'
alias cd..='cd ..'
alias mdkir='mkdir'
alias dc='cd'
alias sl='ls'

mkcd () {
  \mkdir -p "$1"
  cd "$1"
}

tempe () {
  cd "$(mktemp -d)"
  chmod -R 0700 .
  if [[ $# -eq 1 ]]; then
    \mkdir -p "$1"
    cd "$1"
    chmod -R 0700 .
  fi
}

boop () {
  local last="$?"
  if [[ "$last" == '0' ]]; then
    sfx good
  else
    sfx bad
  fi
  $(exit "$last")
}

alias pn="pnpm"
alias pw="npx playwright"
alias rmnm="rm -rf node_modules"
alias gomy="cd ~/_my"
alias gogit="cd ~/_git"
alias gobb="cd ~/_sembb"
alias v="nvim"
alias h="helm"
alias k="kubectl"
alias kctx="kubectx"
alias kns="kubens"
alias mk="minikube"
alias t="terraform"
alias flut="flutter"
alias py="python"
alias vact="source .venv/bin/activate"
alias gorepl="yaegi"
alias m="make"
alias cc="claude"

alias gc="gcloud"
alias gci="gcloud compute instances"
gcsh() {
  local project=${1:-$(gcloud config get-value project)}

  instance=$(gcloud compute instances list --project="$project" \
    --format="value(name,zone)" | fzf)

  [[ -z "$instance" ]] && return 1

  name=$(echo $instance | awk '{print $1}')
  zone=$(echo $instance | awk '{print $2}')

  gcloud compute ssh "$name" --zone="$zone" --project="$project" --internal-ip
}
alias gcl="gcloud config list"
alias gcp="gcloud config set project"

prompt_context() {
  if [[ -n "$SSH_CLIENT" ]]; then
    prompt_segment black default "%(!.%{%F{yellow}%}.)%n@%m"
  fi
}

RPROMPT="%*"

find-port() {
  sudo lsof -i tcp:$1
}
dot() {
    cd ~/.${1}
    v
}
config() {
    cd ~/.config/${1}
    v
}
locals() {
    cd ~/.local/share/${1}
    v
}
nvimconfig() {
  cd ~/.config/nvim/
  v
}
aiconfig() {
  cd ~/.config/aichat
  v
}
zshconfig() {
  v ~/.zshrc
}
ghostconfig() {
  v ~/.config/ghostty/config
}
zshreload() {
  source ~/.zshrc
}

semnotes() {
  cd ~/_git/semnotes/
  v
}
devnotes() {
  cd ~/_my/devnotes/
  v
}

# pw-server() {
#     echo "execute:     docker run --rm --platform linux/amd64 -p 53333:53333 frozen-docker.artifactory.semrush.net/chromium-pw-server:18.19.0_1.40.1"
#     docker run --rm --platform linux/amd64 -p 53333:53333 frozen-docker.artifactory.semrush.net/chromium-pw-server:18.19.0_1.40.1
# }

pw-server() {
    echo "execute:     docker run --rm --platform linux/amd64 -p 53333:53333 frozen-docker.artifactory.semrush.net/chromium-pw-server:18.19.0_1.52.0"
    docker run --rm --platform linux/amd64 -p 53333:53333 frozen-docker.artifactory.semrush.net/chromium-pw-server:18.19.0_1.52.0
}

pni() {
    mise install
    corepack enable
    corepack prepare --activate
    pnpm install
}

function pnrun() {
    if [ -f pnpm-lock.yaml ]; then
        pm="pnpm"
    elif [ -f yarn.lock ]; then
        pm="yarn"
    elif [ -f package-lock.json ]; then
        pm="npm"
    else
        echo "No recognized package manager lock file found. Using npm by default."
        pm="npm"
    fi
    echo "Detected package manager: $pm"
    "$pm" "$@"
}

lint() {
    pnrun run lint
}

typecheck() {
    echo "Execute tsc --noEmit..."
    pnrun tsc --noEmit
    echo "Done!"
}

frozen-checks() {
    lint
    pnrun run test
    typecheck
}


# Define the list of directories to search within
DIRECTORIES=(
    "~/_my"
    "~/_git"
    "~/_semhub"
)

iterate_one_level() {
    local dir="$1"

    if [ ! -d "$dir" ]; then
        echo "Error: $dir is not a directory."
        return 1
    fi

    for subdir in "$dir"/*; do
        if [ -d "$subdir" ]; then
            echo "Processing directory: $subdir"
            # Add your operations here for each directory
        fi
    done
}

clean() {
    for item in "${DIRECTORIES[@]}"; do
        # Expand tilde to full home directory path
        expanded_item=$(eval echo "$item")

        # Check if directory exists before searching
        if [ -d "$expanded_item" ]; then
            find "$expanded_item" -mindepth 2 -maxdepth 2 -type f -name "package.json" -exec sh -c '
                dir=$(dirname "$0")
                echo "Looking in $dir"
                if [ -d "$dir/node_modules" ]; then
                    echo "Removing node_modules from $dir"
                    rm -rf "$dir/node_modules"
                    echo "Removed"
                else
                    echo "No node_modules found in $dir"
                fi
            ' {} \;
        else
            echo "Directory not found: $item"
        fi
    done
}

# Function to search for a directory by name, change to it, and execute "v"
project() {
    local search_name="$1"
    if [ -z "$search_name" ]; then
        echo "Usage: project <directory_name>"
        return 1
    fi

    local found_dir=""
    # Loop through each predefined directory
    for dir in "${DIRECTORIES[@]}"; do
        # Search for directories with names that start with the provided search_name.
        # The -iname option makes the search case-insensitive.
        found_dir=$(find "$dir" -mindepth 2 -maxdepth 2 -type d -iname "${search_name}" 2>/dev/null | head -n 1)
        if [ -n "$found_dir" ]; then
            cd "$found_dir" || { echo "Failed to change directory to $found_dir"; return 1; }
            echo "Changed directory to $found_dir"
            v  # Execute the 'v' command (assumed to be defined elsewhere)
            return 0
        fi
    done

    echo "Directory '$search_name' not found in predefined directories"
    return 1
}

combine() {
  output="${1:-combined.txt}"
  > "$output"
  find . -type d -name examples -print0 |
    while IFS= read -r -d '' dir; do
      find "$dir" -type f -print0 |
        while IFS= read -r -d '' file; do
          printf "## %s\n" "$file" >> "$output"
          cat "$file"        >> "$output"
          printf "\n\n"      >> "$output"
        done
    done
  echo "✅ All example files concatenated into $output"
}


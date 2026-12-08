# Host shell

Shell config and small CLI tools that live with the Neovim repo so one clone sets up a Mac.

**Location:** `~/.config/nvim/host`  
**Setup:** `mise run setup`, or `~/.config/nvim/bootstrap-macos.sh` the first time mise is not installed yet. Both are safe to run again.

---

## Layout

```
host/
├── beep.opus         # Timer / notification sound
├── pug-icon.png
├── bin/              # On PATH after bootstrap
└── zsh/
    ├── zsh.zsh       # Entrypoint
    ├── aliases.zsh
    ├── git.zsh
    ├── wt.zsh
    ├── ps1.zsh
    ├── tokenmac.zsh
    └── opencode.zsh
```

`zsh.zsh` sources, in order: `aliases` → `opencode` → `tokenmac` → `ps1` → `git` → `wt`.

Bootstrap writes this block into `~/.zshrc` and replaces it on every run:

```zsh
# >>> nvim-config >>>
export PATH="$HOME/.config/nvim/host/bin:$PATH"
eval "$(mise activate zsh)"
source "$HOME/.config/nvim/host/zsh/zsh.zsh"
# <<< nvim-config <<<
```

Tests: `mise run test` from any directory. Tool versions are in `mise.toml`.

On a Mac, the same setup installs the iOS toolchain: Xcode (stable 27.2), CocoaPods, fastlane, SwiftLint, SwiftFormat, xcbeautify, and ios-deploy. Xcode is downloaded from the App Store when that account is already signed in. Otherwise run `xcodes install 27.2 --select` with your Apple ID, then `mise run setup` again so the license and iOS simulator are finished.

## Commands

| Command | Role |
|---------|------|
| `bb` | Run a command in the background; silence stdout/stderr if TTY |
| `copy` | Clipboard via `pbcopy` |
| `dsrm` | Delete `.DS_Store` files under `.` |
| `sfx <file>` | Play audio from this `host/` directory with `mpv` |
| `timer <secs>` | Sleep, play beep, notify |
| `notify <title>` | macOS notification via `terminal-notifier` |
| `getsong` | `yt-dlp` best audio download (install `yt-dlp` yourself) |
| `getsubs` | Deno script for English VTT subs (install `deno` and `yt-dlp` yourself) |
| `emoji` | Searchable emoji keyword list |
| `dir_to_prompt` | Concatenate regular files in a directory into `./promo` |
| `g-new-tree` | Worktree beside the repo for the current branch |
| `pull-repos` | Fast-forward `master` (or `main`) in each child repo |
| `create_user` / `delete_user` | Semrush RC test users via `@frozen-team/ui-test-core` |

`wt` / `wtclose` live in `zsh/wt.zsh`. Worktrees go under `~/_git` unless `WT_GIT_HOME` is set. Bootstrap creates `~/_git` and `~/_my`.

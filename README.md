# replace-chars.sh  [![ShellCheck Lint](https://github.com/all4pc-coder/Mint-post-install/actions/workflows/lint.yml/badge.svg)](https://github.com/all4pc-coder/Mint-post-install/actions/workflows/lint.yml)

A safe, UTF-8/Cyrillic-aware Bash utility for Linux (tested on Linux Mint 22.3) that recursively replaces characters in file and directory names from the bottom up.

Designed for cleaning messy downloads, wallpaper collections, terminal-piped artifacts, and cross-platform archives without breaking directory paths, colliding with existing files, or choking on special characters.

---

## Features

* **Bottom-Up Traversal (`find -depth`):** Renames deeply nested files before renaming their parent directories so paths never break mid-run.
* **Full UTF-8 & Cyrillic Support:** Natively handles multi-byte Unicode characters (Cyrillic, accented Latin) alongside standard ASCII.
* **Safe Path & Flag Handling:** Uses null-delimited streams (`-print0` / `read -d ''`) and automatic `./-` prefix normalization so filenames with spaces, newlines, or leading hyphens (`-file.txt`) never get mistaken for CLI flags.
* **Squeeze & Stem Trimming (`-s`, `--squeeze`):** Collapses consecutive replacement characters into one and trims stray leading/trailing replacement characters while preserving file extensions and leading dotfiles (e.g., `._my___folder` → `.my-folder`).
* **Invisible, Control & ANSI Escape Sanitizer (`-c`, `--clean`):** Strips full ANSI terminal color/escape sequences (`\033[...m`, including 256-color and bold/underline codes), ASCII control characters (`\r`, `\n`, `\t`, `DEL`), zero-width Unicode characters (`U+200B`–`U+200D`), Byte Order Marks (`U+FEFF`), and converts non-breaking spaces (`U+00A0`) into regular spaces.
* **Extension Filtering (`-e`, `--ext`):** Restricts renaming to specific file extensions (case-insensitive) while still cleaning up directory names. Implemented via an isolated `should_process()` function.
* **Dry-Run Previews (`-d`, `--dry-run`):** Simulates every rename or rollback safely without touching disk or writing logs.
* **Inode-Safe Session Logging & Auto-Pruning:** Logs all operations to `/var/log/replace-chars.log` (safely escaping multiline filenames) and automatically prunes the log in-place (`cp` + `rm`) to the most recent 2,500 lines while preserving file ownership and permissions.
* **One-Step Rollback (`-r`, `--revert`):** Reads the last logged session in reverse order (`tac`) to restore original file and folder names safely.
* **Concurrency Lock (`flock`):** Prevents overlapping instances from running simultaneously.
* **Desktop Notifications (`notify-send`):** Pops up a summary notification on completion—and triggers a persistent critical alert with failure details if collisions or permission errors occur.

---

## Installation

### 1. Install the Script
Copy the script into your local binary folder and make it executable:

    mkdir -p ~/.local/bin
    cp replace-chars.sh ~/.local/bin/replace-chars.sh
    chmod +x ~/.local/bin/replace-chars.sh

*(Note: On Linux Mint, `~/.local/bin` is automatically added to your `$PATH` on login if the directory exists.)*

### 2. Initialize Log Permissions (One-Time Setup)
Grant your user write access to `/var/log/replace-chars.log` so you do not need `sudo` for regular folders:

    sudo touch /var/log/replace-chars.log
    sudo chown "$USER":"$USER" /var/log/replace-chars.log

### 3. Optional Verification
Verify syntax and best practices using `shellcheck`:

    sudo apt install shellcheck
    shellcheck ~/.local/bin/replace-chars.sh

---

## Usage

    replace-chars.sh [OPTIONS] <folder_path> [old_char] [new_char]
    replace-chars.sh --revert [--dry-run]

### Arguments

| Argument | Description | Default |
| :--- | :--- | :--- |
| `folder_path` | Target directory to process recursively | *(Required)* |
| `old_char` | Character or substring to replace | `" "` (Space) |
| `new_char` | Replacement character or substring | `"-"` (Hyphen) |

### Options

| Flag | Description |
| :--- | :--- |
| `-d`, `--dry-run` | Preview changes without modifying files or writing logs |
| `-e`, `--ext LIST` | Comma-separated extensions to process (e.g., `jpg,png,pdf`); directories are still renamed |
| `-s`, `--squeeze` | Collapse consecutive `new_char`s into one and trim leading/trailing ones from stems |
| `-c`, `--clean` | Strip ANSI color codes, control chars (`\r`, `\n`, `\t`, `DEL`), and invisible Unicode spaces |
| `-r`, `--revert` | Undo the most recent logged rename batch |
| `-v`, `--version` | Show script version and exit |
| `-h`, `--help` | Display help message and exit |

---

## Examples

Preview replacing spaces with hyphens (default behavior):

    replace-chars.sh --dry-run "/home/$USER/Pictures/Wallpapers"

Clean ANSI color codes and invisible characters, replace spaces with underscores, and squeeze repeats:

    replace-chars.sh -s -c "/home/$USER/Downloads/Messy Folder" " " "_"

Target only specific image/document extensions (plus folder names):

    replace-chars.sh --ext jpg,jpeg,png,webp "/home/$USER/Pictures/Wallpapers"

Process a folder whose name starts with a hyphen:

    replace-chars.sh --squeeze "-leading-hyphen-folder" "-" "_"

Preview and execute a rollback of the last run:

    replace-chars.sh --revert --dry-run
    replace-chars.sh --revert

---

## Notes & Troubleshooting

* **Name Collisions:** If renaming an item would overwrite an existing file or folder with the same name, the script skips it, logs a `SKIPPED` entry, and alerts you via desktop notification.
* **Running with `sudo`:** Because `~/.local/bin` is not in `root`'s `$PATH`, use the full path when modifying system folders (e.g., `sudo ~/.local/bin/replace-chars.sh /usr/share/backgrounds/...`). Desktop notifications still route to your active user session.
* **Customizing File Filtering:** Edit the `should_process()` function near the top of `replace-chars.sh` to customize extension rules or skip directory renaming when `--ext` is active.

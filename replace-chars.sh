#!/usr/bin/env bash

# replace-chars.sh is a safe, UTF-8/Cyrillic-aware Bash utility for Linux which
# recursively replaces characters in file and directory names from the bottom up.
# Designed for cleaning messy downloads, wallpaper collections, and cross-platform
# archives without breaking directory paths, colliding with existing files,
# or choking on special characters. (tested on Linux Mint 22.3)

# ==============================================================================
# CONFIGURATION & DEFAULTS
# ==============================================================================
VERSION="0.9.1"
LOG_FILE="/var/log/replace-chars.log"
MAX_LOG_LINES=2500
LOCK_FILE="/tmp/replace-chars.lock"
SQUEEZE_CHARS=false
CLEAN_CHARS=false
ALLOWED_EXTS=()

# ==============================================================================
# CONCURRENCY LOCK
# ==============================================================================
exec 200>"$LOCK_FILE"
if ! flock -n 200; then
    echo "Error: Another instance of $(basename "$0") is already running." >&2
    exit 1
fi

# ==============================================================================
# NOTIFICATIONS & LOGGING HELPERS
# ==============================================================================
send_notification() {
    local title="$1"
    local message="$2"
    local urgency="${3:-normal}" # low, normal, critical

    if command -v notify-send >/dev/null 2>&1; then
        # Works smoothly even if executed via sudo by targeting the desktop user's bus
        if [ -n "$SUDO_USER" ]; then
            local user_id
            user_id=$(id -u "$SUDO_USER")
            sudo -u "$SUDO_USER" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$user_id/bus" \
                notify-send -u "$urgency" -i dialog-information "$title" "$message" 2>/dev/null || true
        else
            notify-send -u "$urgency" -i dialog-information "$title" "$message" 2>/dev/null || true
        fi
    fi
}

init_logging() {
    if ! touch "$LOG_FILE" 2>/dev/null; then
        echo "Error: Cannot write to $LOG_FILE. Run once with:" >&2
        echo "  sudo touch $LOG_FILE && sudo chown \$USER:\$USER $LOG_FILE" >&2
        exit 1
    fi
}

log_msg() {
    local message="$1"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] $message" >> "$LOG_FILE"
}

prune_log() {
    if [ -f "$LOG_FILE" ] && [ -w "$LOG_FILE" ]; then
        local line_count
        line_count=$(wc -l < "$LOG_FILE")
        if [ "$line_count" -gt "$MAX_LOG_LINES" ]; then
            local tmp_log
            tmp_log=$(mktemp)
            if tail -n "$MAX_LOG_LINES" "$LOG_FILE" > "$tmp_log" && [ -s "$tmp_log" ]; then
                cp "$tmp_log" "$LOG_FILE"
            fi
            rm -f "$tmp_log"
        fi
    fi
}

# ==============================================================================
# ISOLATED FILTER FUNCTION (Override or modify as needed)
# ==============================================================================
should_process() {
    local filepath="$1"
    local filename
    filename=$(basename -- "$filepath")

    if [ ${#ALLOWED_EXTS[@]} -eq 0 ]; then
        return 0
    fi

    if [ -d "$filepath" ]; then
        return 0
    fi

    local ext="${filename##*.}"
    ext="${ext,,}"

    if [[ "$filename" == "$ext" ]]; then
        return 1
    fi

    for allowed in "${ALLOWED_EXTS[@]}"; do
        local clean_allowed="${allowed#.}"
        if [[ "$ext" == "${clean_allowed,,}" ]]; then
            return 0
        fi
    done

    return 1
}

# ==============================================================================
# REVERT LOGIC (Undoes the last logged batch in reverse order)
# ==============================================================================
run_revert() {
    init_logging

    if [ ! -s "$LOG_FILE" ]; then
        echo "Error: Log file is empty. Nothing to revert." >&2
        exit 1
    fi

    # Find line number of the last START entry (excluding previous REVERT runs)
    local last_start_line
    last_start_line=$(grep -n "] START:" "$LOG_FILE" | tail -n 1 | cut -d: -f1)

    if [ -z "$last_start_line" ]; then
        echo "Error: No valid rename session found in $LOG_FILE." >&2
        exit 1
    fi

    # Extract RENAMED lines from that session and reverse them (tac) so parent
    # folders are restored BEFORE the files inside them
    mapfile -t rename_entries < <(tail -n +"$last_start_line" "$LOG_FILE" | grep "] RENAMED:" | tac)

    if [ ${#rename_entries[@]} -eq 0 ]; then
        echo "Nothing was renamed in the last logged session."
        exit 0
    fi

    local reverted_count=0
    local failed_count=0
    local fail_reasons=()

    if [ "$DRY_RUN" = true ]; then
        echo "=== DRY RUN REVERT: Previewing rollback of ${#rename_entries[@]} item(s) ==="
    else
        log_msg "REVERT_START: Rolling back ${#rename_entries[@]} item(s) from line $last_start_line"
    fi

    for entry in "${rename_entries[@]}"; do
        # Parse: [YYYY-MM-DD HH:MM:SS] RENAMED: 'old_path' -> 'new_path'
        local payload="${entry#*RENAMED: \'}"
        local orig_path="${payload%%\' -> \'*}"
        local curr_path="${payload#*\' -> \'}"
        curr_path="${curr_path%\'}"

        # Decode escaped \n, \r, and \\ back into literal characters
        printf -v orig_path '%b' "$orig_path"
        printf -v curr_path '%b' "$curr_path"

        if [ "$DRY_RUN" = true ]; then
            echo "[PREVIEW REVERT] '$curr_path'  -->  '$orig_path'"
            continue
        fi

        if [ ! -e "$curr_path" ]; then
            ((failed_count++))
            local msg="Missing target: '$curr_path'"
            fail_reasons+=("$msg")
            log_msg "REVERT_ERROR: $msg"
        elif [ -e "$orig_path" ]; then
            ((failed_count++))
            local msg="Collision (original name already exists): '$orig_path'"
            fail_reasons+=("$msg")
            log_msg "REVERT_ERROR: $msg"
        else
            local err_out
            if err_out=$(mv -- "$curr_path" "$orig_path" 2>&1); then
                ((reverted_count++))
                log_msg "REVERTED: '$curr_path' -> '$orig_path'"
            else
                ((failed_count++))
                local msg="mv failed for '$curr_path': $err_out"
                fail_reasons+=("$msg")
                log_msg "REVERT_ERROR: $msg"
            fi
        fi
    done

    if [ "$DRY_RUN" = false ]; then
        log_msg "REVERT_END: Reverted=$reverted_count | Failed=$failed_count"
        prune_log

        echo "Revert complete: $reverted_count restored, $failed_count failed."
        if [ "$failed_count" -gt 0 ]; then
            printf '  - %s\n' "${fail_reasons[@]}"
            send_notification "Replace Chars: Revert Warning" \
                "Restored: $reverted_count | Failed: $failed_count\nCheck $LOG_FILE for details." "critical"
        else
            send_notification "Replace Chars: Revert Complete" \
                "Successfully restored $reverted_count item(s)." "normal"
        fi
    fi
}

show_help() {
    cat << EOF
Usage: $(basename "$0") [OPTIONS] <folder_path> [old_char] [new_char]
       $(basename "$0") --revert [--dry-run]

Recursively replaces characters in file and folder names (UTF-8 / Cyrillic safe).

Arguments:
  folder_path          Target directory to process recursively
  old_char             Character/string to replace (default: space " ")
  new_char             Replacement character/string (default: hyphen "-")

Options:
  -d, --dry-run        Preview changes without renaming anything or logging
  -e, --ext LIST       Only rename files with listed extensions (e.g., jpg,png,pdf)
                       Note: Directory names are still processed
  -s, --squeeze        Collapse consecutive replacement chars into one and trim
                       leading/trailing ones from filename stems
  -c, --clean          Strip non-printable/control chars (\r, \n, \t, DEL) and
                       invisible Unicode spaces (zero-width, BOM, NBSP)
  -r, --revert         Undo the most recent logged rename batch
  -v, --version        Show script version and exit
  -h, --help           Show this help message and exit

Examples:
  $(basename "$0") -s -c "/path/to/My Folder"
  $(basename "$0") --dry-run --ext jpg,png "/path/to/Wallpapers" " " "_"
  $(basename "$0") --revert
EOF
}

# ==============================================================================
# ARGUMENT PARSING
# ==============================================================================
DRY_RUN=false
REVERT_MODE=false
POSITIONAL_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run|-d)
            DRY_RUN=true
            shift
            ;;
        --revert|-r)
            REVERT_MODE=true
            shift
            ;;
        --squeeze|-s)
            SQUEEZE_CHARS=true
            shift
            ;;
        --clean|-c)
            CLEAN_CHARS=true
            shift
            ;;
        --version|-v)
            echo "$(basename "$0") v$VERSION"
            exit 0
            ;;
        --help|-h)
            show_help
            exit 0
            ;;
        --ext|-e)
            if [[ -z "$2" || "$2" == -* ]]; then
                echo "Error: --ext requires a comma-separated list (e.g., --ext jpg,png,pdf)" >&2
                exit 1
            fi
            IFS=',' read -ra RAW_EXTS <<< "$2"
            for item in "${RAW_EXTS[@]}"; do
                trimmed="${item//[[:space:]]/}"
                [[ -n "$trimmed" ]] && ALLOWED_EXTS+=("$trimmed")
            done
            shift 2
            ;;
        --ext=*)
            EXT_VAL="${1#*=}"
            IFS=',' read -ra RAW_EXTS <<< "$EXT_VAL"
            for item in "${RAW_EXTS[@]}"; do
                trimmed="${item//[[:space:]]/}"
                [[ -n "$trimmed" ]] && ALLOWED_EXTS+=("$trimmed")
            done
            shift
            ;;
        --)
            POSITIONAL_ARGS+=("$@")
            shift
            break
            ;;
        -)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
        --*)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
        -*)
            # Single-dash multi-char strings (like "-ol-----ds=/") are target paths, not flags
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
        *)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
    esac
done

if [ "$REVERT_MODE" = true ]; then
    run_revert
    exit 0
fi

TARGET_DIR="${POSITIONAL_ARGS[0]%/}"
# If TARGET_DIR starts with '-', prepend './' so find, basename, and dirname don't treat it as a flag
if [[ "$TARGET_DIR" == -* ]]; then
    TARGET_DIR="./$TARGET_DIR"
fi
OLD_CHAR="${POSITIONAL_ARGS[1]:- }"
NEW_CHAR="${POSITIONAL_ARGS[2]:--}"

if [ -z "$TARGET_DIR" ]; then
    show_help
    exit 1
elif [ ! -e "$TARGET_DIR" ]; then
    echo "Error: Target path '$TARGET_DIR' does not exist." >&2
    exit 1
fi

# ==============================================================================
# MAIN EXECUTION
# ==============================================================================
if [ "$DRY_RUN" = true ]; then
    echo "=== DRY RUN MODE: No files or folders will be changed (logging skipped) ==="
else
    init_logging
    log_msg "START: Target='$TARGET_DIR' | Old='$OLD_CHAR' | New='$NEW_CHAR' | Exts='${ALLOWED_EXTS[*]:-ALL}' | Clean='$CLEAN_CHARS' | Squeeze='$SQUEEZE_CHARS'"
fi

RENAMED_COUNT=0
SKIPPED_COUNT=0
ERROR_COUNT=0
ISSUE_LIST=()

# Using process substitution < <(...) so counters persist in the main shell
while IFS= read -r -d '' filepath; do
    if ! should_process "$filepath"; then
        continue
    fi

    dir=$(dirname -- "$filepath")
    base=$(basename -- "$filepath")
    clean_base="$base"

    if [ "$CLEAN_CHARS" = true ]; then

        # 1. Strip ANSI terminal color/escape sequences (e.g. \033[31m, \033[0m)
        shopt -s extglob
        clean_base="${clean_base//$'\033'\[*([0-9;])m/}"
        shopt -u extglob

        # 2. Strip ASCII control characters (0x00-0x1F including \t, \n, \r) and DEL (0x7F)
        clean_base="${clean_base//[[:cntrl:]]/}"

        # 3. Strip common invisible Unicode troublemakers:
        #    - Non-breaking space (U+00A0) -> replaced with normal space so OLD_CHAR catches it
        #    - Zero-width space/joiners (U+200B, U+200C, U+200D) & Byte Order Mark (U+FEFF) -> stripped
        clean_base="${clean_base//$'\u00A0'/ }"
        clean_base="${clean_base//$'\u200B'/}"
        clean_base="${clean_base//$'\u200C'/}"
        clean_base="${clean_base//$'\u200D'/}"
        clean_base="${clean_base//$'\uFEFF'/}"
    fi

    new_base="${clean_base//"$OLD_CHAR"/"$NEW_CHAR"}"

    if [ "$SQUEEZE_CHARS" = true ] && [ -n "$NEW_CHAR" ]; then
        # 1. Collapse consecutive NEW_CHARs into one
        while [[ "$new_base" == *"$NEW_CHAR$NEW_CHAR"* ]]; do
            new_base="${new_base//"$NEW_CHAR$NEW_CHAR"/"$NEW_CHAR"}"
        done

        # 2. Preserve leading dot first (so hidden files with extensions split properly)
        leading_dot=""
        work_base="$new_base"
        if [[ "$work_base" == .* ]]; then
            leading_dot="."
            work_base="${work_base#.}"
        fi

        # 3. Separate name and extension (for files) so trailing trim doesn't touch extensions
        stem="$work_base"
        suffix=""
        if [ ! -d "$filepath" ] && [[ "$work_base" == *.* ]]; then
            stem="${work_base%.*}"
            suffix=".${work_base##*.}"
        fi

        # 4. Trim leading and trailing NEW_CHARs from the stem
        while [[ "$stem" == "$NEW_CHAR"* ]]; do
            stem="${stem#"$NEW_CHAR"}"
        done
        while [[ "$stem" == *"$NEW_CHAR" ]]; do
            stem="${stem%"$NEW_CHAR"}"
        done

        # Guard against wiping out the entire filename (e.g., "---.jpg" or ".---")
        if [ -n "$stem" ]; then
            new_base="${leading_dot}${stem}${suffix}"
        fi
    fi

    if [ "$base" != "$new_base" ]; then
        target_path="$dir/$new_base"

        if [ "$DRY_RUN" = true ]; then
            echo "[PREVIEW] '$filepath'  -->  '$target_path'"
            ((RENAMED_COUNT++))
        else
            # Check collision explicitly so we know WHY it wasn't renamed
            if [ -e "$target_path" ]; then
                ((SKIPPED_COUNT++))
                reason="Collision (target exists): '$filepath' -> '$new_base'"
                ISSUE_LIST+=("$reason")
                echo "[SKIPPED] $reason" >&2
                log_msg "SKIPPED: $reason"
            else
                err_msg=""
                if err_msg=$(mv -- "$filepath" "$target_path" 2>&1); then
                    ((RENAMED_COUNT++))
                    echo "'$filepath' -> '$target_path'"
                    safe_old="${filepath//\\/\\\\}"
                    safe_old="${safe_old//$'\n'/\\n}"
                    safe_old="${safe_old//$'\r'/\\r}"
                    safe_new="${target_path//\\/\\\\}"
                    safe_new="${safe_new//$'\n'/\\n}"
                    safe_new="${safe_new//$'\r'/\\r}"
                    log_msg "RENAMED: '$safe_old' -> '$safe_new'"
                else
                    ((ERROR_COUNT++))
                    reason="Permission/IO error on '$filepath': $err_msg"
                    ISSUE_LIST+=("$reason")
                    echo "[ERROR] $reason" >&2
                    log_msg "ERROR: $reason"
                fi
            fi
        fi
    fi
done < <(find "$TARGET_DIR" -depth -print0)

#==============================================================================
# SUMMARY & DESKTOP NOTIFICATION
#==============================================================================
TOTAL_ISSUES=$((SKIPPED_COUNT + ERROR_COUNT))
if [ "$DRY_RUN" = true ]; then
    echo "=== DRY RUN SUMMARY: $RENAMED_COUNT item(s) would be renamed ==="
    else
    log_msg "END: Renamed=$RENAMED_COUNT | Skipped=$SKIPPED_COUNT | Errors=$ERROR_COUNT"
    prune_log
    echo "Done! Renamed: $RENAMED_COUNT | Skipped (collisions): $SKIPPED_COUNT | Errors: $ERROR_COUNT"
        if [ "$TOTAL_ISSUES" -gt 0 ]; then
        # Show up to 3 specific reasons directly in the desktop popup
        PREVIEW_ISSUES=$(printf '%s\n' "${ISSUE_LIST[@]:0:3}")
        [ "$TOTAL_ISSUES" -gt 3 ] && PREVIEW_ISSUES+=$'\n...and more (check log)'
        send_notification "Replace Chars: Completed with Issues" "Renamed: $RENAMED_COUNT | Skipped: $SKIPPED_COUNT | Errors: $ERROR_COUNT\n\n$PREVIEW_ISSUES\n\nLog: $LOG_FILE" "critical"
        else
        send_notification "Replace Chars: Success" "Renamed $RENAMED_COUNT item(s) in '$(basename -- "$TARGET_DIR")'." "normal"
        fi
fi

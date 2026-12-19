#!/usr/bin/env bash

# Usage: ./replace_chars.sh <target_folder> [old_char] [new_char]
TARGET_DIR="${1%/}" # Strips trailing slash if provided
OLD_CHAR="${2:- }"  # Defaults to a space if not provided
NEW_CHAR="${3:--}"  # Defaults to a hyphen if not provided

if [ -z "$TARGET_DIR" ] || [ ! -e "$TARGET_DIR" ]; then
    echo "Error: Please provide a valid folder path."
    echo "Usage: $0 <folder_path> [old_char] [new_char]"
    exit 1
fi

# -depth ensures files inside folders are renamed before the folders themselves
find "$TARGET_DIR" -depth -print0 | while IFS= read -r -d '' filepath; do
    dir=$(dirname "$filepath")
    base=$(basename "$filepath")

    # Replace all instances of OLD_CHAR with NEW_CHAR in the filename only
    new_base="${base//"$OLD_CHAR"/"$NEW_CHAR"}"

    if [ "$base" != "$new_base" ]; then
        # -n prevents overwriting an existing file if a name collision happens
        mv -vn -- "$filepath" "$dir/$new_base"
    fi
done

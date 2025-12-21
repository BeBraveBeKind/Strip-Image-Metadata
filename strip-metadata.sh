#!/bin/bash
# Strip all metadata from PNG files
# Usage: Installed as macOS Quick Action via Automator
# Unlocks files and removes ALL metadata (EXIF, XMP, IPTC)

for f in "$@"
do
    if [ -d "$f" ]; then
        # It's a folder - process all PNGs inside recursively
        find "$f" -name "*.png" -type f | while read img; do
            chflags nouchg "$img"  # Unlock file
            /opt/homebrew/bin/exiftool -all= -overwrite_original "$img"
        done
    else
        # It's a file - process if PNG
        if [[ "$f" == *.png ]]; then
            chflags nouchg "$f"  # Unlock file
            /opt/homebrew/bin/exiftool -all= -overwrite_original "$f"
        fi
    fi
done

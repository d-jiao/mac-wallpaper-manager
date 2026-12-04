#!/usr/bin/env bash
# Temporary CI helper: full Swift signatures of the wallpaper settings API that Apple's Skip control uses.
set -uo pipefail
FW=/System/Library/PrivateFrameworks
for name in Wallpaper WallpaperTypes; do
  echo "### $name"
  dyld_info -exports "$FW/$name.framework/Versions/A/$name" 2>&1 | awk '{print $NF}' > "/tmp/$name.exports"
  echo "install name: $(dyld_info -platform "$FW/$name.framework/Versions/A/$name" 2>&1 | head -5 | tr '\n' ' ')"
  # mangled <TAB> demangled, for the settings manager and anything about skipping or display spaces
  while read -r sym; do
    printf '%s\t%s\n' "$sym" "$(echo "$sym" | xcrun swift-demangle)"
  done < "/tmp/$name.exports" | grep -E 'SettingsManager|[Ss]kip|DisplaySpace|WallpaperUserSettings' | grep -v -E 'Tq|Mn$|MF$|Mp$|Tz$' | sort -t$'\t' -k2 | head -400
done
echo "### SDK private frameworks mentioning wallpaper"
ls "$(xcrun --show-sdk-path)/System/Library/PrivateFrameworks" 2>&1 | grep -i wallpaper || echo none
echo "### dyld_info -platform / -dependents"
dyld_info -platform -dependents "$FW/Wallpaper.framework/Versions/A/Wallpaper" 2>&1 | head -40

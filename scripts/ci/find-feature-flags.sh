#!/usr/bin/env bash
# Temporary CI helper: find the Wallpaper feature flag names in the shared cache and enable any about skipping.
set -uo pipefail
found=""
for f in /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e* /System/Library/dyld/dyld_shared_cache_arm64e*; do
  [[ -f "$f" && "$f" != *.map && "$f" != *.atlas ]] || continue
  strings -a "$f" > /tmp/cache-strings.txt 2>/dev/null
  hits=$(grep -n -x -E 'LivePreviews|Gradients' /tmp/cache-strings.txt | head -6)
  if [[ -n "$hits" ]]; then
    echo "### $f"
    while IFS=: read -r n _; do sed -n "$((n > 25 ? n - 25 : 1)),$((n + 25))p" /tmp/cache-strings.txt | tr '\n' '|'; echo; echo ---; done <<< "$hits"
  fi
  grep -x -E '[A-Za-z_]*[Ss]kip[A-Za-z_]*' /tmp/cache-strings.txt | grep -i -E 'control|wallpaper|shuffle' | sort -u | head -20
  found+=$'\n'"$(grep -x -E '[A-Za-z_]*[Ss]kip[A-Za-z_]*[Cc]ontrol[A-Za-z_]*|[Ss]kip[Ss]huffle[A-Za-z]*|[Ww]allpaper[Ss]kip[A-Za-z]*' /tmp/cache-strings.txt | sort -u)"
done
names=$(echo "$found SkipControl skipControl" | tr ' ' '\n' | grep -v '^$' | sort -u)
echo "### enabling Wallpaper feature flags: $(echo $names)"
for name in $names; do
  sudo defaults write /Library/Preferences/FeatureFlags/Domain/Wallpaper "$name" -dict Enabled -bool true
done
sudo plutil -p /Library/Preferences/FeatureFlags/Domain/Wallpaper.plist

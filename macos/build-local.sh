#!/bin/bash
set -euo pipefail

# Local preview builder. Optional --runtime must point to a relocatable Python
# distribution prepared separately; it is never downloaded by this script.
project_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
version="$(cat "$project_dir/VERSION")"
if ! [[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "VERSION must use the MAJOR.MINOR.PATCH format." >&2
  exit 1
fi
output_dir="$project_dir/macos/build"
runtime_dir=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output_dir="$2"; shift 2 ;;
    --runtime) runtime_dir="$2"; shift 2 ;;
    *) echo "Usage: $0 [--output DIRECTORY] [--runtime PYTHON_DIRECTORY]" >&2; exit 2 ;;
  esac
done

umask 077
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd -P)"
app="$output_dir/小驴想下班.app"
if [ -e "$app" ] || [ -L "$app" ]; then
  echo "Output already exists; choose an empty --output directory." >&2
  exit 1
fi
if [ -n "$runtime_dir" ] && [ ! -x "$runtime_dir/bin/python3" ]; then
  echo "Runtime must contain an executable bin/python3." >&2
  exit 1
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/backend/static"
for language in en zh-Hans; do
  mkdir -p "$app/Contents/Resources/$language.lproj"
  cp "$project_dir/macos/Resources/$language.lproj/InfoPlist.strings" "$app/Contents/Resources/$language.lproj/"
done
backend="$app/Contents/Resources/backend"
for file in LICENSE VERSION app.py data_directory.py launcher.py \
  backend/__init__.py backend/__main__.py backend/paths.py backend/application.py backend/http.py \
  backend/appearance.py backend/autostart.py backend/browser_auth.py backend/launcher.py \
  backend/domain/__init__.py backend/domain/core.py backend/domain/holidays.py \
  backend/storage/__init__.py backend/storage/binary_backup.py backend/storage/data_directory.py \
  backend/storage/exporting.py backend/storage/instance.py backend/storage/legacy_compat.py \
  backend/storage/store.py backend/storage/timezone_detect.py \
  backend/tracking/__init__.py backend/tracking/collector.py backend/tracking/power.py \
  backend/tracking/screen_alerts.py backend/tracking/screen_monitor.py backend/tracking/vpn.py; do
  mkdir -p "$(dirname "$backend/$file")"
  cp "$project_dir/$file" "$backend/$file"
done
for file in app.js appearance.js dashboard-translations.js draft-undo.js history-calendar-core.js history-calendar.js i18n.js index.html logs.html logs.js manual.css manual.js style.css theme.js timeline.css; do
  cp "$project_dir/static/$file" "$backend/static/$file"
done
copy_theme() {
  local theme="$1" file
  shift
  mkdir -p "$backend/static/appearance/$theme"
  for file in theme.json idle.png work.gif rest.gif sleep.gif pack.png docked.png ready.gif tired.gif spent.gif "$@"; do
    cp "$project_dir/static/appearance/$theme/$file" "$backend/static/appearance/$theme/$file"
  done
}
mkdir -p "$backend/static/appearance/donkey"
for file in ready.gif tired.gif spent.gif; do
  cp "$project_dir/static/appearance/donkey/$file" "$backend/static/appearance/donkey/$file"
done
copy_theme cat notes.gif clock.gif stretch.gif
copy_theme rain-cafe notes.gif window.gif sip.gif stretch.gif
for theme in jungle-monkey sky-pup aurora-penguin; do
  copy_theme "$theme" inbox.gif clock.gif music.gif sip.gif
done
if [ -n "$runtime_dir" ]; then
  /usr/bin/ditto "$runtime_dir" "$app/Contents/Resources/runtime"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HourlyRate</string>
<key>CFBundleIdentifier</key><string>org.hourlyrate.local.preview</string>
<key>CFBundleName</key><string>小驴想下班</string>
<key>CFBundleDisplayName</key><string>小驴想下班</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
cache_dir="${TMPDIR:-/tmp}/hourly-rate-swift-cache"
mkdir -p "$cache_dir"
/usr/bin/swiftc -target "$(uname -m)-apple-macos13.0" -module-cache-path "$cache_dir" \
  "$project_dir/macos/Sources/AppInstanceLock.swift" \
  "$project_dir/macos/Sources/ServiceBridge.swift" \
  "$project_dir/macos/Sources/ServiceLauncher.swift" \
  "$project_dir/macos/Sources/FloatingPet.swift" \
  "$project_dir/macos/Sources/main.swift" \
  -o "$app/Contents/MacOS/HourlyRate"
printf '%s\n' "Built local preview: $app"

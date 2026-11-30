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
for file in VERSION app.py autostart.py binary_backup.py browser_auth.py core.py data_directory.py exporting.py holidays.py instance.py launcher.py legacy_compat.py power.py screen_alerts.py screen_monitor.py store.py timezone_detect.py vpn.py; do
  cp "$project_dir/$file" "$backend/$file"
done
for file in app.js dashboard-translations.js draft-undo.js history-calendar-core.js history-calendar.js i18n.js index.html logs.html logs.js manual.css manual.js style.css theme.js timeline.css; do
  cp "$project_dir/static/$file" "$backend/static/$file"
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

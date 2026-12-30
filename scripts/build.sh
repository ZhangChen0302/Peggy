#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Use the same identity across local updates so macOS can match existing privacy grants.
destination="${PEGGY_OUTPUT_APP:-$PWD/.build/Peggy.app}"
smoke=false
universal=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --smoke-test)
            smoke=true
            shift
            break
            ;;
        --universal)
            universal=true
            shift
            ;;
        *)
            break
            ;;
    esac
done

if [[ "${PEGGY_UNIVERSAL:-0}" == "1" ]]; then
    universal=true
fi

default_version="0.1.0"
if [[ -f VERSION ]]; then
    default_version="$(tr -d '[:space:]' < VERSION)"
fi
app_version="${PEGGY_VERSION:-$default_version}"
app_version="${app_version#v}"
# CFBundleShortVersionString should be numeric dot-separated (strip pre-release suffix if any).
short_version="${app_version%%-*}"
build_number="${PEGGY_BUILD:-1}"
bundle_id="${PEGGY_BUNDLE_ID:-io.github.zhangchen0302.peggy}"
# Preserve the original development app's preferences and Keychain service
# only on in-place rebuilds. Fresh installs and staged DMGs use the public ID.
if [[ -z "${PEGGY_BUNDLE_ID:-}" && -f "$destination/Contents/Info.plist" ]]; then
    previous_id="$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$previous_id" == local.peggy.desktop ]]; then
        bundle_id="$previous_id"
    fi
fi

identity="${PEGGY_SIGN_IDENTITY:-}"
if "$smoke"; then
    identity=-
elif [[ -z "$identity" ]]; then
    identities=$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development:/ {print $2}' || true)
    if [[ -n "$identities" && "$identities" != *$'\n'* ]]; then
        identity="$identities"
    elif [[ -n "$identities" ]]; then
        echo "检测到多个开发证书，请通过 PEGGY_SIGN_IDENTITY 指定本地签名身份。" >&2
        exit 1
    elif [[ -d "$destination" ]] && codesign -dv "$destination" 2>&1 | grep -q '^Authority='; then
        echo "原开发签名不可用，已保留旧版本。请检查钥匙串。" >&2
        exit 1
    else
        echo "未找到开发证书，临时签名在重新构建后可能需要重新授权。" >&2
        identity=-
    fi
fi

build_args=(-c release)
if "$universal"; then
    build_args+=(--arch arm64 --arch x86_64)
fi

swift build "${build_args[@]}"
bin_path="$(swift build "${build_args[@]}" --show-bin-path)"

mkdir -p "$(dirname "$destination")"
stage=$(mktemp -d "$PWD/.build/sign.XXXXXX")
trap 'rm -rf "$stage"' EXIT

app="$stage/Peggy.app"
if "$smoke"; then app="$stage/PeggyCheck.app"; fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swift scripts/AppIcon.swift "$stage/Peggy.iconset"
iconutil -c icns "$stage/Peggy.iconset" -o "$app/Contents/Resources/Peggy.icns"
cp "$bin_path/Peggy" "$app/Contents/MacOS/Peggy"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${bundle_id}</string>
<key>CFBundleName</key><string>Peggy</string>
<key>CFBundleDisplayName</key><string>Peggy</string>
<key>CFBundleIconFile</key><string>Peggy.icns</string>
<key>CFBundleExecutable</key><string>Peggy</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${short_version}</string>
<key>PeggyVersion</key><string>${app_version}</string>
<key>CFBundleVersion</key><string>${build_number}</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>CFBundleAllowMixedLocalizations</key><true/>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST

if "$smoke"; then
    plutil -replace CFBundleIdentifier -string local.peggy.smoke.runner "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string PeggyCheck "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string PeggyCheck "$app/Contents/Info.plist"
fi

sign_args=(--force --sign "$identity")
if [[ "$identity" == "-" ]]; then
    sign_args+=(--timestamp=none)
elif [[ "${PEGGY_HARDENED_RUNTIME:-0}" == "1" ]]; then
    sign_args+=(--options runtime --timestamp)
else
    sign_args+=(--timestamp=none)
fi

codesign "${sign_args[@]}" "$app"
codesign --verify --strict "$app"

if "$smoke"; then
    if [[ $# -eq 0 ]]; then
        "$app/Contents/MacOS/Peggy" --smoke-test --render-only
    fi
    "$app/Contents/MacOS/Peggy" --smoke-test "$@"
    exit 0
fi

if [[ -d "$destination" ]]; then mv "$destination" "$stage/previous.app"; fi
if ! mv "$app" "$destination"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
    exit 1
fi
echo "$destination"

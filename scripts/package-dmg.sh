#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

default_version="0.1.0"
if [[ -f VERSION ]]; then
    default_version="$(tr -d '[:space:]' < VERSION)"
fi

version="${PEGGY_VERSION:-$default_version}"
version="${version#v}"
universal="${PEGGY_UNIVERSAL:-0}"
arch_label="$(uname -m)"
if [[ "$universal" == "1" ]]; then
    arch_label="universal"
fi

out_dir="${PEGGY_DIST_DIR:-$PWD/.build/dist}"
mkdir -p "$out_dir"

stage="$(mktemp -d "$PWD/.build/dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

build_flags=()
if [[ "$universal" == "1" ]]; then
    build_flags+=(--universal)
fi

PEGGY_VERSION="$version" PEGGY_OUTPUT_APP="$stage/Peggy.app" ./scripts/build.sh "${build_flags[@]}"

dmg_name="Peggy-${version}-${arch_label}.dmg"
dmg_path="${out_dir}/${dmg_name}"
sha_path="${dmg_path}.sha256"

ln -s /Applications "$stage/Applications"

rm -f "$dmg_path" "$sha_path"

created=false
for attempt in 1 2 3; do
    if hdiutil create \
        -volname "Peggy ${version}" \
        -srcfolder "$stage" \
        -ov \
        -format UDZO \
        "$dmg_path"; then
        created=true
        break
    fi
    echo "hdiutil create attempt ${attempt} failed, retrying..." >&2
    sleep 2
done

if ! "$created"; then
    echo "Failed to create DMG after 3 attempts." >&2
    exit 1
fi

if [[ -n "${PEGGY_SIGN_IDENTITY:-}" && "${PEGGY_SIGN_IDENTITY}" != "-" && "${PEGGY_HARDENED_RUNTIME:-0}" == "1" ]]; then
    codesign --force --timestamp --sign "$PEGGY_SIGN_IDENTITY" "$dmg_path"
fi

(cd "$out_dir" && shasum -a 256 "$dmg_name" > "$(basename "$sha_path")")

echo "Created: $dmg_path"
echo "Checksum: $sha_path"

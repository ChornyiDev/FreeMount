#!/bin/zsh
# Fetch official, checksum-pinned macOS binaries; no source patch or Go toolchain.
set -euo pipefail
project_dir="${PROJECT_DIR:-${0:A:h:h}}"
version="1.76.0"
cache_dir="$project_dir/.build/rclone-artifacts/v${version}"
mkdir -p "$cache_dir"
for runtime_arch in arm64 amd64; do
    case "$runtime_arch" in
        arm64) expected_sha="e72dc90b70f4947a7b72b61bde4a4fbba5777b2874fb448951ffdde67ebd0ab7" ;;
        amd64) expected_sha="4f5835733d52b818340f97b1fc0348a70461534d123363a183ca2b660219595a" ;;
    esac
    archive="$cache_dir/rclone-v${version}-osx-${runtime_arch}.zip"
    if [[ ! -f "$archive" ]]; then
        curl --fail --location --silent --show-error --max-time 180 \
            "https://downloads.rclone.org/v${version}/rclone-v${version}-osx-${runtime_arch}.zip" -o "$archive.tmp"
        mv "$archive.tmp" "$archive"
    fi
    [[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "$expected_sha" ]] || { print -u2 'Official rclone checksum mismatch'; exit 1; }
    unpack_dir="$cache_dir/unpacked-${runtime_arch}"
    unzip -oq "$archive" -d "$unpack_dir"
    install -m 0755 "$unpack_dir/rclone-v${version}-osx-${runtime_arch}/rclone" "$cache_dir/rclone-${runtime_arch}"
done
print "$cache_dir"

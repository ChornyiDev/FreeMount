# Scripts Context

## Purpose
Download, embed and optionally install official rclone binaries.

## Architecture
`download-rclone-runtime.sh` verifies repository-pinned SHA-256 checksums for the
official v1.76.0 darwin arm64/amd64 archives and caches extracted binaries.
`package-rclone-runtime.sh` embeds both binaries and the upstream MIT notice, then
signs helpers with the Xcode identity. `install-rclone-runtime.sh` atomically
installs the host architecture binary with ad-hoc development signing.
`install-from-source.sh` builds the full app with the user's personal team and
installs /Applications/FreeMount.app (the supported distribution path; see
docs/install-from-source.md). `renew-app.sh` is the unattended entry point: it
checks the installed profile expiry, reuses the same installer when renewal is
due, verifies the result and prunes its logs. `schedule-renewal.sh` manages the
user LaunchAgent (`com.freemount.renew`, daily 03:00) that calls it.

## Current State
Version v1.76.0; no custom patches, source compilation or Go bootstrap.
Automatic selection uses bundled or managed binaries rather than arbitrary PATH
executables. Explicit user-configured paths remain supported.
Personal-team profiles expire seven days after signing; renewal keeps the
installed app usable without a paid Apple Developer account.

## Dependencies
zsh, curl, shasum, unzip, install and codesign. Initial downloads require network.

## Known Issues
Managed installation does not replace a running app's embedded helper. Release
signing/notarization and live Finder checks remain separate verification.

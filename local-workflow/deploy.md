---
description: macOS App Release and Packaging
---

# Workflow: macOS Release & Distribution (/deploy)

**Trigger:** User command `/deploy` or `/release`.
**Goal:** Build, sign, notarize, and package FreeMount for open-source distribution.

## Phase 1: Pre-Release Quality Checks (Mandatory)
1.  **Compiler Verification:** Run `swift build -c release` without warnings/errors.
2.  **Test Suite:** Run `swift test` to confirm all unit and integration tests pass.
3.  **Version Bump:** Ensure `CFBundleShortVersionString` and `CFBundleVersion` are updated according to Semantic Versioning.

## Phase 2: Build & Packaging
1.  **Universal Binary:** Build for both `arm64` (Apple Silicon) and `x86_64` (Intel).
2.  **Code Signing & Hardened Runtime:** Sign the app bundle with Developer ID (or ad-hoc for local/test releases) with required entitlements.
3.  **Notarization:** Submit to Apple Notary Service via `xcrun notarytool` (if developer credentials are provided in `user_tasks.md`).
4.  **DMG Creation:** Generate release DMG installer using `create-dmg` or `hdiutil`.

## Phase 3: Distribution & Sparkle Update
1.  Generate Sparkle signature with `generate_appcast`.
2.  Update `appcast.xml` for auto-updates.
3.  Draft GitHub Release with release notes and DMG asset.

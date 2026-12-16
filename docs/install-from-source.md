# Install FreeMount from source

FreeMount is free and MIT licensed, but there is no public download: Apple
only allows apps with App Groups, shared Keychain groups and a File Provider
extension to run when they are signed with a developer identity, and the
project has no paid Apple Developer account. You provide that identity
yourself with a **free Apple ID** in Xcode.

## One command

Install [Xcode](https://apps.apple.com/app/xcode/id497799835) (full app, not
just Command Line Tools), open it once and sign in with your Apple ID
(Xcode → Settings → Accounts), then:

```bash
git clone https://github.com/ChornyiDev/FreeMount.git
cd FreeMount
./scripts/install-from-source.sh
```

The installer detects your personal Team ID, configures the project, builds a
Release, signs it with your own Apple Development identity and installs
`/Applications/FreeMount.app`. Re-run the same command after `git pull` to
update.

## What the installer does manually

If you prefer to control each step:

```bash
cp Configs/Secrets.xcconfig.example Configs/Secrets.xcconfig
# put your Team ID into DEVELOPMENT_TEAM (Xcode → Settings → Accounts shows it)
brew install xcodegen
xcodegen generate
xcodebuild -project FreeMount.xcodeproj -scheme FreeMount \
  -configuration Release -destination 'platform=macOS' \
  -allowProvisioningUpdates build
# drag the built FM.app from DerivedData's Release folder to /Applications
```

## Google Drive / Google Cloud Storage sign-in

The repository ships default Google OAuth *desktop client* credentials.
Desktop client credentials are public by design; your tokens still go only to
your Keychain. Because the shared client is not verified by Google, the
consent screen may show an "unverified app" warning — it is expected and you
can proceed. To skip the warning (or for your own quota), create a free
"Desktop app" OAuth client in Google Cloud Console and replace the values in
`Configs/Secrets.xcconfig`. SFTP, WebDAV, SMB and FTP/FTPS need no OAuth at
all.

## Keeping the 7-day signature fresh

A personal-team provisioning profile expires seven days after signing. The app
and its File Provider extension are signed with that profile, so once it lapses
macOS can refuse to launch the app, load the extension or accept the installed
bundle. Re-sign before that happens:

```bash
./scripts/renew-app.sh --force   # rebuild and reinstall right now
./scripts/schedule-renewal.sh    # install a daily 03:00 renewal check
./scripts/schedule-renewal.sh status
./scripts/schedule-renewal.sh uninstall
```

The launchd job installed by `schedule-renewal.sh` runs `renew-app.sh` every
night at 03:00 local time. The script rebuilds only when the installed profile
is within two days of expiry or is already invalid, so it renews roughly every
five days and retries the following night after a missed or failed run. A run
reuses the Release build cache in `build/install-dd`, quits the running app,
replaces `/Applications/FreeMount.app` and therefore removes the previous
build, verifies the new signature and profile, relaunches the app and keeps the
last eight logs in `build/renewal/`. Failures raise a macOS notification.

The job needs the Mac logged in and awake at 03:00 (launchd runs a missed
calendar job after wake), Xcode still signed in to your Apple ID, and the
repository at the path used when the job was installed. It does not run
`git pull`: update the source deliberately with `git pull` and
`./scripts/install-from-source.sh`, or run `renew-app.sh --force` when you want
a rebuild without changing code.

## Limitations of this distribution track

- You are the builder: no notarized downloads, no auto-updates; updating is
  `git pull` + re-run the script.
- Each user needs their own Apple ID with Xcode; work Macs with locked-down
  Xcode policies may not allow personal team signing.
- The real product decision to change this is a paid Apple Developer ID plus
  notarization; the release pipeline for that already exists in
  `.github/workflows/release.yml`.

#!/bin/zsh
# Manage the launchd job that keeps FreeMount's free-signing profile fresh.
#
#   ./scripts/schedule-renewal.sh            # install (or refresh) the job
#   ./scripts/schedule-renewal.sh status     # job state and profile expiry
#   ./scripts/schedule-renewal.sh uninstall  # remove the job
#
# launchd runs the check daily at 03:00 (local time). scripts/renew-app.sh
# rebuilds only when the installed profile has less than two days left, so the
# effective cadence is about every five days and a missed night retries the
# next night. The Mac must be awake or wake up later for launchd to run it.

set -euo pipefail
label="com.freemount.renew"
project_dir="${0:A:h:h}"
plist="$HOME/Library/LaunchAgents/$label.plist"
log_dir="$HOME/Library/Logs/FreeMount"
uid="$(id -u)"
app="/Applications/FreeMount.app"

usage() {
    print "Usage: $0 [install|status|uninstall]"
}

case "${1:-install}" in
    install)
        if [[ ! "$project_dir" =~ '^[A-Za-z0-9/._-]+$' ]]; then
            print -u2 "Repository path contains characters that are unsafe in a launchd plist: $project_dir"
            exit 1
        fi
        mkdir -p "$HOME/Library/LaunchAgents" "$log_dir"
        cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/zsh</string>
        <string>-lc</string>
        <string>exec "$project_dir/scripts/renew-app.sh"</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>3</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Background</string>
    <key>StandardErrorPath</key>
    <string>$log_dir/renew-launchd.log</string>
</dict>
</plist>
PLIST
        /usr/bin/plutil -lint "$plist" >/dev/null || {
            print -u2 "Generated plist is invalid: $plist"
            exit 1
        }
        launchctl bootout "gui/$uid/$label" 2>/dev/null || true
        launchctl bootstrap "gui/$uid" "$plist"
        print "Installed $plist"
        print "Daily 03:00 check; renews when fewer than two days of signature remain."
        print "Run one now: $project_dir/scripts/renew-app.sh --force"
        ;;
    uninstall)
        launchctl bootout "gui/$uid/$label" 2>/dev/null || true
        rm -f "$plist"
        print "Removed the $label launchd job."
        ;;
    status)
        if [[ ! -f "$plist" ]]; then
            print "Not installed. Run: $0 install"
            exit 1
        fi
        launchctl print "gui/$uid/$label" 2>/dev/null |
            awk -F' = ' '
                /^[[:space:]]*(path|program|state|pid|runs|last exit code) = / {
                    key = $1
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
                    if (key == "state" && seen_state++) next
                    sub(/^[[:space:]]+/, "")
                    print
                }' ||
            print "Job plist exists but is not loaded; run: $0 install"
        if [[ -f "$app/Contents/embedded.provisionprofile" ]]; then
            expiry="$(security cms -D -i "$app/Contents/embedded.provisionprofile" 2>/dev/null |
                plutil -extract ExpirationDate raw -o - - 2>/dev/null || true)"
            [[ -n "$expiry" ]] && print "Installed profile expires: $expiry"
        else
            print "No installed profile found at $app."
        fi
        ;;
    *)
        usage
        exit 2
        ;;
esac

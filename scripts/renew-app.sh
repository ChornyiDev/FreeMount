#!/bin/zsh
# Renew the free Apple ID signature of the installed /Applications/FreeMount.app.
#
# Personal-team provisioning profiles expire 7 days after signing, so a build
# that is not rebuilt stops passing Gatekeeper/plug-in checks. This script is
# the unattended entry point used by the launchd job installed by
# scripts/schedule-renewal.sh. It rebuilds only when the installed profile is
# within two days of expiry (or is already invalid), verifies the fresh
# signature and prunes old renewal logs.
#
#   ./scripts/renew-app.sh [--force]
#
# Exit code 1 on failure; a macOS notification reports failures.

set -euo pipefail
cd "${0:A:h:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

app="/Applications/FreeMount.app"
profile="$app/Contents/embedded.provisionprofile"
log_dir="build/renewal"
retain_logs=8
min_remaining=$(( 2 * 24 * 60 * 60 ))
min_fresh=$(( 5 * 24 * 60 * 60 ))

force=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --force) force=1; shift ;;
        *) print -u2 "Unknown option: $1"; exit 2 ;;
    esac
done

mkdir -p "$log_dir"
lock_dir="$log_dir/.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
    holder="$(cat "$lock_dir/pid" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && kill -0 "$holder" 2>/dev/null; then
        print "Another renewal is already running (pid $holder); skipping."
        exit 0
    fi
    rm -rf "$lock_dir"
    mkdir "$lock_dir"
fi
print $$ > "$lock_dir/pid"
trap 'rm -rf "$lock_dir"' EXIT INT TERM

log="$log_dir/renewal-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$log") 2>&1

notify() {
    /usr/bin/osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null 2>&1 || true
}

fail() {
    print -u2 "Renewal failed: $1"
    print -u2 "Log: $PWD/$log"
    notify "FreeMount renewal failed" "$1"
    exit 1
}

profile_expiry_epoch() {
    local file="$1" expiry
    [[ -f "$file" ]] || return 1
    expiry="$(security cms -D -i "$file" 2>/dev/null |
        plutil -extract ExpirationDate raw -o - - 2>/dev/null)" || return 1
    date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$expiry" +%s 2>/dev/null
}

prune_logs() {
    local -a logs
    logs=( "$log_dir"/renewal-*.log(NOm) )
    (( ${#logs} > retain_logs )) || return 0
    rm -f -- "${logs[@]:$retain_logs}"
}

print "== $(date '+%Y-%m-%d %H:%M:%S %Z') renewal check (pid $$)"

now="$(date +%s)"
needs_renewal=1

if codesign --verify --deep --strict "$app" >/dev/null 2>&1 &&
    expiry_epoch="$(profile_expiry_epoch "$profile")"; then
    remaining=$(( expiry_epoch - now ))
    if (( remaining > min_remaining )); then
        needs_renewal=0
    fi
    print "Installed profile: $(date -r "$expiry_epoch" -u '+%Y-%m-%d %H:%M UTC'), $(date -r "$expiry_epoch" '+%Y-%m-%d %H:%M %Z') local."
    print "Remaining: $(( remaining / 86400 ))d $(( (remaining % 86400) / 3600 ))h."
else
    print "Installed app is missing, invalid, or has no readable profile."
fi

if (( force == 0 && needs_renewal == 0 )); then
    print "Signature is still valid for more than two days; nothing to do."
    prune_logs
    exit 0
fi

print "Rebuilding and reinstalling with a fresh personal-team signature…"
if ! ./scripts/install-from-source.sh; then
    if [[ -f /tmp/freemount-install-build.log ]]; then
        print -u2 "Last build log lines:"
        tail -n 25 /tmp/freemount-install-build.log >&2
        if grep -q "No Accounts" /tmp/freemount-install-build.log; then
            print -u2 "Xcode has no signed-in Apple ID, so it cannot create a profile."
            print -u2 "Open Xcode → Settings → Accounts, sign in, then run this script again."
        fi
    fi
    fail "the build or install step did not complete"
fi

codesign --verify --deep --strict "$app" >/dev/null 2>&1 ||
    fail "the installed bundle did not pass signature verification"

expiry_epoch="$(profile_expiry_epoch "$profile")" ||
    fail "the installed bundle has no readable provisioning profile"
remaining=$(( expiry_epoch - now ))
(( remaining >= min_fresh )) ||
    fail "the new profile expires in $(( remaining / 3600 ))h, which is too soon"

print "Renewed: profile valid until $(date -r "$expiry_epoch" -u '+%Y-%m-%d %H:%M UTC')."
print "Installed: $app"
prune_logs

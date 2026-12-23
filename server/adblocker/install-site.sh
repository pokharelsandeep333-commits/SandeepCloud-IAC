#!/bin/bash
# Put the setup page on the Ad-Blocker. Run as root from a checkout of this repo; safe to re-run.
# restore.sh runs it on a rebuild. After a change to site/ or ios/, run it by hand.
set -euo pipefail
umask 022
here="$(cd "$(dirname "$0")" && pwd)"
site=/var/www/adblocker

install -d -m 0755 "$site" "$site/fonts" /usr/local/share/adblocker
install -m 0644 "$here"/site/*.* "$site/"
install -m 0644 "$here"/site/fonts/* "$site/fonts/"
install -m 0644 "$here/ios/adblocker-dns.mobileconfig" /usr/local/share/adblocker/
install -m 0755 "$here/sign-profile.sh" /usr/local/sbin/adblocker-sign-profile
/usr/local/sbin/adblocker-sign-profile
echo "setup page installed in $site"

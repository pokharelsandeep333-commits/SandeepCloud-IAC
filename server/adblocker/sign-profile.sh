#!/bin/sh
# Sign the Apple profile with the certificate of dns., so iPhones and Macs show who it is from, and
# put it on the setup page. install-site.sh installs this as /usr/local/sbin/adblocker-sign-profile;
# certbot's hook runs it after each renewal. Installed profiles keep working when a signature expires.
set -eu
live="${LIVE:-/etc/letsencrypt/live/dns.sandeeppokharel.com.np}"
plain="${PLAIN:-/usr/local/share/adblocker/adblocker-dns.mobileconfig}"
site="${SITE:-/var/www/adblocker}"

tmp="$(mktemp "$site/.profile.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
openssl cms -sign -binary -nodetach -outform DER -md sha256 -in "$plain" -out "$tmp" \
  -signer "$live/cert.pem" -inkey "$live/privkey.pem" -certfile "$live/chain.pem"
# Only publish what reads back as the same file
openssl cms -verify -noverify -binary -inform DER -in "$tmp" 2>/dev/null | cmp -s - "$plain"
chmod 0644 "$tmp"
mv "$tmp" "$site/adblocker-dns.mobileconfig"

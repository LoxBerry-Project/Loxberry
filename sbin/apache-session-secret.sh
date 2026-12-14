#!/bin/sh
# Prints the passphrase that encrypts the session cookie of the web interface
# login (system/apache2/conf-available/loxberry-formlogin.conf). Apache calls
# this when it loads its configuration. The passphrase is unique per LoxBerry
# and created on first use.
#
# Usage: apache-session-secret.sh <lbhomedir>

LBHOME="${1:-${LBHOMEDIR:-/opt/loxberry}}"
KEYFILE="$LBHOME/config/system/apache-session.key"

if [ ! -s "$KEYFILE" ]; then
	umask 077
	TMPFILE="$KEYFILE.$$"
	head -c 48 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$TMPFILE" && mv -f "$TMPFILE" "$KEYFILE"
fi

if [ ! -s "$KEYFILE" ]; then
	echo "apache-session-secret.sh: cannot create $KEYFILE" >&2
	exit 1
fi

cat "$KEYFILE"

#!/bin/sh
# Prints the passphrase that encrypts the session cookie of the web interface
# login (system/apache2/conf-available/loxberry-formlogin.conf). Apache calls
# this when it loads its configuration. The passphrase is unique per LoxBerry
# and created on first use.
#
# Apache does not start without a passphrase, so this always prints one.
#
# The key file travels with config/system: a cloned SD card image or a restored
# backup has the same passphrase as its source, so a session cookie of one
# device is accepted by the other (for users whose password is the same there).
# Delete the key file and restart Apache to get a new passphrase.
#
# Usage: apache-session-secret.sh <lbhomedir>

LBHOME="${1:-${LBHOMEDIR:-/opt/loxberry}}"
KEYFILE="$LBHOME/config/system/apache-session.key"

newkey() {
	head -c 48 /dev/urandom | od -An -tx1 | tr -d ' \n'
}

if [ ! -s "$KEYFILE" ]; then
	umask 077
	# mktemp, because this runs as root in a folder that belongs to loxberry:
	# never write through a file name that could have been placed there
	TMPFILE=$(mktemp "$KEYFILE.XXXXXX" 2>/dev/null)
	if [ -n "$TMPFILE" ]; then
		newkey > "$TMPFILE" && [ -s "$TMPFILE" ] && mv -f "$TMPFILE" "$KEYFILE"
		rm -f "$TMPFILE"
	fi
fi

if [ ! -s "$KEYFILE" ] || [ ! -r "$KEYFILE" ]; then
	# Read-only or full filesystem: Apache must still start, so hand out a
	# passphrase that is not stored. Logins then end with every Apache restart.
	echo "apache-session-secret.sh: cannot create $KEYFILE, using a temporary passphrase" >&2
	newkey
	exit 0
fi

cat "$KEYFILE"

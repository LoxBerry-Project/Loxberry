#!/bin/sh
# Prints the passphrase that encrypts the session cookie of the web interface
# login (system/apache2/conf-available/loxberry-formlogin.conf). Apache calls
# this as root when it loads its configuration. The passphrase is unique per
# LoxBerry and created on first use.
#
# Apache does not start without a passphrase, so this always prints one.
#
# The session cookie contains the username and password of the web interface.
# Whoever can read the key can decrypt a cookie. Therefore the key is NOT kept
# below /opt/loxberry: config/system belongs to the user loxberry (plugins run
# as that user), and resetpermissions.sh hands every file there to loxberry.
# /etc/loxberry is created for root only. The LoxBerry backup (clone_sd)
# copies the whole system, so a restored or cloned LoxBerry has the same key
# as its source - delete the key file and restart Apache to get a new one
# (everybody signs in again).
#
# Usage: apache-session-secret.sh [keyfile]

KEYFILE="${1:-/etc/loxberry/apache-session.key}"
KEYDIR=$(dirname "$KEYFILE")

newkey() {
	head -c 48 /dev/urandom | od -An -tx1 | tr -d ' \n'
}

if [ ! -s "$KEYFILE" ]; then
	umask 077
	[ -d "$KEYDIR" ] || mkdir -p "$KEYDIR" 2>/dev/null
	TMPFILE=$(mktemp "$KEYFILE.XXXXXX" 2>/dev/null)
	if [ -n "$TMPFILE" ]; then
		newkey > "$TMPFILE" && [ -s "$TMPFILE" ] && mv -f "$TMPFILE" "$KEYFILE"
		rm -f "$TMPFILE"
	fi
fi

if [ ! -s "$KEYFILE" ] || [ ! -r "$KEYFILE" ]; then
	# Read-only or full filesystem, or not started as root (apache2ctl
	# configtest as another user): hand out a temporary passphrase. Apache
	# asks once for every place the login is configured for (pages, terminal)
	# and again with every reload, and all of them need the same one, so it
	# is kept in /run (root only, gone with the next boot) if possible.
	echo "apache-session-secret.sh: cannot read or create $KEYFILE, using a temporary passphrase" >&2
	RUNFILE="/run/loxberry-apache-session.key"
	if [ ! -s "$RUNFILE" ] && [ ! -L "$RUNFILE" ]; then
		umask 077
		TMPFILE=$(mktemp "$RUNFILE.XXXXXX" 2>/dev/null)
		if [ -n "$TMPFILE" ]; then
			newkey > "$TMPFILE" && [ -s "$TMPFILE" ] && mv -f "$TMPFILE" "$RUNFILE"
			rm -f "$TMPFILE"
		fi
	fi
	if [ -s "$RUNFILE" ] && [ -r "$RUNFILE" ] && [ ! -L "$RUNFILE" ]; then
		cat "$RUNFILE"
	else
		newkey
	fi
	exit 0
fi

cat "$KEYFILE"

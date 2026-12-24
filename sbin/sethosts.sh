#!/bin/sh
# Keeps the current IPv4 address for our hostname in /etc/hosts.
# Symlinked into /etc/network/if-up.d/ (executed, sets $IFACE),
# /etc/dhcp/dhclient-exit-hooks.d/ (sourced by dhclient-script via its
# run_hook(), sets $interface) and as /etc/dhcpcd.exit-hook (sourced by
# dhcpcd-run-hooks, sets $interface) - no exit/return, since exiting a
# sourced script would abort the caller instead of just us.

PATH=/sbin:/bin:/usr/sbin:/usr/bin

HN=$(hostname)
IF="${IFACE:-${interface:-}}"

# IPv6 events do not change the IPv4 address. dhcpcd also reports every router
# advertisement, and dnsmasq must not be restarted each time.
case "${reason:-}" in
	ROUTERADVERT|*6) IF="" ;;
esac

if [ -n "$IF" ] && [ "$IF" != "lo" ]; then
	IP=$(ip -4 -o addr show dev "$IF" 2>/dev/null | \
		awk '{split($4,a,"/"); print a[1]; exit}')

	if [ -n "$IP" ]; then
		sed -i "/$HN/d" /etc/hosts
		printf '%s\t%s\n' "$IP" "$HN" >> /etc/hosts

		if pgrep -x dnsmasq >/dev/null 2>&1; then
			systemctl restart dnsmasq >/dev/null 2>&1
		fi
	fi
fi

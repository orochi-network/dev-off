#!/bin/sh
# One-command WireGuard VPN server with a preshared key for every device.
# Works on FreeBSD 13.2+, AlmaLinux 8+ and most other Linux servers.
#
#   ./vpn.sh                 First run: set up the server. Later runs: menu.
#   ./vpn.sh add <name>      Add a device and show its QR code
#   ./vpn.sh qr <name>       Show a device's QR code again
#   ./vpn.sh config <name>   Print a device's config file
#   ./vpn.sh list            List devices and when they last connected
#   ./vpn.sh remove <name>   Revoke a device and securely wipe its record
#
# Everything is saved in one folder, ~/.vpn. To recover the VPN or move it, copy
# that folder to a server and run the vpn.sh inside it.
#
# Optional settings for the first run:
#   VPN_HOST=vpn.example.com   Address devices connect to (default: public IP)
#   VPN_PORT=8686              UDP port
#
# On Linux the server part is set up by
# https://github.com/angristan/wireguard-install (MIT), pinned to a reviewed
# commit and checked against its SHA-256. That project does not support FreeBSD,
# so this script sets FreeBSD up itself.
#
# Written for plain sh: FreeBSD and Alpine do not ship bash.
# shellcheck disable=SC2174,SC2093

set -eu
PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin

PORT=${VPN_PORT:-}
HOST=${VPN_HOST:-}
KEEPALIVE=25
LOG=/var/log/vpn-setup.log
OS=$(uname -s)

WG_DIR=/etc/wireguard
[ "$OS" != FreeBSD ] || WG_DIR=/usr/local/etc/wireguard
PARAMS=$WG_DIR/params
CLIENT_DIR=$WG_DIR/clients
HERE=$(cd "$(dirname "$0")" && pwd -P)
# sudo changes HOME, so main passes this on to keep the folder in the user's home.
DATA_DEFAULT=${VPN_DATA:-${HOME:-/root}/.vpn}

INSTALLER_COMMIT=76c22c1f7cbd8fef329434c1ad33697bc6336bdb
INSTALLER_SHA256=e47b7754f954e147cc8db98d3c734488d285790409dcb55b06b0e5ad8f9098e9
INSTALLER_URL="https://raw.githubusercontent.com/angristan/wireguard-install/$INSTALLER_COMMIT/wireguard-install.sh"
INSTALLER=/usr/local/lib/vpn/wireguard-install.sh

say() { printf '\n==> %s\n' "$*"; }
die() {
	printf '\nError: %s\n' "$*" >&2
	exit 1
}
logged() { "$@" >>"$LOG" 2>&1 </dev/null; }
usage() { sed -n '5,17s/^# \{0,1\}//p' "$0"; }

# --- Secure wipe ----------------------------------------------------------------

# secure_delete <file>... overwrites each file 3 times with random data, then
# deletes it. 'shred' does not exist on FreeBSD, so this uses dd.
secure_delete() {
	for file in "$@"; do
		[ -f "$file" ] || continue
		size=$(($(wc -c <"$file")))
		for _ in 1 2 3; do
			[ "$size" -gt 0 ] || break
			# sync writes each pass to the disk before the next one starts.
			if ! dd if=/dev/urandom of="$file" bs="$size" count=1 conv=notrunc 2>>"$LOG" || ! sync; then
				echo "Warning: could not overwrite $file, so it was only deleted" >&2
				break
			fi
		done
		rm -f "$file"
	done
}

# replace_file <new> <file> puts the new version in place, then wipes the old one.
replace_file() {
	[ ! -f "$2" ] || ln -f "$2" "$2.old"
	mv "$1" "$2"
	secure_delete "$2.old"
}

# --- State --------------------------------------------------------------------

is_installed() { [ -d "$CLIENT_DIR" ]; }

load_params() {
	# shellcheck source=/dev/null
	. "$PARAMS"
	WG_NIC=$SERVER_WG_NIC
	CONF=$WG_DIR/$WG_NIC.conf
}

device_names() { sed -n 's/^### Client //p' "$CONF"; }
device_exists() { grep -Fqx "### Client $1" "$CONF"; }

# A setup that was interrupted leaves files behind but has no devices, so it is
# safe to start over. One that has devices was made by wireguard-install: keep it.
recover_previous_setup() {
	[ -f "$PARAMS" ] || return 0
	load_params
	if [ -f "$CONF" ] && [ -n "$(device_names)" ] && ! saved_here "$DATA"; then
		grep -q '^Address = 10\.66\.66\.1/24' "$CONF" ||
			die "this server already has a WireGuard setup with its own address range, which this script can't manage"
		[ ! -f "$DATA/server.conf" ] ||
			die "this server already runs a different VPN than the one saved in $DATA. Nothing was changed."
		say "Found an existing WireGuard setup with devices. Keeping it"
		mkdir -p -m 700 "$CLIENT_DIR"
		return 0
	fi
	say "Cleaning up an unfinished setup"
	# Stop the service too, or it still counts as started and won't start again.
	if [ "$OS" = Linux ]; then
		if command -v rc-service >/dev/null; then
			logged rc-service "wg-quick.$WG_NIC" stop || true
		else
			logged systemctl stop "wg-quick@$WG_NIC" || true
		fi
	fi
	! is_running || logged wg-quick down "$WG_NIC" || true
	rm -f "${WG_DIR:?}/${WG_NIC:?}.conf" "${WG_DIR:?}/params"
	rm -rf "${WG_DIR:?}/clients.new"
}

# --- The ~/.vpn folder ----------------------------------------------------------

saved() { sed -n "s/^$1=//p" "$DATA/server.conf"; }
private_key() { sed -n 's/^PrivateKey = //p' "$CONF"; }

# Does this folder hold the VPN that runs on this server?
saved_here() {
	[ -f "$1/server.conf" ] && [ -f "$PARAMS" ] || return 1
	load_params
	[ -f "$CONF" ] && grep -Fqx "PRIVATE_KEY=$(private_key)" "$1/server.conf"
}

find_data() {
	if saved_here "$HERE" || { ! is_installed && [ -f "$HERE/server.conf" ]; }; then
		DATA=$HERE
	elif is_installed && [ -f "$WG_DIR/data-dir" ]; then
		DATA=$(cat "$WG_DIR/data-dir")
	else
		DATA=$DATA_DEFAULT
	fi
}

save_data() {
	if [ -f "$DATA/server.conf" ] && ! saved_here "$DATA"; then
		die "$DATA holds a different VPN, so this one was not saved there. Move that folder away, then run: $0 list"
	fi
	(
		umask 077
		mkdir -p "$DATA/devices"
		cat >"$DATA/server.conf.new" <<-EOF
			PRIVATE_KEY=$(private_key)
			HOST=$SERVER_PUB_IP
			PORT=$SERVER_PORT
		EOF
		# Write keys only when they changed, so no stray copies stay on the disk.
		peers=$(sed -n '/^### Client /,$p' "$CONF")
		if [ ! -f "$DATA/peers.conf" ] || [ "$peers" != "$(cat "$DATA/peers.conf")" ]; then
			printf '%s\n' "$peers" >"$DATA/peers.conf.new"
			replace_file "$DATA/peers.conf.new" "$DATA/peers.conf"
		fi
		for conf in "$CLIENT_DIR"/*.conf; do
			[ -f "$conf" ] || continue
			saved_conf=$DATA/devices/$(basename "$conf")
			[ -f "$saved_conf" ] && [ "$(cat "$conf")" = "$(cat "$saved_conf")" ] || cp "$conf" "$saved_conf"
		done
		[ "$HERE" = "$DATA" ] || cp "$0" "$DATA/vpn.sh"
		mv "$DATA/server.conf.new" "$DATA/server.conf"
		echo "$DATA" >"$WG_DIR/data-dir"
	) || die "could not save to $DATA"
}

# Puts the saved keys and devices into a freshly set up server.
restore_data() {
	key=$(saved PRIVATE_KEY)
	SERVER_PUB_KEY=$(echo "$key" | wg pubkey) || die "the server key in $DATA/server.conf is damaged"
	(
		umask 077
		sed "s|^PrivateKey = .*|PrivateKey = $key|" "$CONF" >"$CONF.new"
		echo >>"$CONF.new"
		cat "$DATA/peers.conf" >>"$CONF.new"
		sed -e "s|^SERVER_PUB_KEY=.*|SERVER_PUB_KEY='$SERVER_PUB_KEY'|" \
			-e "s|^SERVER_PRIV_KEY=.*|SERVER_PRIV_KEY='$key'|" "$PARAMS" >"$PARAMS.new"
		for conf in "$DATA"/devices/*.conf; do
			[ -f "$conf" ] || continue
			sed "s|^Endpoint = .*|Endpoint = $(endpoint)|" "$conf" >"$CLIENT_DIR.new/$(basename "$conf")"
		done
	)
	mv "$CONF.new" "$CONF"
	mv "$PARAMS.new" "$PARAMS"
	apply_config
}

# Never touch a WireGuard tunnel that this server already has.
pick_interface() {
	n=0
	while [ -e "$WG_DIR/wg$n.conf" ] || [ -e "/sys/class/net/wg$n" ] ||
		{ [ "$OS" = FreeBSD ] && ifconfig "wg$n" >/dev/null 2>&1; }; do
		n=$((n + 1))
	done
	WG_NIC=wg$n
}

check_settings() {
	case "$PORT" in
	*[!0-9]* | ??????*) die "VPN_PORT must be a number from 1 to 65535" ;;
	esac
	{ [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ]; } || die "VPN_PORT must be a number from 1 to 65535"
	case "$HOST" in
	*[!a-zA-Z0-9.:-]*) die "VPN_HOST must be a hostname or an IP address" ;;
	esac
}

check_port_is_free() {
	if [ "$OS" = FreeBSD ]; then
		used=$(sockstat -q46l -P udp -p "$PORT")
	else
		used=$(ss -Hlun "sport = :$PORT" 2>/dev/null || true)
	fi
	[ -z "$used" ] || die "UDP port $PORT is already in use on this server:
$used
Free it, or choose another one: VPN_PORT=<port> $0"
}

# --- Linux --------------------------------------------------------------------

linux_install_package() {
	if command -v apt-get >/dev/null; then
		logged apt-get install -y "$1"
	elif command -v dnf >/dev/null; then
		logged dnf install -y "$1"
	elif command -v yum >/dev/null; then
		logged yum install -y "$1"
	elif command -v zypper >/dev/null; then
		logged zypper --non-interactive install "$1"
	elif command -v pacman >/dev/null; then
		logged pacman -S --needed --noconfirm "$1"
	elif command -v apk >/dev/null; then
		logged apk add "$1"
	else
		die "no supported package manager found"
	fi
}

# require_command <command> <package>... installs the first package that exists.
require_command() {
	cmd=$1
	shift
	for package in "$@"; do
		command -v "$cmd" >/dev/null && return 0
		linux_install_package "$package" || true
	done
	command -v "$cmd" >/dev/null || die "could not install '$cmd'. Details: $LOG"
}

# New servers often run automatic updates at first boot, which locks apt.
wait_for_apt() {
	export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
	APT_CONFIG=$(mktemp)
	export APT_CONFIG
	echo 'DPkg::Lock::Timeout "600";' >"$APT_CONFIG"
	tries=0
	until logged apt-get update; do
		tries=$((tries + 1))
		[ "$tries" -lt 30 ] || die "apt-get update keeps failing. Details: $LOG"
		[ "$tries" -ne 1 ] || say "Waiting for other package updates to finish"
		sleep 10
	done
}

installer_is_valid() {
	[ -f "$1" ] && [ "$(sha256sum "$1" | cut -d ' ' -f 1)" = "$INSTALLER_SHA256" ]
}

fetch_installer() {
	installer_is_valid "$INSTALLER" && return 0
	mkdir -p "$(dirname "$INSTALLER")"
	curl -fsSL --retry 3 --max-time 60 -o "$INSTALLER.new" "$INSTALLER_URL" ||
		die "could not download the installer. Check this server's internet connection."
	installer_is_valid "$INSTALLER.new" ||
		die "the downloaded installer failed its checksum, so it was not run."
	mv "$INSTALLER.new" "$INSTALLER"
}

setup_linux() {
	if command -v apt-get >/dev/null; then wait_for_apt; fi
	export ZYPP_LOCK_TIMEOUT=600
	require_command bash bash
	require_command curl curl
	require_command ip iproute2 iproute
	check_port_is_free
	fetch_installer
	set -- install --no-client --wg-interface "$WG_NIC" --port "$PORT"
	[ -z "$HOST" ] || set -- "$@" --endpoint "$HOST"
	if ! logged bash "$INSTALLER" --no-log --no-color "$@"; then
		tail -n 5 "$LOG" >&2
		die "setup failed. Full details: $LOG"
	fi
}

# --- FreeBSD ------------------------------------------------------------------

freebsd_public_ip() {
	ip=$(ifconfig "$1" inet | awk '$1 == "inet" { print $2; exit }')
	case "$ip" in
	'' | 10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].* | 100.6[4-9].* | 100.[7-9]?.* | 100.1[01]?.* | 100.12[0-7].*)
		for url in https://api.ipify.org https://ifconfig.me/ip; do
			ip=$(fetch -qo - -T 10 "$url" 2>/dev/null || true)
			case "$ip" in
			'' | *[!0-9.]*) ;;
			*) break ;;
			esac
			ip=
		done
		;;
	esac
	echo "$ip"
}

# Same policy as on Linux: devices reach this server and the internet, but not
# each other or the private networks around the server.
freebsd_write_firewall() {
	cat >"$WG_DIR/vpn.pf.conf" <<-EOF
		# Written by vpn.sh
		nat on $1 inet from 10.66.66.0/24 to any -> ($1:0)
		pass in quick on $1 proto udp to port $PORT
		pass in quick on $WG_NIC inet from 10.66.66.0/24 to 10.66.66.1
		pass in quick on $WG_NIC inet6 from fd42:42:42::/64 to fd42:42:42::1
		block in quick on $WG_NIC inet to { 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 }
		block return in quick on $WG_NIC inet6
		pass in quick on $WG_NIC inet from 10.66.66.0/24 tag VPN
		pass out quick on $1 tagged VPN
	EOF
}

freebsd_setup_firewall() {
	freebsd_write_firewall "$1"
	kldload -n pf
	if pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; then
		# pf is in use: add our anchors to the rules that are already there.
		rules=$(sysrc -n pf_rules)
		if ! grep -q 'anchor "vpn"' "$rules"; then
			# pf wants NAT rules before filter rules.
			awk -v file="$WG_DIR/vpn.pf.conf" '
				function nat() { if (!done) print "nat-anchor \"vpn\""; done = 1 }
				/^[ \t]*(nat|rdr|binat|no|pass|block|match|anchor|antispoof|nat-anchor|rdr-anchor|binat-anchor|load)([ \t]|$)/ { nat() }
				{ print }
				END { nat(); print "anchor \"vpn\""; print "load anchor \"vpn\" from \"" file "\"" }
			' "$rules" >"$WG_DIR/pf.conf.new"
			logged pfctl -nf "$WG_DIR/pf.conf.new" ||
				die "could not add the VPN to your firewall rules in $rules, so they were left unchanged. Details: $LOG"
			cp -p "$rules" "$rules.before-vpn"
			cat "$WG_DIR/pf.conf.new" >"$rules"
			say "Added the VPN to $rules (backup: $rules.before-vpn)"
		fi
		logged pfctl -f "$rules" || die "could not load the firewall rules. Details: $LOG"
	else
		# pf is off. Use our own file, so that rules someone wrote but never
		# turned on can't lock anyone out of this server.
		cat >"$WG_DIR/pf.conf" <<-EOF
			# Written by vpn.sh
			nat-anchor "vpn"
			anchor "vpn"
			load anchor "vpn" from "$WG_DIR/vpn.pf.conf"
		EOF
		logged sysrc pf_enable=YES pf_rules="$WG_DIR/pf.conf"
		logged service pf start || die "could not start the pf firewall. Details: $LOG"
	fi
}

setup_freebsd() {
	[ "$(sysctl -n security.jail.jailed)" = 0 ] || die "run this on the FreeBSD host, not inside a jail"
	kldload -n if_wg 2>>"$LOG" || die "this FreeBSD has no built-in WireGuard. Upgrade to 13.2 or later."
	logged env ASSUME_ALWAYS_YES=yes pkg install -y wireguard-tools libqrencode ||
		die "could not install packages. Details: $LOG"
	check_port_is_free

	nic=$(route -n get default 2>/dev/null | awk '$1 == "interface:" { print $2 }')
	[ -n "$nic" ] || die "this server has no default network route"
	[ -n "$HOST" ] || HOST=$(freebsd_public_ip "$nic")
	[ -n "$HOST" ] || die "could not find this server's public IP. Run: VPN_HOST=<address> $0"

	mkdir -p -m 700 "$WG_DIR"
	key=$(wg genkey)
	(
		umask 077
		cat >"$PARAMS" <<-EOF
			SERVER_WG_NIC='$WG_NIC'
			SERVER_PUB_IP='$HOST'
			SERVER_PORT='$PORT'
			SERVER_PUB_KEY='$(echo "$key" | wg pubkey)'
			CLIENT_DNS_1='1.1.1.1'
			CLIENT_DNS_2='1.0.0.1'
			ALLOWED_IPS='0.0.0.0/0,::/0'
		EOF
		cat >"$WG_DIR/$WG_NIC.conf" <<-EOF
			[Interface]
			Address = 10.66.66.1/24,fd42:42:42::1/64
			ListenPort = $PORT
			PrivateKey = $key
		EOF
	)

	freebsd_setup_firewall "$nic"
	logged sysrc gateway_enable=YES wireguard_enable=YES
	case " $(sysrc -qn wireguard_interfaces || true) " in
	*" $WG_NIC "*) ;;
	*) logged sysrc wireguard_interfaces+=" $WG_NIC" ;;
	esac
	logged sysctl net.inet.ip.forwarding=1
}

# --- Service ------------------------------------------------------------------

is_running() { wg show "$WG_NIC" >/dev/null 2>&1; }

ensure_running() {
	is_running && return 0
	if [ "$OS" = FreeBSD ]; then
		logged wg-quick up "$WG_NIC" || true
	elif command -v rc-service >/dev/null; then
		logged rc-service "wg-quick.$WG_NIC" start || true
	else
		logged systemctl enable --now "wg-quick@$WG_NIC" || true
	fi
	is_running || die "WireGuard is installed but did not start. Reboot the server, then run $0 again. Details: $LOG"
}

# Applies the config without disconnecting other devices.
apply_config() {
	new=$(wg-quick strip "$WG_NIC") || die "could not read $CONF"
	echo "$new" | wg syncconf "$WG_NIC" /dev/stdin || die "could not apply $CONF"
}

# --- Devices ------------------------------------------------------------------

check_name() {
	case "$1" in
	'') die "give the device a name, for example: $0 add laptop" ;;
	-* | *[!a-zA-Z0-9_-]*) die "device names can only use letters, numbers, - and _" ;;
	esac
	# The WireGuard apps reject tunnel names longer than this.
	[ "${#1}" -le 15 ] || die "device names can be at most 15 characters"
}

require_config() {
	check_name "$1"
	[ -f "$CLIENT_DIR/$1.conf" ] || die "no saved config for '$1'. See: $0 list"
}

show_qr() {
	require_config "$1"
	if command -v qrencode >/dev/null; then
		say "Scan this with the WireGuard app on '$1'"
		qrencode -t ansiutf8 -l L <"$CLIENT_DIR/$1.conf"
	else
		say "QR codes are not available on this system. Use the config file instead."
	fi
	cat <<-EOF

		iPhone / Android  WireGuard app > + > scan the QR code
		Mac               WireGuard app > Add Empty Tunnel > replace the text with
		                  the output of: $0 config $1
		Config file       $DATA/devices/$1.conf

		Stay connected    iPhone / Mac: edit the tunnel and turn on On-Demand
		                  Android: Settings > VPN > WireGuard > Always-on VPN

		Use each config on one device only, and keep it private: it is the key.
	EOF
}

endpoint() {
	case "$SERVER_PUB_IP" in
	*:*:*) echo "[$SERVER_PUB_IP]:$SERVER_PORT" ;;
	*) echo "$SERVER_PUB_IP:$SERVER_PORT" ;;
	esac
}

add_device() {
	check_name "$1"
	device_exists "$1" && die "'$1' already exists. Show it with: $0 qr $1"
	n=2
	while grep -Eq "^AllowedIPs = (.*,)?10\.66\.66\.$n/32" "$CONF"; do
		n=$((n + 1))
		[ "$n" -le 254 ] || die "the VPN is full (253 devices)"
	done
	key=$(wg genkey)
	psk=$(wg genpsk)
	(
		umask 077
		cat >"$CLIENT_DIR/$1.conf" <<-EOF
			[Interface]
			PrivateKey = $key
			Address = 10.66.66.$n/32,fd42:42:42::$n/128
			DNS = $CLIENT_DNS_1,$CLIENT_DNS_2

			[Peer]
			PublicKey = $SERVER_PUB_KEY
			PresharedKey = $psk
			Endpoint = $(endpoint)
			AllowedIPs = $ALLOWED_IPS
			PersistentKeepalive = $KEEPALIVE
		EOF
	)
	cat >>"$CONF" <<-EOF

		### Client $1
		[Peer]
		PublicKey = $(echo "$key" | wg pubkey)
		PresharedKey = $psk
		AllowedIPs = 10.66.66.$n/32,fd42:42:42::$n/128
	EOF
	apply_config
	save_data
	show_qr "$1"
}

remove_device() {
	check_name "$1"
	device_exists "$1" || die "there is no device called '$1'. See: $0 list"
	(
		umask 077
		awk -v marker="### Client $1" '
			$0 == marker { skip = 1 }
			!skip { print }
			/^$/ { skip = 0 }
		' "$CONF" >"$CONF.new"
	)
	mv "$CONF.new" "$CONF"
	apply_config
	rm -f "${CLIENT_DIR:?}/${1:?}.conf"
	# Only the saved records are wiped. save_data wipes the old peers.conf.
	secure_delete "${DATA:?}/devices/${1:?}.conf"
	save_data
	say "Removed '$1' and wiped it from $DATA. It can no longer connect."
}

list_devices() {
	[ -n "$(device_names)" ] || {
		echo "No devices yet. Add one: $0 add phone"
		return 0
	}
	wg show "$WG_NIC" latest-handshakes | awk -v now="$(date +%s)" '
		NR == FNR { seen[$1] = $2; next }
		/^### Client / { name = $3 }
		/^PublicKey = / && name {
			t = seen[$3]
			if (!t) when = "never connected"
			else if (now - t < 180) when = "connected"
			else when = "last seen " int((now - t) / 60) " min ago"
			printf "%-16s %s\n", name, when
			name = ""
		}
	' - "$CONF"
}

# --- Commands -----------------------------------------------------------------

ask() {
	printf '%s' "$1" >&2
	read -r answer || exit 0
	echo "$answer"
}

menu() {
	say "Your devices"
	list_devices
	cat <<-EOF

		1) Add a device
		2) Show a device's QR code
		3) Remove a device
		Enter) Quit

	EOF
	case "$(ask 'Choose: ')" in
	1) add_device "$(ask 'New device name: ')" ;;
	2) show_qr "$(ask 'Device name: ')" ;;
	3) remove_device "$(ask 'Device to remove: ')" ;;
	esac
}

setup() {
	restoring=
	if [ -f "$DATA/server.conf" ]; then
		restoring=yes
		say "Restoring the VPN saved in $DATA"
		[ -n "$PORT" ] || PORT=$(saved PORT)
		# A saved domain name still applies. A saved IP address may belong to
		# the old server, so look it up again.
		case "$(saved HOST)" in
		*:*) ;;
		*[a-zA-Z]*) [ -n "$HOST" ] || HOST=$(saved HOST) ;;
		esac
	fi
	PORT=${PORT:-8686}
	check_settings
	case "$OS" in
	Linux)
		# shellcheck source=/dev/null
		system=$(. /etc/os-release && echo "$PRETTY_NAME")
		;;
	*) system="$OS $(uname -r)" ;;
	esac
	say "Setting up WireGuard on $system. This can take a few minutes"
	pick_interface
	case "$OS" in
	Linux) setup_linux ;;
	FreeBSD) setup_freebsd ;;
	esac
	load_params
	ensure_running
	mkdir -p -m 700 "$CLIENT_DIR.new"
	if [ -n "$restoring" ]; then
		old_address=$(saved HOST):$(saved PORT)
		restore_data
	fi
	mv "$CLIENT_DIR.new" "$CLIENT_DIR"
	save_data
	say "Done. Your VPN is running and starts again after a reboot."
	cat <<-EOF

		Address   $SERVER_PUB_IP, UDP port $SERVER_PORT
		Firewall  If your hosting provider or router has one, allow UDP port $SERVER_PORT there.
		Backup    Everything is in $DATA. Keep a private copy.
	EOF
	if [ -z "$restoring" ]; then
		echo "Next      Add a device: $0 add phone"
		return
	fi
	echo "Devices   $(device_names | tr '\n' ' ')"
	if [ "$old_address" != "$SERVER_PUB_IP:$SERVER_PORT" ]; then
		say "The server address changed from $old_address, so devices must be set up again:"
		echo "scan the new code from '$0 qr <name>', or change Endpoint to $(endpoint) in the app."
	else
		echo "Devices reconnect by themselves. Turn the VPN off on the old server if it still runs."
	fi
}

main() {
	case "${1:-}" in
	-h | --help | help)
		usage
		exit 0
		;;
	'' | add | qr | config | list | remove) ;;
	*)
		usage >&2
		exit 1
		;;
	esac
	case "$OS" in
	Linux | FreeBSD) ;;
	*) die "run this on your Linux or FreeBSD server, not on the device that will connect" ;;
	esac

	if [ "$(id -u)" -ne 0 ]; then
		for tool in sudo doas; do
			command -v "$tool" >/dev/null || continue
			exec "$tool" env VPN_HOST="$HOST" VPN_PORT="${VPN_PORT:-}" VPN_DATA="$DATA_DEFAULT" sh "$0" "$@"
		done
		die "run this as root"
	fi

	find_data
	is_installed || recover_previous_setup
	if ! is_installed; then
		[ $# -eq 0 ] || die "the VPN is not set up yet. Run: $0"
		setup
		return
	fi
	load_params
	ensure_running
	save_data

	case "${1:-}" in
	'') menu ;;
	add) add_device "${2:-}" ;;
	qr) show_qr "${2:-}" ;;
	config)
		require_config "${2:-}"
		cat "$CLIENT_DIR/$2.conf"
		;;
	list) list_devices ;;
	remove) remove_device "${2:-}" ;;
	esac
}

main "$@"

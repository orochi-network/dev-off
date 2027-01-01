#!/bin/sh
# Installs vpn.sh to ~/.local/bin, adds that folder to PATH and sets up the VPN:
#
#   curl -fsSL https://raw.githubusercontent.com/orochi-network/dev-off/main/install-vpn.sh | sh
#
# Settings go before sh, for example: curl ... | VPN_HOST=vpn.example.com sh
#   VPN_HOST, VPN_PORT   See vpn.sh
#   BASE_REVISION        Commit SHA, tag or branch to install (default: main)
#
# Running it again updates vpn.sh and keeps the VPN and its devices.
# Written for plain sh: FreeBSD and Alpine do not ship bash.
set -eu

die() {
	printf '\nError: %s\n' "$*" >&2
	exit 1
}

download() {
	if command -v curl >/dev/null; then
		curl -fsSL --connect-timeout 15 --max-time 120 --retry 3 -o "$2" "$1"
	elif command -v fetch >/dev/null; then
		fetch -q -T 30 -o "$2" "$1"
	else
		die "curl is needed to download vpn.sh"
	fi
}

# add_line <file> <line> appends the line unless the file already has it.
add_line() {
	if ! grep -Fqx "$2" "$1" 2>/dev/null; then
		printf '\n# Added by install-vpn.sh\n%s\n' "$2" >>"$1"
	fi
}

# Login shells read different files, so add it to each one that is in use.
add_to_path() {
	# shellcheck disable=SC2016
	line='case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$PATH:$HOME/.local/bin" ;; esac'
	add_line "$HOME/.profile" "$line"
	for file in .bash_profile .bash_login .bashrc .zshrc; do
		[ ! -f "$HOME/$file" ] || add_line "$HOME/$file" "$line"
	done
	case "${SHELL:-}" in
	*/zsh) add_line "$HOME/.zshrc" "$line" ;;
	esac
	# shellcheck disable=SC2016
	[ ! -f "$HOME/.cshrc" ] || add_line "$HOME/.cshrc" 'setenv PATH "${PATH}:${HOME}/.local/bin"'
}

# In a function, so that a download that is cut off runs nothing.
main() {
	revision=${BASE_REVISION:-main}
	case "$revision" in
	[!A-Za-z0-9]* | *[!A-Za-z0-9._/-]* | *..*) die "invalid BASE_REVISION '$revision'" ;;
	esac
	bin=${HOME:?}/.local/bin
	mkdir -p "$bin"
	download "https://raw.githubusercontent.com/orochi-network/dev-off/$revision/vpn.sh" "$bin/vpn.sh.new" ||
		die "could not download vpn.sh. Check the internet connection."
	chmod 755 "$bin/vpn.sh.new"
	mv "$bin/vpn.sh.new" "$bin/vpn.sh"
	case ":$PATH:" in
	*":$bin:"*) new_path= ;;
	*) new_path=yes ;;
	esac
	add_to_path
	echo "Installed $bin/vpn.sh"

	# Standard input is this script when piped, so don't let vpn.sh read it.
	"$bin/vpn.sh" </dev/null
	[ -z "$new_path" ] || cat <<-EOF

		Log in again to use 'vpn.sh' from anywhere, or run this now:
		  export PATH="\$PATH:\$HOME/.local/bin"
	EOF
}

main

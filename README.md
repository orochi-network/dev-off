# dev-off

Easy develove &lt;3 Orochi Network

## Check SSH signatures for all commits in a given PR

You can set `BASE_REVISION` environment variable to specify a version of the given script

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/check-ssh.sh | bash
```

## Docker template

Docker template help our CI/CD alway up to date

### Requirement

The generated Dockerfile builds the application with, in order of precedence:

1. the command given with `-b | --build`;
2. `./scripts/build-prod.sh`, when the repository has one;
3. otherwise `scripts/build-prod-<template>.sh`, fetched from this repository at build time (`strapi` uses `build-prod-node.sh`). Pin `BASE_REVISION` to a commit SHA or tag to avoid trusting a moving branch.

### Node.js Application

- `-t | --template`: Template to use, one of `node`, `next`, `nginx` and `strapi`
  - `node`: Using for Node.js application
  - `next`: Using for Next.js application
  - `nginx`: Using for React.js application or static website
  - `strapi`: Using for Strapi headless CMS (glibc runner `orochinetwork/almalinux:node`, EXPOSE 1337)
- `-f | --file`: Selected file to copy
- `-c | --command`: Command to be executed, default to `["npm", "start"]`

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/dockerfile.sh | bash -s -- -t node -f package.json -f node_modules -f build -c "[\"yarn\", \"start\"]"
```

### Static website

Build result **MUST** be in `./build`

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/dockerfile.sh | bash -s -- -t nginx
```

## WireGuard VPN server

Log in to your server and run:

```bash
curl -fsSL https://raw.githubusercontent.com/orochi-network/dev-off/main/install-vpn.sh | sh
```

This installs `vpn.sh` to `~/.local/bin`, adds that folder to your `PATH`, installs
WireGuard and starts the VPN. Log in again, then add a device and scan its QR code
with the WireGuard app:

```bash
vpn.sh add phone
```

It works on FreeBSD 13.2+, AlmaLinux and most other Linux servers, and needs root,
`sudo` or `doas`. On FreeBSD, use `fetch -qo -` instead of `curl -fsSL`. Run the same
line again to update `vpn.sh`; your devices are kept.

Allow **UDP port 8686** in your hosting provider's or router's firewall. To use a
domain name or another port, set it on the first run: `curl ... | VPN_HOST=vpn.example.com
VPN_PORT=8686 sh`. Set `BASE_REVISION` the same way to install a fixed commit or tag.

| Command | What it does |
|---|---|
| `vpn.sh add phone` | Add a device and show its QR code |
| `vpn.sh qr phone` | Show the QR code again |
| `vpn.sh config phone` | Print the config file |
| `vpn.sh list` | Show devices and when they last connected |
| `vpn.sh remove phone` | Revoke a device and wipe its record |
| `vpn.sh` | Menu |

Private keys and device configs are saved in `~/.vpn`, which only root can read. Keep a
private copy as a backup and never commit it. To move the VPN to another server, copy
that folder there and run the `vpn.sh` inside it.

Removing a device overwrites its record in `~/.vpn` 3 times with random data before
deleting it. Its copy in `/etc/wireguard` is deleted normally, not overwritten.
SSDs, snapshots and copy-on-write filesystems such as ZFS and Btrfs can still keep old
copies, and backups you made are not wiped. Those keys can't connect any more either way.

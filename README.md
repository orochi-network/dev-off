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

`vpn.sh` sets up a WireGuard VPN server on FreeBSD 13.2+, AlmaLinux and most other
Linux servers. It installs WireGuard if it is missing. Copy it to the server and
run it as root:

```bash
scp vpn.sh root@your-server:
ssh -t root@your-server sh vpn.sh
```

Allow **UDP port 8686** in your hosting provider's or router's firewall. To use a
domain name or another port, set `VPN_HOST` and `VPN_PORT` on the first run.

Install the WireGuard app on each device, then manage devices on the server:

| Command | What it does |
|---|---|
| `sh vpn.sh add phone` | Add a device and show its QR code |
| `sh vpn.sh qr phone` | Show the QR code again |
| `sh vpn.sh config phone` | Print the config file |
| `sh vpn.sh list` | Show devices and when they last connected |
| `sh vpn.sh remove phone` | Revoke a device |
| `sh vpn.sh` | Menu |

Private keys and device configs are saved in `vpn-data`, next to the script. Keep a
private copy as a backup and never commit it.

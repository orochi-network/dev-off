# Changelog

All notable changes to dev-off are documented here. Downstream consumers should
pin `BASE_REVISION` to a tagged release rather than `main`.

The format is based on [Keep a Changelog](https://keepachangelog.com/).

## [Unreleased]

### Added
- **`vpn.sh`** sets up a WireGuard VPN server on Linux or FreeBSD 13.2+ and
  manages its devices (QR codes, config files, revocation). It saves
  private keys and device configs in `~/.vpn`, and is covered by `checksum.sha256`.
  Removing a device overwrites its record there 3 times with random data first.
- **`install-vpn.sh`** installs `vpn.sh` to `~/.local/bin`, adds that folder to
  `PATH` and sets up the VPN, all from one `curl ... | sh` line.
- **`dockerfile.sh --builder-image IMAGE`** overrides the builder image for every
  template, like `-r/--runner-image` does for the runner. The image must provide a
  `node` user and group with home `/home/node`. The value passes the same
  newline/carriage-return guard as the other arguments.
- The generated builder `RUN` declares `ARG APP_VERSION` / `ENV APP_VERSION` so
  the version computed on the build host reaches `scripts/build-prod-node.sh`.

### Changed
- **`dockerfile.sh` builds on AlmaLinux and Node 26 (breaking).** The builder
  for every template defaults to `orochinetwork/almalinux:node-dev` (AlmaLinux 10,
  Node 26, `corepack` enabled), running as `node:node` in `/home/node/app`
  instead of `orochinetwork/ubuntu:node` as `ubuntu:ubuntu` in `/home/ubuntu/app`.
  The runner for `node`, `next`, and `strapi` defaults to the glibc image
  `orochinetwork/almalinux:node` instead of `node:24-alpine` (`node`/`next`) and
  `node:22-trixie-slim` (`strapi`); `nginx` keeps `nginx:stable-alpine`.
  `scripts/build-prod-{next,nginx}.sh` mark `/home/node/app` as a git safe
  directory. Consumers whose local `scripts/build-prod.sh`, absolute `-f
  "src;dst"` paths, or `--run` commands reference `/home/ubuntu` must switch to
  `/home/node`; apps that pin Node < 26 must pin a runner (and builder) with `-r`
  and `--builder-image`. CI builds the full generated image and checks the runner
  runs Node 26 on AlmaLinux as uid 1000.
- `ssh-allowed-signers` is regenerated from the keys the trusted signers publish
  on GitHub, including the rotated `chiro-hiro` hardware signing key.

### Removed
- **GPG commit verification — commit signing is now SSH-only.** Deleted
  `check-gpg.sh`, `security.sh`, `gpg-list.asc`, and the `gpg/` key directory;
  dropped them from `checksum.sha256` coverage and CODEOWNERS, and removed the
  GPG-vs-SSH drift report from `generate-ssh-allowed-signers.sh`. Consumers must
  use `check-ssh.sh`; signer onboarding is documented in SECURITY.md.
- **Trusted-signer roster reduction (security boundary):** `GITHUB_USERS` /
  `ssh-allowed-signers` now cover only `brng1151`, `chiro-hiro`,
  `bao-ninh-orochi`, and `chirojr`. Removed `alothanhh`, `BaoNinh2808`,
  `brianw3b`, `CaoHoaiTan`, `harris1111`, `hungnguyen18`, `ngotrongphuc`,
  `nguyendinhthang3101`, `SangTran-127`, `ThanhNguyen03`, and `wonrax`
  (`BaoNinh2808`/`brianw3b` published no SSH keys, so only the other nine had
  live entries). Their commits will no longer pass `check-ssh.sh`; re-add via
  the SECURITY.md onboarding flow if they resume committing.

### Fixed
- `scripts/build-prod-node.sh` uses the injected `APP_VERSION` and runs `git`
  only when it is unset, because the image build context has no `.git`.
- Every `curl` fetch in `dockerfile.sh` (remote template, remote build script) and
  `check-ssh.sh` has connect/total timeouts and retries, so a stalled connection
  fails fast instead of hanging `docker build`.
- The generated Dockerfile enables `corepack` in the builder stage as well as the
  runner stage.

## [1.1.0] - 2026-06-05

### Security
- **`BASE_REVISION` is validated before use:** `check-gpg.sh`, `check-ssh.sh`, and
  `dockerfile.sh` now reject a `BASE_REVISION` containing shell metacharacters or
  a `..` path-traversal sequence (curl normalizes `../`) before it is interpolated
  into any fetch URL or any destructive setup runs. Only a commit SHA, tag, or
  branch name is accepted.
- **`dockerfile.sh` directive-injection hardening:** user-supplied values
  (`-c`, `-f`, `-b`, `-r`, `--run`) are rejected if they contain a newline or
  carriage return, so a value like `$'build\nRUN …'` can no longer inject extra
  Dockerfile directives. A `-f` value with more than one `;` is also rejected
  (the credential guard and the COPY generator parsed it differently).
- **`check-ssh.sh` fails closed on unparseable signers:** if any
  `ssh-allowed-signers` line fails to produce a fingerprint it now errors instead
  of silently building a narrower allowlist.
- **`generate-yarn-npm.sh` carries an explicit do-not-use-in-`docker build`
  warning** (it writes a plaintext token for ephemeral runners only; image builds
  must use `dockerfile.sh`'s BuildKit secret mount).
- **CI shellcheck action pinned to a commit SHA** (`ludeeus/action-shellcheck`)
  instead of a moving `@master` branch.
- **Empty signer-key guard:** `check-gpg.sh` / `check-ssh.sh` reject an empty key
  id / fingerprint before the `grep -Fxq` allowlist check, so an empty value can
  never match a blank line in the allowlist (defense-in-depth).
- **Generated `.yarnrc.yml` is written with `printf`, not `echo "…\n…"`:** the
  multi-line credential file is now produced shell-agnostically (POSIX `printf`
  interprets `\n` in every shell) instead of relying on the builder's `/bin/sh`
  being dash.

### Added
- **`strapi` template** (`dockerfile.sh`): builds a Strapi headless CMS. Builder
  `orochinetwork/ubuntu:node`; runner defaults to the glibc image
  **`node:22-trixie-slim`** (required — Strapi's native `sharp`/`libvips` break on
  Alpine/musl), still overridable via `-r`/`RUNNER_IMAGE`. Enables `corepack`
  (Yarn 4 berry), sets `NODE_ENV=production`, `EXPOSE 1337`, defaults `CMD` to
  `["npm", "run", "start"]`, and copies a sensible runtime set
  (`config src database public types dist .strapi tsconfig.json package.json
  node_modules favicon.png`) when no `-f` is given. A Strapi build is a node build,
  so the template **reuses the shared `scripts/build-prod-node.sh`** (via a
  `BUILD_SCRIPT_TEMPLATE` indirection) rather than carrying a duplicate build
  script. Exercised by the CI dry-run smoke matrix.
- **Trust roster reconciliation:** `generate-ssh-allowed-signers.sh`'s
  `GITHUB_USERS` now mirrors the GPG allowlist (`gpg-list.asc` / `gpg/*.asc`).
  Added the active orochi-network/dev-off contributors that already hold a GPG key:
  `alothanhh`, `BaoNinh2808`, `brianw3b`, `CaoHoaiTan`, `harris1111`,
  `hungnguyen18`, `ngotrongphuc`, `nguyendinhthang3101`, `SangTran-127`,
  `ThanhNguyen03`, `wonrax`. No one was removed. (`BaoNinh2808`/`brianw3b` publish
  no SSH keys yet, so the generator skips them until they upload one.)
- CI: the `dockerfile.sh --dry-run` smoke matrix also covers `strapi`, with an
  extra assertion that the template keeps its glibc runner / corepack /
  `NODE_ENV=production` / `EXPOSE 1337` contract.

### Fixed
- **nginx template build no longer aborts:** the runner stage pre-creates
  `/home/<runner_user>` before `chown`, so the `nginx` template (whose base image
  ships no `/home/nginx`) builds successfully. nginx still runs non-root and
  listens on `:80`, which requires the host to allow unprivileged low ports
  (`net.ipv4.ip_unprivileged_port_start=0`, the Docker Desktop default).
- `docker-compose.yaml`: removed the obsolete top-level `version` key (ignored by
  Compose v2).
- `README.md`: documents the `next` template and corrects the default command to
  `["npm", "start"]`.

## [1.0.1] - 2026-06-04

### Security
- **Build-time npm token no longer persists in builder layers:** credentials are
  created, used, and deleted inside a single `--mount=type=secret` build `RUN`
  (`Dockerfile.template` + `dockerfile.sh`), so the token never lands in any image
  layer. Enforced by a new CI job (`builder-secret-no-leak`) that builds the
  builder stage with a canary secret and fails if it is found in the image.
- **Closed the checksum coverage gap:** `checksum.sha256` now covers the
  executable scripts that are fetched via `curl | bash` (`check-gpg.sh`,
  `check-ssh.sh`, `dockerfile.sh`, `generate-yarn-npm.sh`) and
  `Dockerfile.template`, not just the allowlist data files.
- **`dockerfile.sh` injection hardening:** template values are now passed to
  `perl` via the environment (`$ENV{…}`) so user-controlled content (commands,
  image names, `CMD`) can never be interpreted as perl/regex. Added
  `set -euo pipefail`, `mktemp` working dir (no predictable `/tmp` names),
  template/argument validation, and a guard refusing to copy credential files
  (`.npmrc`/`.yarnrc`/`.yarnrc.yml`/`.netrc`) into images.
- **Fail-closed signature checks:** `check-gpg.sh` / `check-ssh.sh` now error on
  an empty commit range and warn loudly when `BASE_SHA`/`HEAD_SHA` are unset,
  instead of silently passing. Quoted URLs; `curl -fsSL`; revision logging.
  (Signature *matching* logic was verified correct and left unchanged.)
- **Secrets hygiene:** `generate-yarn-npm.sh` uses `umask 077`; `.env` removed
  from version control with a committed `.env.example`; added `.gitignore` and a
  `.dockerignore.example`; parameterized RabbitMQ credentials in
  `docker-compose.yaml`.

### Added
- `generate-checksums.sh` — single source of truth for `checksum.sha256`;
  `security.sh` and `generate-ssh-allowed-signers.sh` delegate to it.
- Trust-anchor drift report (GPG keys vs SSH signers) in
  `generate-ssh-allowed-signers.sh`.
- `SECURITY.md`, `CODEOWNERS`, this `CHANGELOG.md`, and an "Adding a new
  template" guide in `DOCKERFILE.md`.
- CI: `.github/workflows/lint-and-test.yml` (shellcheck, `bash -n`,
  checksum-freshness check, and `dockerfile.sh --dry-run` smoke tests).

### Fixed
- `build-prod-*.sh` only write `src/version.ts` when a `src/` directory exists
  (pure static sites no longer fail the build).
- `dockerfile.sh` no longer advertises the unimplemented `rust` template as
  selectable; invalid/unknown templates and arguments now fail fast.

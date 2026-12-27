# RustDesk Server Installer (self-hosted fork)

This repository installs a complete, **fully open-source** self-hosted
RustDesk stack. It does **not** depend on `github.com/rustdesk`,
`rustdesk.com`, or any closed-source RustDesk Server Pro binary — every
component comes from a genuinely open, freely-licensed project:

| Component | Source | License |
|---|---|---|
| hbbs / hbbr / rustdesk-utils | [Chr0mX/rustdesk-server](https://github.com/Chr0mX/rustdesk-server), a fork of [lejianwen/rustdesk-server](https://github.com/lejianwen/rustdesk-server) (which forks the official `rustdesk/rustdesk-server`, adding WebSocket support, a connection-timeout fix, and optional `MUST_LOGIN` enforcement) with upstream's later 1.1.15/1.1.16 fixes merged back in (notably a UDP punch-hole reflection/amplification fix and an i32-overflow peer-online-state bug) | AGPL-3.0 |
| rustdesk-api (admin API backend) | [Chr0mX/rustdesk-api](https://github.com/Chr0mX/rustdesk-api), a fork of [lejianwen/rustdesk-api](https://github.com/lejianwen/rustdesk-api) | MIT |
| rustdesk-api-web (admin console frontend) | [Chr0mX/rustdesk-api-web](https://github.com/Chr0mX/rustdesk-api-web), a fork of [lejianwen/rustdesk-api-web](https://github.com/lejianwen/rustdesk-api-web) | MIT |

Earlier versions of this repository vendored the closed-source RustDesk
Server Pro binaries directly; those have been removed in favor of this
fully open stack.

## What's in here

| File               | Purpose                                                             |
|--------------------|-----------------------------------------------------------------------|
| `lib.sh`           | Shared library: logging, retries, GitHub API/asset resolution, download+checksum verification, arch/distro detection, package-manager and firewall abstraction, systemd helpers, Go/Node toolchain bootstrap |
| `install.sh`       | Fresh install: hbbs/hbbr/rustdesk-utils + builds and installs rustdesk-api/rustdesk-api-web from source, systemd services, optional Nginx+Certbot TLS |
| `update.sh`        | Checks for updates to each of the three components independently, upgrades whichever moved, rolls back automatically if the upgraded services don't come up healthy |
| `uninstall.sh`     | Removes the install; supports `--purge` and a `--remove-dependencies` opt-in |
| `convertfromos.sh` | Migrates a legacy RustDesk Server Open Source install (old `gohttpserver`/`rustdesksignal`/`rustdeskrelay` units) to this fork |

## Quick start

```bash
curl -fsSL https://raw.githubusercontent.com/Chr0mX/Rustdesk-Server-Installer/main/install.sh -o install.sh
sudo bash install.sh
```

Non-interactive example (CI / scripted deployment):

```bash
sudo bash install.sh --non-interactive --user rustdesk --domain rustdesk.example.com
```

Headless install (hbbs/hbbr only, no admin console — matches the plain
open-source project's own default):

```bash
sudo bash install.sh --non-interactive --skip-api
```

Update everything that's moved since the last run:

```bash
sudo bash update.sh --non-interactive
```

Uninstall, keeping keys/config/database for a future reinstall:

```bash
sudo bash uninstall.sh --non-interactive
```

Uninstall and wipe everything RustDesk-specific:

```bash
sudo bash uninstall.sh --non-interactive --purge
```

## How the three components fit together

- **hbbs/hbbr** do the actual rendezvous/NAT-traversal and relay work,
  same as any RustDesk deployment. Installed from a prebuilt release
  archive (`rustdesk-server-linux-<arch>.zip`).
- **rustdesk-api** is the open-source admin API server — it's what
  replaces RustDesk Server Pro's closed-source console. It has no
  prebuilt release, so `install.sh`/`update.sh` build it from source
  (Go, with CGO for its SQLite driver) on the target machine.
- **rustdesk-api-web** is that console's frontend (Vue/Vite), also
  built from source and copied into `rustdesk-api`'s `resources/admin`
  directory, matching [rustdesk-api's own documented build
  process](https://github.com/lejianwen/rustdesk-api/blob/master/README_EN.md#source-installation).

`install.sh` installs Go and Node.js toolchains automatically if the
distro's own packages are missing or too old (pinned fallback versions
downloaded from go.dev/nodejs.org — see `ensure_go`/`ensure_node` in
`lib.sh`).

### Source vs. release assets

Because rustdesk-api/rustdesk-api-web are always built from a branch
(no release binaries exist for these forks), their "installed version"
is tracked by git commit SHA (`gh_branch_sha` in `lib.sh`), not a
release tag — `update.sh` rebuilds them whenever the tracked branch has
moved. hbbs/hbbr continue to use the GitHub Releases API + repo-root
fallback pattern this fork has always used.

## Overriding the sources

Every component's GitHub source is independently configurable, as
flags or environment variables:

```bash
sudo bash install.sh \
  --hbbs-owner myorg --hbbs-repo my-rustdesk-server-fork \
  --api-owner myorg --api-repo my-rustdesk-api-fork --api-branch main \
  --web-owner myorg --web-repo my-rustdesk-api-web-fork --web-branch main
```

To use the plain official server instead of this fork (loses the web
client, since the official server has no WebSocket support):

```bash
sudo bash install.sh --hbbs-owner rustdesk --hbbs-repo rustdesk-server
```

## Private repositories

If any of the source repositories above are private, anonymous
downloads return 404. Export a token with `repo` (or fine-grained
"Contents: Read") scope before running any script:

```bash
export GITHUB_TOKEN=ghp_xxx
sudo -E bash install.sh --non-interactive
```

`-E` is required so `sudo` preserves the environment variable. No token
is needed for public repositories.

## Configuration reference

All flags are also available as environment variables:

| Variable            | CLI flag        | Default                       | Meaning |
|---------------------|-----------------|--------------------------------|---------|
| `HBBS_OWNER`         | `--hbbs-owner`  | `Chr0mX`                        | hbbs/hbbr release source |
| `HBBS_REPO`          | `--hbbs-repo`   | `rustdesk-server`               | |
| `SERVER_BRANCH`      | `--server-branch` | `forapi`                     | Branch of `HBBS_OWNER`/`HBBS_REPO`'s source tree to pull `libs/hbb_common/*.proto` from when generating rustdesk-api-web's webclient protobuf bindings |
| `API_OWNER`          | `--api-owner`   | `Chr0mX`                       | rustdesk-api source |
| `API_REPO`           | `--api-repo`    | `rustdesk-api`                  | |
| `API_BRANCH`         | `--api-branch`  | `master`                        | |
| `WEB_OWNER`          | `--web-owner`   | `Chr0mX`                       | rustdesk-api-web source |
| `WEB_REPO`           | `--web-repo`    | `rustdesk-api-web`              | |
| `WEB_BRANCH`         | `--web-branch`  | `master`                        | |
| `GITHUB_OWNER`       | `--owner`       | `Chr0mX`                       | Where this installer's own `lib.sh` is fetched from, if not run from a local clone |
| `GITHUB_REPO`        | `--repo`        | `Rustdesk-Server-Installer`    | |
| `GITHUB_BRANCH`      | `--branch`      | `main`                         | |
| `GITHUB_TOKEN`       | -               | (unset)                        | Auth token; required for private repos |
| `NONINTERACTIVE`     | `-y`/`--non-interactive` | `false`                | Disable all whiptail prompts |
| `RUSTDESK_USER`      | `--user`        | (unset, root)                  | Unprivileged user all services run as |
| `RUSTDESK_DOMAIN`    | `--domain`      | (unset, IP mode)                | Enables the Nginx+Certbot TLS flow |
| `SKIP_API`           | `--skip-api`    | `false`                        | Headless install: hbbs/hbbr only, no admin console |
| `RUSTDESK_INSTALL_DIR` | -             | `/var/lib/rustdesk-server`      | hbbs/hbbr install/config/key directory |
| `RUSTDESK_LOG_DIR`   | -               | `/var/log/rustdesk-server`      | hbbs/hbbr log directory |
| `RUSTDESK_API_INSTALL_DIR` | -        | `/var/lib/rustdesk-api`         | rustdesk-api install/config/database directory |
| `RUSTDESK_API_LOG_DIR` | -             | `/var/log/rustdesk-api`         | rustdesk-api log directory |
| `DEBUG`              | -               | `false`                        | Verbose logging + OS/arch report, then exit |
| `DOWNLOAD_RETRIES`   | -               | `5`                            | Retry attempts for network operations |

`install.sh --help`, `update.sh --help` and `uninstall.sh --help` print
the full flag list for each script.

## Architecture & distro support

- **Architectures:** `amd64` (x86_64), `arm64` (aarch64), `armv7`. Adding a
  new one is a single line in `detect_arch()` in `lib.sh` (plus its
  `zip_arch_alias`/`deb_arch_alias`/`go_arch_alias`/`node_arch_alias`
  mappings, since hbbs/hbbr, Go and Node.js each use their own
  per-arch naming convention).
- **Distros:** any distro using apt, dnf, yum, zypper, pacman, apk or
  emerge is supported — this covers Ubuntu, Debian, Linux Mint, Pop!_OS,
  Rocky Linux, AlmaLinux, Fedora, CentOS, RHEL and openSUSE.
- **Firewall:** `ufw` and `firewalld` are both handled automatically
  (`fw_allow`/`fw_delete`/`fw_enable` in `lib.sh`); distros with neither
  simply skip firewall configuration with a warning.
- **Build toolchain:** a C compiler (`gcc`, for CGO/SQLite) plus Go
  1.23+ and Node.js 18+ (auto-installed if missing/too old) are
  required unless `--skip-api` is used.

## Authentication model

rustdesk-api's admin console manages users entirely in its own local
database (SQLite by default) under `/var/lib/rustdesk-api/data` — there
is **no dependency on any external RustDesk cloud/auth service**. A
random admin password is generated on first startup; `install.sh` displays it
at the end of the run and then removes it from the logs, so note it down.
**Change it immediately after first login.** If it is lost, run
`rustdesk-api reset-admin-pwd <password>` from `/var/lib/rustdesk-api`. Optional GitHub/Google/OIDC/LDAP login can be configured
afterward from the admin console itself.

Two-factor sign-in is set up under **My > Security** in the console. If the
authenticator and the recovery codes are both lost, turn it off on the server:

```bash
cd /var/lib/rustdesk-api && sudo rustdesk-api disable-2fa admin
```

## Rollback behavior

`update.sh` takes a backup first, and keeps a copy of the old hbbs/hbbr
binaries and of the rustdesk-api binary and built frontend, independently for
each component. After an upgrade each service has to pass a health check: the
same process has to stay active and answer on its port (`/api/version` for the
API) several times in a row. If it does not, the previous files are restored.
The database is not rewound automatically; `update.sh` prints the restore
command in case the previous version needs it.

## Backups

`install.sh` and `update.sh` install `rustdesk-backup` with a nightly timer.
Archives go to `/var/backups/rustdesk` (root only, the newest 14 are kept) and
hold the key pair, both SQLite databases, the API config and the service units.
A MySQL or PostgreSQL database is not included.

```bash
sudo rustdesk-backup
```

```bash
sudo rustdesk-backup list
```

```bash
sudo rustdesk-backup restore /var/backups/rustdesk/<file>.tar.gz
```

The archives contain the server's private key. Copy them off the machine now
and then, and protect the copies.

## Relay key

hbbr is started with `-k _`, so it only relays for clients that have the
server's public key. `update.sh` adds this to an existing install unless hbbs
was given a custom key. An hbbr unit that already passes `-k` is left alone.

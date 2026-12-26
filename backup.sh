#!/bin/bash
#
# backup.sh - Backs up and restores the RustDesk server's keys, databases and
# configuration. Standalone on purpose: the nightly timer runs an installed copy
# of this file as root, so it must not depend on anything from the network.
#
# Usage:
#   backup.sh                      Create a backup
#   backup.sh list                 List backups, newest first
#   backup.sh restore <file> [-y]  Restore a backup (stops and restarts services)
#
# Environment:
#   RUSTDESK_BACKUP_DIR   default /var/backups/rustdesk
#   RUSTDESK_BACKUP_KEEP  how many backups to keep, default 14
#
# The archives contain the server's private key. Keep them as protected as the
# server itself, and copy them off this machine now and then.

set -euo pipefail
umask 077

SERVER_DIR="${RUSTDESK_INSTALL_DIR:-/var/lib/rustdesk-server}"
API_DIR="${RUSTDESK_API_INSTALL_DIR:-/var/lib/rustdesk-api}"
UNIT_DIR="${RUSTDESK_UNIT_DIR:-/etc/systemd/system}"
NGINX_DIR="${RUSTDESK_NGINX_DIR:-/etc/nginx}"
BACKUP_DIR="${RUSTDESK_BACKUP_DIR:-/var/backups/rustdesk}"
KEEP="${RUSTDESK_BACKUP_KEEP:-14}"
SERVICES="rustdesk-hbbs.service rustdesk-hbbr.service rustdesk-api.service"

STAGE=""
cleanup() { [ -z "$STAGE" ] || rm -rf "$STAGE"; }
trap cleanup EXIT

fail() { echo "backup.sh: $*" >&2; exit 1; }

# The services that are actually installed (the API is optional).
installed_services() {
    local s
    for s in $SERVICES; do
        if [ -f "$UNIT_DIR/$s" ]; then
            printf '%s ' "$s"
        fi
    done
}

# Everything worth keeping, one path per line. Symlinks are skipped: the service
# user can write to these directories, and root must not follow its links.
list_sources() {
    local f
    for f in \
        "$SERVER_DIR/id_ed25519" "$SERVER_DIR/id_ed25519.pub" \
        "$SERVER_DIR/db_v2.sqlite3" "$SERVER_DIR/.env" \
        "$API_DIR/conf/config.yaml" "$API_DIR"/data/*.db \
        "$UNIT_DIR/rustdesk-hbbs.service" "$UNIT_DIR/rustdesk-hbbr.service" \
        "$UNIT_DIR/rustdesk-api.service" \
        "$NGINX_DIR/sites-available/rustdesk.conf" "$NGINX_DIR/conf.d/rustdesk.conf"; do
        if [ -f "$f" ] && [ ! -L "$f" ]; then
            echo "$f"
        fi
    done
}

# Consistent copy of a database that may be in use.
copy_database() {
    if command -v sqlite3 >/dev/null 2>&1; then
        sqlite3 "$1" ".timeout 10000" ".backup '$2'"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I -c 'import sqlite3, sys
source = sqlite3.connect(sys.argv[1], timeout=10)
target = sqlite3.connect(sys.argv[2])
source.backup(target)
target.close()' "$1" "$2"
    else
        fail "neither sqlite3 nor python3 is installed; install sqlite3"
    fi
}

create_backup() {
    local sources source target name n=1
    sources=$(list_sources)
    [ -n "$sources" ] || fail "nothing to back up (is RustDesk installed?)"

    install -d -m 700 "$BACKUP_DIR"
    STAGE=$(mktemp -d "$BACKUP_DIR/.stage.XXXXXX")
    while IFS= read -r source; do
        target="$STAGE$source"
        mkdir -p "$(dirname "$target")"
        case "$source" in
            *.sqlite3|*.db)
                copy_database "$source" "$target" || fail "could not copy $source"
                chown --reference="$source" "$target"
                chmod --reference="$source" "$target"
                ;;
            *)
                cp -p "$source" "$target"
                ;;
        esac
    done <<< "$sources"

    name="rustdesk-$(date +%Y%m%d-%H%M%S)"
    while [ -e "$BACKUP_DIR/$name-$n.tar.gz" ]; do n=$((n + 1)); done
    name="$name-$n.tar.gz"
    tar -C "$STAGE" -czf "$BACKUP_DIR/.$name.part" .
    mv "$BACKUP_DIR/.$name.part" "$BACKUP_DIR/$name"
    rm -rf "$STAGE"
    STAGE=""

    if grep -Eq '^[[:space:]]*type:[[:space:]]*"?(mysql|postgresql)' "$API_DIR/conf/config.yaml" 2>/dev/null; then
        echo "backup.sh: the API database is not SQLite; it is NOT in this backup, dump it separately." >&2
    fi

    find "$BACKUP_DIR" -maxdepth 1 -name 'rustdesk-*.tar.gz' -printf '%T@ %p\n' |
        sort -rn | tail -n "+$((KEEP + 1))" | cut -d' ' -f2- |
        while IFS= read -r source; do rm -f -- "$source"; done

    echo "$BACKUP_DIR/$name"
}

restore_backup() {
    local archive="$1" assume_yes="${2:-}" entry dest restore_dir reply
    [ -f "$archive" ] || fail "no such backup: $archive"

    if [ "$assume_yes" != "-y" ]; then
        read -r -p "Replace the current keys, databases and configuration with $archive? Type yes: " reply
        [ "$reply" = "yes" ] || fail "cancelled"
    fi

    # Unpack first: making the safety backup below may rotate old archives away.
    install -d -m 700 "$BACKUP_DIR"
    restore_dir=$(mktemp -d "$BACKUP_DIR/.restore.XXXXXX")
    tar -xzpf "$archive" -C "$restore_dir" || { rm -rf "$restore_dir"; fail "cannot read $archive"; }

    echo "Backing up the current state first..."
    # A separate process, so that set -e still applies to every step of it.
    bash "${BASH_SOURCE[0]}" create || { rm -rf "$restore_dir"; fail "could not back up the current state; nothing was changed"; }

    # shellcheck disable=SC2046
    systemctl stop $(installed_services) 2>/dev/null || true

    while IFS= read -r entry; do
        dest="${entry#"$restore_dir"}"
        # Only paths this script itself writes.
        case "$dest" in
            "$SERVER_DIR"/*|"$API_DIR"/conf/*|"$API_DIR"/data/*|"$UNIT_DIR"/rustdesk-*|"$NGINX_DIR"/*) ;;
            *) echo "backup.sh: skipping unexpected path $dest" >&2; continue ;;
        esac
        if [ -L "$(dirname "$dest")" ]; then
            echo "backup.sh: skipping $dest, its directory is a symlink" >&2
            continue
        fi
        mkdir -p "$(dirname "$dest")"
        # Stale journals would be replayed over the restored database.
        case "$dest" in
            *.sqlite3|*.db) rm -f -- "$dest-wal" "$dest-shm" "$dest-journal" ;;
        esac
        rm -f -- "$dest"
        cp -p "$entry" "$dest"
        echo "restored $dest"
    done < <(find "$restore_dir" -type f)
    rm -rf "$restore_dir"

    systemctl daemon-reload
    # shellcheck disable=SC2046
    systemctl start $(installed_services) || fail "files restored, but a service did not start; check: journalctl -u rustdesk-hbbs -u rustdesk-hbbr -u rustdesk-api"
    echo "Restore complete."
}

case "${1:-create}" in
    create)
        [ "$(id -u)" -eq 0 ] || [ -n "${RUSTDESK_BACKUP_DIR:-}" ] || fail "run as root"
        create_backup
        ;;
    list)
        ls -1t "$BACKUP_DIR"/rustdesk-*.tar.gz 2>/dev/null || echo "No backups in $BACKUP_DIR."
        ;;
    restore)
        [ "$(id -u)" -eq 0 ] || [ -n "${RUSTDESK_BACKUP_DIR:-}" ] || fail "run as root"
        [ -n "${2:-}" ] || fail "usage: backup.sh restore <file> [-y]"
        restore_backup "$2" "${3:-}"
        ;;
    -h|--help)
        sed -n '2,19p' "$0" | sed -E 's/^# ?//'
        ;;
    *)
        fail "unknown command: $1 (create, list, restore)"
        ;;
esac

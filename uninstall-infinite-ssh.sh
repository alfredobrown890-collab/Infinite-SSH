#!/usr/bin/env bash
# Conservative uninstaller for the Infinite-SSH setup.
# Requires Bash, root, systemd, and tar.
# Makes a backup before removing known tunnel-specific files.

set -Eeuo pipefail

readonly BACKUP_DIR="/root/infinite-ssh-uninstall-backup-$(date +%Y%m%d-%H%M%S)"

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo "Run this script as root (for example: sudo bash $0)." >&2
    exit 1
fi

if ! command -v systemctl >/dev/null 2>&1; then
    echo "systemctl was not found. This uninstaller requires a systemd-based Linux server." >&2
    exit 1
fi

if ! command -v tar >/dev/null 2>&1; then
    echo "tar is required to back up configuration before removal." >&2
    exit 1
fi

cat <<'NOTICE'
This will stop and remove Infinite-SSH/Xray-related services and files,
including /etc/xray and /var/lib/scrz-prem.

It will NOT uninstall shared packages, change SSH/PAM settings, reset
firewall rules, remove nginx, or delete your ACME account/certificates.
NOTICE

printf '\nA backup will be written to: %s\n' "$BACKUP_DIR"
read -r -p 'Type UNINSTALL to continue: ' confirmation
if [[ "$confirmation" != "UNINSTALL" ]]; then
    echo "Cancelled; no changes made."
    exit 0
fi

mkdir -p "$BACKUP_DIR"

# Back up known script data and system files this setup may have changed.
backup_paths=(
    etc/xray
    var/lib/scrz-prem
    etc/nginx/nginx.conf
    etc/nginx/conf.d/xray.conf
    etc/nginx/conf.d/vps.conf
    etc/systemd/system/xray.service
    etc/systemd/system/xray.service.d
    etc/systemd/system/ws-stunnel.service
    etc/systemd/system/stunnel5.service
    etc/init.d/stunnel5
    etc/default/dropbear
    etc/ssh/sshd_config
    etc/pam.d/common-password
    etc/issue.net
    etc/rc.local
    etc/rc-local.service
    etc/systemd/system/rc-local.service
    etc/profile
    root/.profile
    etc/sysctl.conf
    etc/modules-load.d/modules.conf
    etc/crontab
    etc/cron.d
    var/spool/cron
    usr/local/bin/ssl_renew.sh
    usr/local/bin/xray
    usr/local/bin/ws-stunnel
    usr/bin/badvpn-udpgw
    usr/bin/stunnel5
    usr/local/ddos
    usr/local/sbin/ddos
)

existing_paths=()
for path in "${backup_paths[@]}"; do
    if [[ -e "/$path" || -L "/$path" ]]; then
        existing_paths+=("$path")
    fi
done

if ((${#existing_paths[@]})); then
    tar -C / -czf "$BACKUP_DIR/config-backup.tar.gz" -- "${existing_paths[@]}"
    echo "Configuration backup created: $BACKUP_DIR/config-backup.tar.gz"
else
    echo "No listed configuration files were found to back up."
fi

# Stop and disable only services associated with the tunnel setup.
for unit in xray.service ws-stunnel.service stunnel5.service dropbear.service; do
    if systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep -q "^${unit}"; then
        systemctl disable --now "$unit" 2>/dev/null || true
    else
        systemctl stop "$unit" 2>/dev/null || true
    fi
done

# Stop BadVPN screen sessions started by this setup, if screen is available.
if command -v screen >/dev/null 2>&1; then
    while IFS= read -r session; do
        [[ -n "$session" ]] || continue
        screen -S "$session" -X quit 2>/dev/null || true
    done < <(screen -ls 2>/dev/null | awk '/badvpn/ {print $1}')
fi

systemctl daemon-reload || true

# Remove known custom unit/config files and script data.
# nginx itself and its configuration are intentionally preserved.
remove_paths=(
    /etc/systemd/system/xray.service
    /etc/systemd/system/xray.service.d
    /etc/systemd/system/ws-stunnel.service
    /etc/systemd/system/stunnel5.service
    /etc/init.d/stunnel5
    /usr/local/bin/ssl_renew.sh
    /usr/local/bin/xray
    /usr/local/bin/ws-stunnel
    /usr/bin/badvpn-udpgw
    /etc/stunnel5
    /etc/xray
    /var/lib/scrz-prem
    /var/log/xray
    /usr/local/ddos
    /usr/local/sbin/ddos
)

for path in "${remove_paths[@]}"; do
    if [[ -e "$path" || -L "$path" ]]; then
        rm -rf -- "$path"
        echo "Removed $path"
    fi
done

# Remove helper scripts installed by the setup into /usr/bin.
# Do not remove generic commands such as update, restart, dns, or backup.
helper_names=(
    add-ws add-ssws add-socks add-vless add-tr add-trgo
    autoreboot tendang clearlog running cek-trafik cek-speed
    cek-bandwidth cek-ram limit-speed menu-vless menu-vmess
    menu-socks menu-ss menu-trojan menu-trgo menu-ssh
    menu-bckp menu usernew wbm xp netf bbr
)

for name in "${helper_names[@]}"; do
    path="/usr/bin/$name"
    if [[ -f "$path" ]]; then
        rm -f -- "$path"
        echo "Removed $path"
    fi
done

# Remove cron drop-ins that the installer created.
rm -f -- /etc/cron.d/xp_otm /etc/cron.d/cl_otm

systemctl daemon-reload || true

echo
echo "Uninstall completed."
echo "Backup: $BACKUP_DIR"
echo
echo "Review SSH, firewall, nginx, cron, and system settings manually if you"
echo "want to revert installer changes. They were left untouched to avoid"
echo "breaking remote access or affecting unrelated services."

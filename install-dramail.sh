#!/usr/bin/env bash
set -euo pipefail
# Bản 1.18.0 có themes và icon 3D
VERSION="1.18.0"
TAG="dramail"
DEB_NAME="dramail_${VERSION}_amd64.deb"
DEB_URL="https://github.com/longnguyen2026/dramail/releases/download/${TAG}/${DEB_NAME}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dramail-install.XXXXXX")"
TMP_DEB="${TMP_DIR}/${DEB_NAME}"

log_info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
log_warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
log_ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
log_err()  { echo -e "\033[1;31m[ERR]\033[0m $*" >&2; }

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

ask_yes_no() {
    local prompt="$1"
    local ans=""
    if [[ -r /dev/tty ]]; then
        read -r -p "$prompt [y/N]: " ans </dev/tty
    else
        read -r -p "$prompt [y/N]: " ans || true
    fi
    [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]
}

refresh_desktop_caches() {
    if command -v update-desktop-database >/dev/null 2>&1; then
        sudo update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        sudo gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
    fi
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    elif command -v kbuildsycoca5 >/dev/null 2>&1; then
        kbuildsycoca5 --noincremental >/dev/null 2>&1 || true
    fi
}

detect_installed() {
    INSTALLED_PKGS=()
    INSTALLED_BINS=()

    while IFS=$'\t' read -r pkg ver; do
        [[ -n "$pkg" ]] && INSTALLED_PKGS+=("${pkg}:${ver}")
    done < <(dpkg-query -W -f='${Status}\t${Package}\t${Version}\n' 'dramail*' 'mailcraft*' 2>/dev/null \
        | awk -F'\t' '$1 == "install ok installed" {print $2 "\t" $3}')

    for bin_path in /usr/bin/dramail /usr/local/bin/dramail /usr/bin/mailcraft /usr/local/bin/mailcraft; do
        if [[ -e "$bin_path" ]]; then
            INSTALLED_BINS+=("$bin_path")
        fi
    done
}

remove_installed() {
    if pgrep -x "dramail" >/dev/null 2>&1 || pgrep -x "mailcraft" >/dev/null 2>&1; then
        log_warn "Ứng dụng Dramail đang chạy."
        if ask_yes_no "Đóng ứng dụng đang chạy trước khi gỡ?"; then
            pkill -x "dramail" 2>/dev/null || true
            pkill -x "mailcraft" 2>/dev/null || true
            sleep 1
        else
            log_err "Vui lòng đóng ứng dụng trước rồi chạy lại script."
            exit 1
        fi
    fi

    if (( ${#INSTALLED_PKGS[@]} > 0 )); then
        local pkg_names=()
        for item in "${INSTALLED_PKGS[@]}"; do
            pkg_names+=("${item%%:*}")
        done
        log_info "Đang gỡ: ${pkg_names[*]}..."
        sudo apt-get remove -y "${pkg_names[@]}"
    fi

    for bin_path in /usr/local/bin/dramail /usr/local/bin/mailcraft; do
        if [[ -e "$bin_path" ]] && ! dpkg -S "$bin_path" >/dev/null 2>&1; then
            sudo rm -f "$bin_path"
        fi
    done

    refresh_desktop_caches
    log_ok "Đã gỡ bản cũ."
}

ARCH="$(dpkg --print-architecture)"
if [[ "$ARCH" != "amd64" ]]; then
    log_err "Chỉ hỗ trợ kiến trúc amd64 (hiện tại: ${ARCH})."
    exit 1
fi

DISTRO_NAME="Linux"
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    DISTRO_NAME="${PRETTY_NAME:-$NAME}"
fi
log_info "Hệ điều hành: ${DISTRO_NAME} (${ARCH})"

detect_installed
if (( ${#INSTALLED_PKGS[@]} > 0 || ${#INSTALLED_BINS[@]} > 0 )); then
    log_warn "Phát hiện đã cài đặt:"
    for item in "${INSTALLED_PKGS[@]}"; do
        echo "  - Gói DEB: ${item%%:*} (${item#*:})"
    done
    for b in "${INSTALLED_BINS[@]}"; do
        echo "  - Binary: ${b}"
    done

    if ask_yes_no "Gỡ các phiên bản đã cài này không?"; then
        remove_installed
    else
        log_info "Giữ nguyên bản hiện tại."
    fi
else
    log_info "Chưa cài đặt Dramail."
fi

if ! ask_yes_no "Tải và cài đặt mới Dramail ${VERSION} không?"; then
    log_info "Đã hủy."
    exit 0
fi

log_info "Đang tải ${DEB_NAME}..."
if command -v curl >/dev/null 2>&1; then
    curl -fL --progress-bar "$DEB_URL" -o "$TMP_DEB"
elif command -v wget >/dev/null 2>&1; then
    wget -q --show-progress "$DEB_URL" -O "$TMP_DEB"
else
    log_err "Cần cài curl hoặc wget."
    exit 1
fi

log_info "Đang cài đặt ${DEB_NAME}..."
sudo apt-get update -qq
sudo apt-get install -y "$TMP_DEB"
refresh_desktop_caches

log_ok "Hoàn tất! Gõ 'dramail' hoặc mở từ menu ứng dụng."

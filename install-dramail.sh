#!/usr/bin/env bash
set -euo pipefail

VERSION="0.18.0"
TAG="dramail"
DEB_NAME="dramail_${VERSION}_amd64.deb"
DEB_URL="https://github.com/longnguyen2026/dramail/releases/download/${TAG}/${DEB_NAME}"
EXPECTED_SHA256="3d7f327104a9ef4e8a323ae1f528"
TMP_DEB="/tmp/${DEB_NAME}"

log_info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
log_ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
log_err()  { echo -e "\033[1;31m[ERR]\033[0m $*" >&2; }

cleanup() {
    rm -f "$TMP_DEB"
}
trap cleanup EXIT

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

if [[ "${1:-}" == "--uninstall" || "${1:-}" == "remove" ]]; then
    log_info "Đang gỡ gói dramail..."
    sudo apt-get remove -y dramail || true
    refresh_desktop_caches
    log_ok "Đã gỡ dramail."
    exit 0
fi

# 1. Kiểm tra kiến trúc CPU
ARCH="$(dpkg --print-architecture)"
if [[ "$ARCH" != "amd64" ]]; then
    log_err "Gói hiện chỉ hỗ trợ kiến trúc amd64 (máy hiện tại: ${ARCH})."
    exit 1
fi

# 2. Nhận diện hệ điều hành (Kubuntu / Ubuntu / Linux Mint)
DISTRO_NAME="Linux"
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    DISTRO_NAME="${PRETTY_NAME:-$NAME}"
fi
log_info "Hệ điều hành: ${DISTRO_NAME} (${ARCH})"

# 3. Tải gói .deb về /tmp
log_info "Đang tải ${DEB_NAME} từ GitHub Releases (tag: ${TAG})..."
if command -v curl >/dev/null 2>&1; then
    curl -fL --progress-bar "$DEB_URL" -o "$TMP_DEB"
elif command -v wget >/dev/null 2>&1; then
    wget -q --show-progress "$DEB_URL" -O "$TMP_DEB"
else
    log_err "Cần cài curl hoặc wget trước khi chạy script."
    exit 1
fi

# 4. Đối chiếu tiền tố SHA-256 khớp với bản trên GitHub Release
ACTUAL_SHA256="$(sha256sum "$TMP_DEB" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "${EXPECTED_SHA256}"* ]]; then
    log_err "Sai lệch SHA-256! Nhận được: ${ACTUAL_SHA256}"
    exit 1
fi
log_ok "Kiểm tra SHA-256 hợp lệ (${ACTUAL_SHA256:0:16}...)."

# 5. Cài đặt qua apt từ /tmp (tránh cảnh báo quyền _apt)
log_info "Đang cài đặt ${DEB_NAME}..."
sudo apt-get update -qq
sudo apt-get install -y "$TMP_DEB"

# 6. Làm mới menu & icon cho Kubuntu (KDE) và Linux Mint (Cinnamon/MATE/Xfce)
refresh_desktop_caches

log_ok "Đã cài xong Dramail ${VERSION}! Chạy lệnh 'dramail' hoặc mở từ menu ứng dụng."

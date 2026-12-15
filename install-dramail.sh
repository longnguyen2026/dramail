#!/usr/bin/env bash
set -euo pipefail

VERSION="0.18.0"
DEB_NAME="dramail_${VERSION}_amd64.deb"
SHA_NAME="${DEB_NAME}.sha256"
BASE_URL="https://github.com/longnguyen2026/dramail/releases/download/v${VERSION}"
TMP_DEB="/tmp/${DEB_NAME}"
TMP_SHA="/tmp/${SHA_NAME}"

log_info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
log_ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
log_err()  { echo -e "\033[1;31m[ERR]\033[0m $*" >&2; }

cleanup() {
    rm -f "$TMP_DEB" "$TMP_SHA"
}
trap cleanup EXIT

uninstall_dramail() {
    log_info "Đang gỡ gói dramail..."
    sudo apt-get remove -y dramail || true
    refresh_desktop_caches
    log_ok "Đã gỡ dramail."
    exit 0
}

refresh_desktop_caches() {
    if command -v update-desktop-database >/dev/null 2>&1; then
        sudo update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        sudo gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
    fi
    # Làm mới cache biểu tượng KDE/Kubuntu nếu có
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    elif command -v kbuildsycoca5 >/dev/null 2>&1; then
        kbuildsycoca5 --noincremental >/dev/null 2>&1 || true
    fi
}

if [[ "${1:-}" == "--uninstall" || "${1:-}" == "remove" ]]; then
    uninstall_dramail
fi

# 1. Kiểm tra kiến trúc CPU
ARCH="$(dpkg --print-architecture)"
if [[ "$ARCH" != "amd64" ]]; then
    log_err "Gói hiện chỉ hỗ trợ kiến trúc amd64 (máy hiện tại: ${ARCH})."
    exit 1
fi

# 2. Nhận diện bản phân phối (Kubuntu / Ubuntu / Linux Mint)
DISTRO_ID="unknown"
DISTRO_NAME="Linux"
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    DISTRO_ID="${ID:-unknown}"
    DISTRO_NAME="${PRETTY_NAME:-$NAME}"
fi
log_info "Hệ điều hành phát hiện: ${DISTRO_NAME} (${DISTRO_ID}, ${ARCH})"

# 3. Kiểm tra công cụ tải về
if command -v curl >/dev/null 2>&1; then
    DL_CMD=(curl -fL --progress-bar)
elif command -v wget >/dev/null 2>&1; then
    DL_CMD=(wget -q --show-progress -O)
else
    log_err "Cần cài curl hoặc wget trước khi chạy script."
    exit 1
fi

# 4. Tải gói .deb và tệp .sha256 về /tmp
log_info "Đang tải ${DEB_NAME} từ GitHub Releases..."
if [[ "${DL_CMD[0]}" == "curl" ]]; then
    "${DL_CMD[@]}" "${BASE_URL}/${DEB_NAME}" -o "$TMP_DEB"
    if "${DL_CMD[@]}" "${BASE_URL}/${SHA_NAME}" -o "$TMP_SHA" 2>/dev/null; then
        log_info "Đang kiểm tra mã SHA-256..."
        (cd /tmp && sha256sum -c "$SHA_NAME")
        log_ok "Kiểm tra SHA-256 hợp lệ."
    else
        log_info "Không tìm thấy file .sha256 trên release, bỏ qua bước đối chiếu hash."
    fi
else
    wget -q --show-progress "${BASE_URL}/${DEB_NAME}" -O "$TMP_DEB"
    if wget -q "${BASE_URL}/${SHA_NAME}" -O "$TMP_SHA" 2>/dev/null; then
        (cd /tmp && sha256sum -c "$SHA_NAME")
    fi
fi

# 5. Cài đặt gói .deb qua apt (dùng /tmp để tránh cảnh báo quyền _apt)
log_info "Đang cài đặt ${DEB_NAME}..."
sudo apt-get update -qq
sudo apt-get install -y "$TMP_DEB"

# 6. Cập nhật cache menu & icon cho cả Kubuntu và Linux Mint
refresh_desktop_caches

log_ok "Cài đặt hoàn tất! Bạn có thể mở 'Dramail' từ menu ứng dụng hoặc chạy lệnh: dramail"

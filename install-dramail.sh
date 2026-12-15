#!/usr/bin/env bash
set -euo pipefail

VERSION="0.18.0"
TAG="dramail"
DEB_NAME="dramail_${VERSION}_amd64.deb"
DEB_URL="https://github.com/longnguyen2026/dramail/releases/download/${TAG}/${DEB_NAME}"
EXPECTED_SHA256="3d7f327104a9ef4e8a323ae1f528"
TMP_DEB="/tmp/${DEB_NAME}"

log_info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
log_warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
log_ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
log_err()  { echo -e "\033[1;31m[ERR]\033[0m $*" >&2; }

cleanup() {
    rm -f "$TMP_DEB"
}
trap cleanup EXIT

# Hàm hỏi xác nhận [y/N], hoạt động cả khi chạy trực tiếp lẫn chạy qua curl | bash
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

# Tìm các gói .deb và tệp thực thi đã cài trên hệ thống
detect_installed() {
    INSTALLED_PKGS=()
    INSTALLED_BINS=()

    # Quét các gói deb tên dramail hoặc mailcraft* đang ở trạng thái đã cài (ii)
    while IFS=$'\t' read -r pkg ver; do
        [[ -n "$pkg" ]] && INSTALLED_PKGS+=("${pkg}:${ver}")
    done < <(dpkg-query -W -f='${Status}\t${Package}\t${Version}\n' 'dramail*' 'mailcraft*' 2>/dev/null \
        | awk -F'\t' '$1 == "install ok installed" {print $2 "\t" $3}')

    # Kiểm tra các đường dẫn binary thủ công (nếu có)
    for bin_path in /usr/bin/dramail /usr/local/bin/dramail /usr/bin/mailcraft /usr/local/bin/mailcraft; do
        if [[ -e "$bin_path" ]]; then
            INSTALLED_BINS+=("$bin_path")
        fi
    done
}

remove_installed() {
    # Kiểm tra tiến trình đang chạy trước khi gỡ
    if pgrep -x "dramail" >/dev/null 2>&1 || pgrep -x "mailcraft" >/dev/null 2>&1; then
        log_warn "Ứng dụng Dramail/MailCraft đang chạy."
        if ask_yes_no "Bạn có muốn đóng ứng dụng đang chạy trước khi gỡ không?"; then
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
        log_info "Đang gỡ các gói: ${pkg_names[*]}..."
        sudo apt-get remove -y "${pkg_names[@]}"
    fi

    # Xóa binary cài tay ngoài quản lý của dpkg (nếu còn sót)
    for bin_path in /usr/local/bin/dramail /usr/local/bin/mailcraft; do
        if [[ -e "$bin_path" ]] && ! dpkg -S "$bin_path" >/dev/null 2>&1; then
            sudo rm -f "$bin_path"
        fi
    done

    refresh_desktop_caches
    log_ok "Đã gỡ xong phiên bản cũ."
}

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

# 3. Kiểm tra các phiên bản Dramail / MailCraft đã cài đặt
detect_installed

if (( ${#INSTALLED_PKGS[@]} > 0 || ${#INSTALLED_BINS[@]} > 0 )); then
    log_warn "Phát hiện đã cài đặt trên máy:"
    for item in "${INSTALLED_PKGS[@]}"; do
        echo "  - Gói DEB: ${item%%:*} (phiên bản ${item#*:})"
    done
    for b in "${INSTALLED_BINS[@]}"; do
        echo "  - Tệp thực thi: ${b}"
    done

    if ask_yes_no "Bạn có muốn gỡ các phiên bản đã cài này không?"; then
        remove_installed
    else
        log_info "Giữ nguyên phiên bản hiện tại (không gỡ)."
    fi
else
    log_info "Chưa phát hiện phiên bản Dramail/MailCraft nào trên máy."
fi

# 4. Hỏi có cài bản mới hay không
if ! ask_yes_no "Bạn có muốn tải và cài đặt mới Dramail ${VERSION} không?"; then
    log_info "Đã hủy cài đặt bản mới. Kết thúc."
    exit 0
fi

# 5. Tải gói .deb về /tmp
log_info "Đang tải ${DEB_NAME} từ GitHub Releases (tag: ${TAG})..."
if command -v curl >/dev/null 2>&1; then
    curl -fL --progress-bar "$DEB_URL" -o "$TMP_DEB"
elif command -v wget >/dev/null 2>&1; then
    wget -q --show-progress "$DEB_URL" -O "$TMP_DEB"
else
    log_err "Cần cài curl hoặc wget trước khi chạy script."
    exit 1
fi

# 6. Đối chiếu SHA-256
ACTUAL_SHA256="$(sha256sum "$TMP_DEB" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "${EXPECTED_SHA256}"* ]]; then
    log_err "Sai lệch SHA-256! Nhận được: ${ACTUAL_SHA256}"
    exit 1
fi
log_ok "Kiểm tra SHA-256 hợp lệ (${ACTUAL_SHA256:0:16}...)."

# 7. Cài đặt qua apt từ /tmp (tránh cảnh báo quyền _apt)
log_info "Đang cài đặt ${DEB_NAME}..."
sudo apt-get update -qq
sudo apt-get install -y "$TMP_DEB"

# 8. Làm mới cache menu & icon cho Kubuntu (KDE) và Linux Mint (Cinnamon/MATE/Xfce)
refresh_desktop_caches

log_ok "Đã cài xong Dramail ${VERSION}! Chạy lệnh 'dramail' hoặc mở từ menu ứng dụng."

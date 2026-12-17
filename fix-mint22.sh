#!/usr/bin/env bash
set -euo pipefail

BACKUP_SRC="${1:-}"
WORK_DIR="${HOME}/Documents"
SRC_DIR="${WORK_DIR}/dramail-source"
DEB_FILE="${SRC_DIR}/build-deb/dramail_0.18.0_amd64.deb"

echo -e "\033[1;34m[1/5]\033[0m Kiểm tra môi trường, glibc và toolchain Rust..."
ldd --version | head -n 1 || true
mkdir -p "$WORK_DIR"

if ! python3 -c "import PyQt6.QtCore" >/dev/null 2>&1; then
    echo -e "\033[1;33m[INFO]\033[0m Cài đặt python3-pyqt6 cho overlay linh vật..."
    sudo apt-get update -qq
    sudo apt-get install -y python3-pyqt6
fi

if ! command -v cargo >/dev/null 2>&1 || ! command -v rustc >/dev/null 2>&1; then
    echo -e "\033[1;33m[INFO]\033[0m Chưa có cargo/rustc, đang cài rustup..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
fi
if [[ -f "${HOME}/.cargo/env" ]]; then
    # shellcheck disable=SC1091
    source "${HOME}/.cargo/env"
fi

echo -e "\033[1;34m[2/5]\033[0m Tìm và giải nén mã nguồn backup..."
if [[ -z "$BACKUP_SRC" ]]; then
    BACKUP_SRC="$(ls -1t "${WORK_DIR}"/dramail-source-backup-*.tar.gz "${HOME}/Downloads"/dramail-source-backup-*.tar.gz 2>/dev/null | head -n 1 || true)"
fi
if [[ -n "$BACKUP_SRC" && -f "$BACKUP_SRC" ]]; then
    tar -xzvf "$BACKUP_SRC" -C "$WORK_DIR"
elif [[ ! -d "$SRC_DIR" ]]; then
    echo -e "\033[1;31m[LỖI]\033[0m Thiếu file dramail-source-backup-*.tar.gz và thư mục $SRC_DIR" >&2
    exit 1
fi

echo -e "\033[1;34m[3/5]\033[0m Build lại binary khớp glibc của máy và đóng gói .deb..."
cd "$SRC_DIR"
chmod +x build_dramil.sh
./build_dramil.sh

echo -e "\033[1;34m[4/5]\033[0m Cài đè gói .deb mới và làm mới cache..."
pkill -x "dramail" 2>/dev/null || true
pkill -x "mailcraft" 2>/dev/null || true
sudo apt-get update -qq
sudo apt-get install -y --reinstall "$DEB_FILE"
sudo gtk-update-icon-cache -f -t /usr/share/icons/hicolor 2>/dev/null || true

echo -e "\033[1;34m[5/5]\033[0m Đảm bảo cấu hình linh vật mặc định (~/.config/dramail/pet.conf)..."
mkdir -p "${HOME}/.config/dramail"
if [[ ! -f "${HOME}/.config/dramail/pet.conf" ]]; then
    printf "mode=dog\n" > "${HOME}/.config/dramail/pet.conf"
fi

echo -e "\033[1;32m[HOÀN TẤT]\033[0m Đã fix xong cho Linux Mint 22.3 (glibc + PyQt6 + pet.conf)."

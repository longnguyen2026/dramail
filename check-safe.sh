#!/usr/bin/env bash
# LONG PRO SOURCE AUDIT 2.0
# Read-only source security review for Linux projects (Rust / JS / Python / DEB).
# No source files are modified. Network-based checks are OFF unless --online is supplied.

set -u
set -o pipefail
umask 077

VERSION="2.0"
TARGET_DIR=""
ALLOW_BROAD=0
REPORT_DIR=""
ONLINE=0
RUN_CARGO_CHECK=0
MAX_FILE_MB=25
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
ISSUES=0
WARNINGS=0
INFO=0
REPORT=""
HTML_REPORT=""
TMP_DIR=""

usage() {
    cat <<'EOF'
LONG PRO SOURCE AUDIT 2.0

Usage:
  ./audit-source.sh [source_directory] [options]

Options:
  --out DIR       Thư mục lưu báo cáo (mặc định: <source>/.audit-reports)
  --online        Cho phép cargo audit / cargo check truy cập mạng khi cần
  --cargo-check   Chạy cargo check --offline (không tự chuyển sang online)
  --max-file-mb N Bỏ qua file lớn hơn N MB khi quét nội dung (mặc định 25)
  --allow-broad  Cho phép quét HOME / /home / (không khuyến nghị)
  -h, --help      Hiển thị trợ giúp

Ví dụ:
  ./audit-source.sh ~/Documents/Dramail
  ./audit-source.sh . --out ./audit-reports
  ./audit-source.sh . --online --cargo-check

Lưu ý:
  - Chỉ phân tích, không tự sửa/xóa source.
  - Mặc định không gửi mã nguồn ra Internet.
  - Kết quả là đánh giá hỗ trợ, không thể chứng minh tuyệt đối source sạch mã độc.
EOF
}

while (($#)); do
    case "$1" in
        --out) [[ $# -ge 2 ]] || { echo "Thiếu tham số cho --out"; exit 2; }; REPORT_DIR="$2"; shift 2 ;;
        --online) ONLINE=1; shift ;;
        --cargo-check) RUN_CARGO_CHECK=1; shift ;;
        --max-file-mb) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || { echo "Giá trị --max-file-mb không hợp lệ"; exit 2; }; MAX_FILE_MB="$2"; shift 2 ;;
        --allow-broad) ALLOW_BROAD=1; shift ;;
        -h|--help) usage; exit 0 ;;
        --*) echo "Tùy chọn không hợp lệ: $1"; usage; exit 2 ;;
        *) if [[ -n "$TARGET_DIR" ]]; then echo "Chỉ định nhiều thư mục source không được hỗ trợ."; exit 2; fi; TARGET_DIR="$1"; shift ;;
    esac
done

if [[ -z "$TARGET_DIR" ]]; then
    echo "[LỖI] Bạn phải chỉ định thư mục source cần kiểm tra."
    echo "Ví dụ: $0 ~/Documents/Dramail"
    echo "Script sẽ không tự mặc định quét thư mục hiện tại nữa."
    exit 2
fi

if [[ ! -d "$TARGET_DIR" ]]; then
    echo "[LỖI] Thư mục không tồn tại: $TARGET_DIR" >&2
    exit 1
fi

TARGET_DIR="$(cd "$TARGET_DIR" && pwd -P)" || exit 1
if [[ $ALLOW_BROAD -ne 1 && ( "$TARGET_DIR" == "/" || "$TARGET_DIR" == "/home" || "$TARGET_DIR" == "$HOME" ) ]]; then
    echo "[CHẶN] Bạn đang chọn thư mục quá rộng: $TARGET_DIR"
    echo "Hãy chỉ định thư mục dự án, ví dụ: $HOME/Documents/Dramail"
    echo "Nếu thực sự muốn quét phạm vi rộng, thêm --allow-broad (không khuyến nghị)."
    exit 2
fi
REPORT_DIR="${REPORT_DIR:-$TARGET_DIR/.audit-reports}"
mkdir -p "$REPORT_DIR" || { echo "[LỖI] Không tạo được thư mục báo cáo: $REPORT_DIR"; exit 1; }
REPORT="$REPORT_DIR/source-audit-$TIMESTAMP.txt"
HTML_REPORT="$REPORT_DIR/source-audit-$TIMESTAMP.html"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Avoid scanning generated/vendor directories by default.
PRUNE_EXPR=( -name .git -o -name target -o -name node_modules -o -name vendor -o -name .venv -o -name venv -o -name dist -o -name build -o -name .audit-reports )

log() { printf '%s\n' "$*" | tee -a "$REPORT"; }
section() { log ""; log "================================================================"; log "$*"; log "================================================================"; }
have() { command -v "$1" >/dev/null 2>&1; }
count_matches() { local f="$1"; [[ -s "$f" ]] && wc -l < "$f" || echo 0; }

# Initialize report before piping output.
: > "$REPORT"
log "LONG PRO SOURCE AUDIT $VERSION"
log "Thư mục: $TARGET_DIR"
log "Thời gian: $(date '+%Y-%m-%d %H:%M:%S %z')"
log "Hệ điều hành: $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}")"
log "Chế độ Internet: $([[ $ONLINE -eq 1 ]] && echo 'CHO PHÉP theo lệnh kiểm tra được chọn' || echo 'TẮT / mặc định offline')"
log "Nguyên tắc: chỉ đọc source; không tự sửa hoặc xóa file."

section "[1] CẤU TRÚC DỰ ÁN VÀ FILE CẦN CHÚ Ý"
(
    cd "$TARGET_DIR" || exit
    find . \( -type d \( -name .git -o -name target -o -name node_modules -o -name vendor -o -name .venv -o -name venv -o -name dist -o -name build -o -name .audit-reports \) -prune \) -o \
        \( -type f -printf '%p\t%k KB\n' \) 2>/dev/null | sort | head -n 5000
) | tee -a "$REPORT"
log "--- File thực thi / binary / archive (ngoài thư mục build phổ biến) ---"
find "$TARGET_DIR" \
    \( -type d \( -name .git -o -name target -o -name node_modules -o -name vendor -o -name .venv -o -name venv -o -name .audit-reports \) -prune \) -o \
    \( -type f \( -perm /111 -o -name '*.deb' -o -name '*.bin' -o -name '*.exe' -o -name '*.so' -o -name '*.so.*' -o -name '*.AppImage' -o -name '*.dylib' \) -print \) 2>/dev/null | tee -a "$REPORT"

section "[2] QUÉT MẪU HÀNH VI CÓ RỦI RO TRONG SOURCE"
PATTERN_FILE="$TMP_DIR/patterns.txt"
cat > "$PATTERN_FILE" <<'EOF'
curl[[:space:]].*(-o|--output)|wget[[:space:]].*(-O|--output-document)
sh[[:space:]]+-c|bash[[:space:]]+-c|/bin/(ba)?sh
Command::new|std::process::Command|process\.spawn|child_process|execSync|spawnSync|subprocess\.(Popen|run|call)
base64[[:space:]]+(-d|--decode)|openssl[[:space:]]+enc
chmod[[:space:]]+\+x|chattr|crontab|systemctl[[:space:]]+enable
authorized_keys|\.ssh/id_|\.gnupg|Login Data|Cookies|Local State
keylogger|capture.*(keyboard|keystroke)|keyboard.*(hook|logger)|screen.?capture.*(upload|send)|clipboard.*(upload|send|exfiltrat)
/dev/tcp|nc[[:space:]]+-|netcat|socat
EOF
if have rg; then
    (cd "$TARGET_DIR" && rg -n -i --hidden -g '!**/.git/**' -g '!**/target/**' -g '!**/node_modules/**' -g '!**/vendor/**' -g '!**/.venv/**' -g '!**/venv/**' -g '!**/.audit-reports/**' -g '!**/*.po' -g '!**/*.pot' -g '!**/*.mo' -g '!**/i18n/**/po/**' -f "$PATTERN_FILE" .) 2>&1 | tee "$TMP_DIR/risk.txt" | tee -a "$REPORT" || true
else
    log "[INFO] Chưa cài ripgrep (rg); dùng grep giới hạn theo file văn bản."
    find "$TARGET_DIR" -type f \
      \( -path '*/.git/*' -o -path '*/target/*' -o -path '*/node_modules/*' -o -path '*/vendor/*' -o -path '*/.venv/*' -o -path '*/venv/*' -o -path '*/.audit-reports/*' \) -prune -o \
      -type f -size -"${MAX_FILE_MB}"M -print0 2>/dev/null |
      xargs -0 -r grep -nI -i -E 'curl .* -o|wget .* -O|sh -c|bash -c|Command::new|child_process|subprocess\.(Popen|run|call)|authorized_keys|\.ssh/id_|Login Data|Cookies|keylogger|/dev/tcp|netcat' 2>/dev/null |
      tee "$TMP_DIR/risk.txt" | tee -a "$REPORT" || true
fi
RISK_COUNT="$(count_matches "$TMP_DIR/risk.txt")"
log "Số dòng khớp mẫu cần xem xét: $RISK_COUNT (không đồng nghĩa mã độc)."

section "[3] URL, DOMAIN, IP VÀ KẾT NỐI MẠNG"
if have rg; then
    (cd "$TARGET_DIR" && rg -n -o --hidden -g '!**/.git/**' -g '!**/target/**' -g '!**/node_modules/**' -g '!**/vendor/**' -g '!**/.audit-reports/**' -g '!**/*.po' -g '!**/*.pot' -g '!**/*.mo' -g '!**/i18n/**/po/**' 'https?://[^[:space:]"<>]+|wss?://[^[:space:]"<>]+|([0-9]{1,3}\\.){3}[0-9]{1,3}' .) 2>/dev/null | sort -u | head -n 1000 | tee -a "$REPORT" || true
else
    log "[INFO] Cài ripgrep để trích xuất URL/IP chính xác hơn."
fi
log "--- Thư viện/API mạng được tham chiếu ---"
if have rg; then
    (cd "$TARGET_DIR" && rg -n -i --hidden -g '!**/.git/**' -g '!**/target/**' -g '!**/node_modules/**' -g '!**/vendor/**' 'reqwest|ureq|hyper|TcpStream|UdpSocket|WebSocket|websocket|fetch\(|XMLHttpRequest|axios|httpx|requests\.' .) 2>/dev/null | head -n 500 | tee -a "$REPORT" || true
fi

section "[4] SECRET, TOKEN, PRIVATE KEY VÀ THÔNG TIN NHẠY CẢM"
if have rg; then
    (cd "$TARGET_DIR" && rg -n -i --hidden -g '!**/.git/**' -g '!**/target/**' -g '!**/node_modules/**' -g '!**/vendor/**' -g '!**/.audit-reports/**' -g '!**/*.po' -g '!**/*.pot' -g '!**/*.mo' -g '!**/i18n/**/po/**' '(api[_-]?key|client[_-]?secret|access[_-]?token|refresh[_-]?token|password[[:space:]]*[:=]|BEGIN (RSA|OPENSSH|EC|PRIVATE) KEY|gh[pousr]_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})' .) 2>/dev/null | tee "$TMP_DIR/secrets.txt" | tee -a "$REPORT" || true
else
    log "[INFO] Cần ripgrep để quét secrets toàn diện hơn."
fi
SECRET_COUNT="$(count_matches "$TMP_DIR/secrets.txt")"
log "Số dòng khớp mẫu secret: $SECRET_COUNT. Kiểm tra thủ công; có thể là ví dụ/test."

section "[5] RUST / JAVASCRIPT / PYTHON / SHELL / BUILD HOOKS"
for f in Cargo.toml Cargo.lock package.json package-lock.json pnpm-lock.yaml yarn.lock pyproject.toml requirements.txt setup.py build.rs Makefile CMakeLists.txt; do
    if [[ -f "$TARGET_DIR/$f" ]]; then
        log "--- $f ---"
        sed -n '1,240p' "$TARGET_DIR/$f" | tee -a "$REPORT"
    fi
done
log "--- Script và hook build/cài đặt ---"
find "$TARGET_DIR" \
  \( -type d \( -name .git -o -name target -o -name node_modules -o -name vendor -o -name .audit-reports \) -prune \) -o \
  \( -type f \( -name 'build.rs' -o -name '*.sh' -o -name '*.py' -o -name 'preinst' -o -name 'postinst' -o -name 'prerm' -o -name 'postrm' \) -print \) 2>/dev/null | sort | tee -a "$REPORT"

section "[6] DEPENDENCY VÀ LỖ HỔNG ĐÃ CÔNG BỐ"
if [[ -f "$TARGET_DIR/Cargo.lock" ]]; then
    if have cargo-audit; then
        log "--- cargo audit ---"
        (cd "$TARGET_DIR" && cargo audit --file Cargo.lock) 2>&1 | tee -a "$REPORT" || log "[WARN] cargo audit trả về lỗi hoặc phát hiện advisory."
    else
        log "[INFO] Chưa cài cargo-audit. Có thể cài bằng: cargo install cargo-audit"
    fi
    if have cargo-deny; then
        log "--- cargo deny check ---"
        (cd "$TARGET_DIR" && cargo deny check) 2>&1 | tee -a "$REPORT" || log "[WARN] cargo deny có cảnh báo/lỗi."
    else
        log "[INFO] Chưa cài cargo-deny (tùy chọn)."
    fi
else
    log "[INFO] Không tìm thấy Cargo.lock ở thư mục gốc."
fi
if [[ -f "$TARGET_DIR/package-lock.json" ]] && have npm; then
    log "--- npm audit (chỉ chạy khi --online) ---"
    if [[ $ONLINE -eq 1 ]]; then (cd "$TARGET_DIR" && npm audit --omit=dev) 2>&1 | tee -a "$REPORT" || log "[WARN] npm audit có cảnh báo/lỗi."
    else log "[INFO] Bỏ qua npm audit vì mặc định không truy cập mạng; chạy với --online để bật."
    fi
fi
if [[ -f "$TARGET_DIR/requirements.txt" ]] && have pip-audit; then
    log "--- pip-audit ---"
    if [[ $ONLINE -eq 1 ]]; then (cd "$TARGET_DIR" && pip-audit -r requirements.txt) 2>&1 | tee -a "$REPORT" || log "[WARN] pip-audit có cảnh báo/lỗi."
    else log "[INFO] Bỏ qua pip-audit vì mặc định không truy cập mạng."
    fi
fi

section "[7] KIỂM TRA BUILD OFFLINE (TÙY CHỌN)"
if [[ $RUN_CARGO_CHECK -eq 1 ]]; then
    if have cargo && [[ -f "$TARGET_DIR/Cargo.toml" ]]; then
        log "Chạy cargo check --offline; không tự chuyển sang online."
        (cd "$TARGET_DIR" && cargo check --offline) 2>&1 | tee -a "$REPORT" || log "[WARN] cargo check --offline thất bại (có thể thiếu dependency cache hoặc lỗi code)."
    else
        log "[INFO] Không có Cargo hoặc Cargo.toml."
    fi
else
    log "[INFO] Không chạy cargo check. Thêm --cargo-check nếu muốn kiểm tra biên dịch offline."
fi

section "[8] BINARY ELF, THÔNG TIN LIÊN KẾT VÀ GLIBC"
while IFS= read -r -d '' f; do
    if have file && file "$f" 2>/dev/null | grep -q 'ELF'; then
        log "--- $f ---"
        file "$f" 2>/dev/null | tee -a "$REPORT"
        if have readelf; then
            readelf -h "$f" 2>/dev/null | grep -E 'Class:|Machine:|Type:' | tee -a "$REPORT" || true
            readelf -d "$f" 2>/dev/null | grep -E 'NEEDED|RPATH|RUNPATH' | tee -a "$REPORT" || true
        fi
        if have objdump; then
            objdump -T "$f" 2>/dev/null | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -n 5 | tee -a "$REPORT" || true
        fi
        if have strings; then
            strings -a "$f" 2>/dev/null | grep -Ei 'https?://|wss?://|self.?update|control.?server|/home/[^/ ]+' | head -n 100 | tee -a "$REPORT" || true
        fi
    fi
done < <(find "$TARGET_DIR" \( -type d \( -name .git -o -name target -o -name node_modules -o -name vendor -o -name .audit-reports \) -prune \) -o -type f -size -"${MAX_FILE_MB}"M -print0 2>/dev/null)

section "[9] DEBIAN PACKAGE / INSTALLER SCRIPTS"
for f in "$TARGET_DIR"/DEBIAN/control "$TARGET_DIR"/DEBIAN/preinst "$TARGET_DIR"/DEBIAN/postinst "$TARGET_DIR"/DEBIAN/prerm "$TARGET_DIR"/DEBIAN/postrm; do
    if [[ -f "$f" ]]; then
        log "--- ${f#"$TARGET_DIR"/} ---"
        sed -n '1,300p' "$f" | tee -a "$REPORT"
    fi
done
if have dpkg-deb; then
    while IFS= read -r -d '' deb; do
        log "--- Gói DEB: $deb ---"
        dpkg-deb --info "$deb" 2>&1 | tee -a "$REPORT" || true
        dpkg-deb --contents "$deb" 2>&1 | head -n 300 | tee -a "$REPORT" || true
    done < <(find "$TARGET_DIR" -type f -name '*.deb' -print0 2>/dev/null)
fi

section "[10] CÔNG CỤ BẢO MẬT CÓ SẴN"
for tool in rg clamscan yara semgrep trivy osv-scanner gitleaks cargo-audit cargo-deny; do
    if have "$tool"; then log "[OK] $tool: $(command -v "$tool")"; else log "[THIẾU] $tool"; fi
done
if have clamscan; then
    log "--- ClamAV quét source (không quét thư mục build/vendor phổ biến) ---"
    clamscan -r --infected --no-summary \
      --exclude-dir='(^|/)(\.git|target|node_modules|vendor|\.venv|venv|\.audit-reports)(/|$)' \
      "$TARGET_DIR" 2>&1 | tee -a "$REPORT" || log "[WARN] ClamAV báo phát hiện hoặc gặp lỗi."
else
    log "[INFO] Chưa có ClamAV; có thể cài: sudo apt install clamav"
fi
if have gitleaks; then
    log "--- Gitleaks ---"
    gitleaks dir "$TARGET_DIR" --no-banner --redact 2>&1 | tee -a "$REPORT" || log "[WARN] Gitleaks phát hiện secret hoặc gặp lỗi."
fi
if have semgrep; then
    log "--- Semgrep (quy tắc mặc định cục bộ; không tự tải rules) ---"
    semgrep scan --config auto --metrics=off --no-git-ignore "$TARGET_DIR" 2>&1 | tee -a "$REPORT" || log "[WARN] Semgrep có cảnh báo/lỗi; kiểm tra xem có tải rules hay không tùy phiên bản/cấu hình."
fi

section "[11] TÓM TẮT VÀ GIỚI HẠN"
log "Số dòng khớp mẫu hành vi: $RISK_COUNT"
log "Số dòng khớp mẫu secret: $SECRET_COUNT"
log "Báo cáo TXT: $REPORT"
log "Báo cáo HTML: $HTML_REPORT"
log "Kết luận: cần đọc các phát hiện theo ngữ cảnh; khớp từ khóa không tự động đồng nghĩa mã độc."
log "Script không thực hiện sandbox runtime, không chứng minh tuyệt đối source sạch, và không thay thế review thủ công."

# Build a safely escaped HTML view from the text report.
if have python3; then
python3 - "$REPORT" "$HTML_REPORT" <<'PY'
import html, pathlib, sys
src, dst = map(pathlib.Path, sys.argv[1:])
content = src.read_text(errors="replace")
escaped = html.escape(content)
dst.write_text(
    "<!doctype html><html lang='vi'><meta charset='utf-8'>"
    "<meta name='viewport' content='width=device-width,initial-scale=1'>"
    "<title>LONG PRO SOURCE AUDIT</title>"
    "<style>body{font:14px/1.55 system-ui,sans-serif;margin:24px;background:#f6f7f9;color:#18202a}"
    "main{max-width:1100px;margin:auto;background:white;padding:24px;border-radius:12px}"
    "pre{white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.5 ui-monospace,monospace}</style>"
    "<main><h1>LONG PRO SOURCE AUDIT</h1><pre>" + escaped + "</pre></main></html>",
    encoding="utf-8"
)
PY
else
    echo "[WARN] Không có python3 để tạo HTML." | tee -a "$REPORT"
fi

echo
echo "============================================================"
echo "HOÀN TẤT KIỂM TRA"
echo "TXT : $REPORT"
echo "HTML: $HTML_REPORT"
echo "============================================================"

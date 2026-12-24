#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
KIT_JSON="${KIT_ROOT}/kit.json"
RUNTIME_DIR="${KIT_ROOT}/runtime"
MODELS_DIR="${KIT_ROOT}/models"

NO_DOWNLOAD=0
INSTALL_ONLY=0
BACKGROUND=0
BIND_HOST="${HOST:-0.0.0.0}"
PORT="${PORT:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-download)  NO_DOWNLOAD=1; shift ;;
    --install-only) INSTALL_ONLY=1; shift ;;
    --bg)           BACKGROUND=1; shift ;;
    --host)         BIND_HOST="$2"; shift 2 ;;
    --port)         PORT="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: $0 [--no-download] [--install-only] [--bg] [--host 0.0.0.0] [--port 8000]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

command -v curl >/dev/null 2>&1 || { echo "ERROR: curl is required." >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "ERROR: tar is required." >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 (stdlib only) is required to parse kit.json." >&2; exit 1; }

mkdir -p "${RUNTIME_DIR}" "${MODELS_DIR}"

read_kit() {
  python3 - "$KIT_JSON" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
cur = d
for part in sys.argv[2].split('.'):
    cur = cur.get(part, '') if isinstance(cur, dict) else ''
if isinstance(cur, list):
    for item in cur:
        print(item)
else:
    print(cur if cur is not None else '')
PY
}

TITLE="$(read_kit title)"
VER="$(read_kit amperegen_version)"
GPU_LABEL="$(read_kit hardware.gpu)"
HF_REPO="$(read_kit model.hf_repo)"
LOCAL_DIR="$(read_kit model.local_dir)"
DRAFT_HF_REPO="$(read_kit model.draft_hf_repo)"
DRAFT_LOCAL_DIR="$(read_kit model.draft_local_dir)"
SERVED_NAME="$(read_kit model.served_name)"
DEFAULT_PORT="$(read_kit default_port)"
PORT="${PORT:-${DEFAULT_PORT:-8000}}"

echo "============================================================"
echo "  ${TITLE}"
echo "  Engine: amperegen v${VER}  |  Target GPU: ${GPU_LABEL}"
echo "============================================================"

ARCH="$(uname -m)"
case "${ARCH}" in
  x86_64|amd64)  PLAT="linux-x86_64-cu128" ;;
  aarch64|arm64) PLAT="linux-aarch64-cu134" ;;
  *) echo "ERROR: Unsupported Linux arch: ${ARCH}" >&2; exit 1 ;;
esac

EXTRACT_DIR="${RUNTIME_DIR}/amperegen-v${VER}-${PLAT}"
AMPEREGEN_BIN="$(find "${EXTRACT_DIR}" -type f -name amperegen -perm -111 2>/dev/null | head -n 1 || true)"

if [[ -z "${AMPEREGEN_BIN}" ]]; then
  if [[ "${NO_DOWNLOAD}" -eq 1 ]]; then
    echo "ERROR: amperegen v${VER} not installed yet. Run without --no-download first." >&2
    exit 1
  fi
  ASSET="amperegen-v${VER}-${PLAT}-full.tar.gz"
  TGZ="${RUNTIME_DIR}/${ASSET}"
  URL="https://github.com/sunjeewa/amperegen/releases/download/v${VER}/${ASSET}"
  echo ""
  echo "==> Downloading amperegen v${VER} (${PLAT}, CUDA bundled)..."
  curl -fL -C - --retry 5 --retry-delay 3 --progress-bar -o "${TGZ}" "${URL}"
  echo "==> Extracting ${ASSET}..."
  rm -rf "${EXTRACT_DIR}"
  mkdir -p "${EXTRACT_DIR}"
  tar -xzf "${TGZ}" -C "${EXTRACT_DIR}"
  rm -f "${TGZ}"
  AMPEREGEN_BIN="$(find "${EXTRACT_DIR}" -type f -name amperegen -perm -111 | head -n 1)"
  if [[ -z "${AMPEREGEN_BIN}" ]]; then
    echo "ERROR: amperegen binary not found after extraction." >&2
    exit 1
  fi
  if command -v chcon >/dev/null 2>&1; then
    chcon -t bin_t "${AMPEREGEN_BIN}" 2>/dev/null || true
  fi
fi

echo ""
echo "==> Detected GPUs:"
"${AMPEREGEN_BIN}" --list-gpus || true

download_hf_repo() {
  local REPO="$1"
  local DEST="$2"
  [[ -z "${REPO}" ]] && return 0
  mkdir -p "${DEST}"
  echo ""
  echo "==> Checking Hugging Face repo: ${REPO}"
  python3 - "${REPO}" "${DEST}" <<'PY'
import json, os, subprocess, sys, urllib.parse, urllib.request

repo, dest = sys.argv[1], sys.argv[2]
token = os.environ.get("HF_TOKEN", "")
headers = {"User-Agent": "amperegen-kit/1.0"}
if token:
    headers["Authorization"] = f"Bearer {token}"

req = urllib.request.Request(
    f"https://huggingface.co/api/models/{repo}/tree/main?recursive=true",
    headers=headers,
)
entries = json.loads(urllib.request.urlopen(req, timeout=30).read().decode())

skip_exts = (".md", ".png", ".jpg", ".jpeg", ".webp", ".gif", ".pdf")
files = []
for e in entries:
    if e.get("type") != "file":
        continue
    p = e["path"]
    if p.startswith(".git") or p.startswith("original/") or p.lower().endswith(skip_exts):
        continue
    sz = (e.get("lfs") or {}).get("size") or e.get("size") or -1
    files.append((p, int(sz)))

for idx, (p, sz) in enumerate(files, 1):
    out_path = os.path.join(dest, p)
    if sz > 0 and os.path.exists(out_path) and os.path.getsize(out_path) == sz:
        continue
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    mb = f"{sz / 1e6:.1f} MB" if sz > 0 else "unknown size"
    print(f"  [{idx}/{len(files)}] {p} ({mb})", flush=True)
    enc = "/".join(urllib.parse.quote(seg, safe="") for seg in p.split("/"))
    url = f"https://huggingface.co/{repo}/resolve/main/{enc}"
    cmd = ["curl", "-fL", "-C", "-", "--retry", "5", "--retry-delay", "3", "--progress-bar", "-o", out_path]
    if token:
        cmd += ["-H", f"Authorization: Bearer {token}"]
    cmd.append(url)
    subprocess.run(cmd, check=True)
print(f"    Ready: {dest}", flush=True)
PY
}

MODEL_DIR="${MODELS_DIR}/${LOCAL_DIR}"
DRAFT_DIR=""
if [[ -n "${DRAFT_HF_REPO}" ]]; then
  DRAFT_DIR="${MODELS_DIR}/${DRAFT_LOCAL_DIR}"
fi

if [[ "${NO_DOWNLOAD}" -eq 0 ]]; then
  download_hf_repo "${HF_REPO}" "${MODEL_DIR}"
  if [[ -n "${DRAFT_HF_REPO}" ]]; then
    download_hf_repo "${DRAFT_HF_REPO}" "${DRAFT_DIR}"
  fi
fi

if [[ "${INSTALL_ONLY}" -eq 1 ]]; then
  echo ""
  echo "Install complete. Run ./linux/start.sh --no-download to start the server."
  exit 0
fi

if [[ ! -f "${MODEL_DIR}/config.json" ]]; then
  echo "ERROR: Model weights missing in ${MODEL_DIR}. Run ./linux/start.sh first." >&2
  exit 1
fi

EXTRA_ARGS=()
while IFS= read -r line; do
  [[ -n "${line}" ]] && EXTRA_ARGS+=("${line}")
done < <(read_kit args)

CMD=(
  "${AMPEREGEN_BIN}"
  --model-path "${MODEL_DIR}"
  --served-model-name "${SERVED_NAME}"
  --host "${BIND_HOST}"
  --port "${PORT}"
)
if [[ -n "${DRAFT_DIR}" ]]; then
  CMD+=(--draft-path "${DRAFT_DIR}")
fi
CMD+=("${EXTRA_ARGS[@]}")

echo ""
echo "==> Starting amperegen on http://${BIND_HOST}:${PORT}"
echo "    OpenAI API:  http://127.0.0.1:${PORT}/v1"
echo "    Dashboard:   http://127.0.0.1:${PORT}/dashboard"
echo ""

if [[ "${BACKGROUND}" -eq 1 ]]; then
  LOG_FILE="${RUNTIME_DIR}/amperegen.log"
  PID_FILE="${RUNTIME_DIR}/amperegen.pid"
  nohup "${CMD[@]}" > "${LOG_FILE}" 2>&1 &
  echo $! > "${PID_FILE}"
  echo "Started in background (PID $(cat "${PID_FILE}")). Logs: ${LOG_FILE}"
  echo "Stop with: ./linux/stop.sh"
else
  exec "${CMD[@]}"
fi

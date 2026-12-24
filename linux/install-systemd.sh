#!/usr/bin/env bash
# Generates and installs a systemd service using this kit's downloaded binary & weights.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
KIT_JSON="${KIT_ROOT}/kit.json"

"${SCRIPT_DIR}/start.sh" --install-only

read_kit() {
  python3 - "$KIT_JSON" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
cur = d
for part in sys.argv[2].split('.'):
    cur = cur.get(part, '') if isinstance(cur, dict) else ''
if isinstance(cur, list):
    print(" ".join(str(x) for x in cur))
else:
    print(cur if cur is not None else '')
PY
}

ID="$(read_kit id)"
TITLE="$(read_kit title)"
VER="$(read_kit amperegen_version)"
LOCAL_DIR="$(read_kit model.local_dir)"
DRAFT_LOCAL_DIR="$(read_kit model.draft_local_dir)"
SERVED_NAME="$(read_kit model.served_name)"
PORT="$(read_kit default_port)"
EXTRA_ARGS="$(read_kit args)"

ARCH="$(uname -m)"
case "${ARCH}" in
  x86_64|amd64)  PLAT="linux-x86_64-cu128" ;;
  aarch64|arm64) PLAT="linux-aarch64-cu134" ;;
  *) echo "Unsupported arch: ${ARCH}" >&2; exit 1 ;;
esac

AMPEREGEN_BIN="$(find "${KIT_ROOT}/runtime/amperegen-v${VER}-${PLAT}" -type f -name amperegen -perm -111 | head -n 1)"
MODEL_DIR="${KIT_ROOT}/models/${LOCAL_DIR}"
DRAFT_FLAG=""
if [[ -n "${DRAFT_LOCAL_DIR}" ]]; then
  DRAFT_FLAG="--draft-path ${KIT_ROOT}/models/${DRAFT_LOCAL_DIR}"
fi

UNIT_NAME="amperegen-${ID}.service"
UNIT_PATH="/etc/systemd/system/${UNIT_NAME}"
USER_NAME="$(id -un)"
GROUP_NAME="$(id -gn)"

if command -v chcon >/dev/null 2>&1; then
  chcon -t bin_t "${AMPEREGEN_BIN}" 2>/dev/null || true
fi

sudo tee "${UNIT_PATH}" >/dev/null <<EOF
[Unit]
Description=${TITLE}
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${USER_NAME}
Group=${GROUP_NAME}
WorkingDirectory=${KIT_ROOT}
ExecStartPre=+/usr/bin/nvidia-smi -pm 1
ExecStart=${AMPEREGEN_BIN} --model-path ${MODEL_DIR} ${DRAFT_FLAG} --served-model-name ${SERVED_NAME} --host 0.0.0.0 --port ${PORT} ${EXTRA_ARGS}
Restart=on-failure
RestartSec=10
TimeoutStartSec=300
TimeoutStopSec=30
LimitNOFILE=1048576
LimitMEMLOCK=infinity

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now "${UNIT_NAME}"
echo "Installed and started ${UNIT_NAME}"
echo "Dashboard: http://127.0.0.1:${PORT}/dashboard"
echo "Logs:      journalctl -u ${UNIT_NAME} -f"

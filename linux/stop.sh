#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PID_FILE="${KIT_ROOT}/runtime/amperegen.pid"

if [[ -f "${PID_FILE}" ]]; then
  PID="$(cat "${PID_FILE}")"
  if kill -0 "${PID}" 2>/dev/null; then
    kill "${PID}"
    echo "Stopped amperegen (PID ${PID})."
  else
    echo "PID ${PID} is not running."
  fi
  rm -f "${PID_FILE}"
else
  if pkill -x amperegen 2>/dev/null; then
    echo "Stopped amperegen."
  else
    echo "amperegen is not running."
  fi
fi

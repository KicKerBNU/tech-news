#!/usr/bin/env bash
# Install / reload the local launchd job for the daily SIGNAL digest.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.kickerbnu.signal-digest"
SRC="${ROOT}/scripts/${LABEL}.plist"
DEST="${HOME}/Library/LaunchAgents/${LABEL}.plist"

mkdir -p "${HOME}/Library/LaunchAgents" "${ROOT}/logs"
chmod +x "${ROOT}/scripts/run-daily-digest.sh"

cp "${SRC}" "${DEST}"

launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "${DEST}"
launchctl enable "gui/$(id -u)/${LABEL}"

echo "Installed ${DEST}"
echo "Schedule: Mac local 04:00 + 05:00 → script runs only at 08:00 Europe/Lisbon"
echo "Manual run: DIGEST_SKIP_LISBON_GATE=1 ${ROOT}/scripts/run-daily-digest.sh"
echo "Logs: ${ROOT}/logs/"

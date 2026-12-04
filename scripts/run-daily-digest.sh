#!/usr/bin/env bash
# Local daily SIGNAL digest: crawl → refine → commit/push data.json → newsletter.
# Intended for launchd / manual runs on this Mac. No Express / Railway.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# launchd has a tiny PATH — include Homebrew + common Python locations
export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/3.12/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

LOG_DIR="${ROOT}/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/digest-$(date +%Y%m%d).log"

exec >>"$LOG_FILE" 2>&1

echo "==== $(date -u +%Y-%m-%dT%H:%M:%SZ) starting daily digest ===="

# Load .env without failing on odd characters
if [[ -f "${ROOT}/.env" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      export "$line"
    fi
  done < "${ROOT}/.env"
fi

# Optional gate: only proceed at 08:00 Europe/Lisbon (launchd may fire nearby hours).
# Manual runs: DIGEST_SKIP_LISBON_GATE=1 ./scripts/run-daily-digest.sh
#          or: ./scripts/run-daily-digest.sh --force-now
if [[ "${DIGEST_SKIP_LISBON_GATE:-0}" != "1" && "${1:-}" != "--force-now" ]]; then
  LISBON_HOUR="$(TZ=Europe/Lisbon date +%H)"
  if [[ "$LISBON_HOUR" != "08" ]]; then
    echo "Not 08:00 Europe/Lisbon (hour=${LISBON_HOUR}) — skipping"
    exit 0
  fi
fi

# Prefer the Frameworks Python where agent deps are installed (Homebrew python3 may lack them).
if [[ -z "${PYTHON_BIN:-}" ]]; then
  for candidate in \
    /Library/Frameworks/Python.framework/Versions/3.12/bin/python3 \
    /opt/homebrew/bin/python3 \
    python3
  do
    if [[ -x "$candidate" ]] || command -v "$candidate" >/dev/null 2>&1; then
      if "$candidate" -c "import anthropic" >/dev/null 2>&1; then
        PYTHON_BIN="$candidate"
        break
      fi
    fi
  done
fi
PYTHON_BIN="${PYTHON_BIN:-python3}"
echo "[digest] using ${PYTHON_BIN}"

echo "[git] syncing master..."
git fetch origin master
git checkout master
# Don't fail the digest if local WIP exists (schedule/docs edits, etc.)
STASHED=0
if ! git diff --quiet || ! git diff --cached --quiet || [[ -n "$(git ls-files --others --exclude-standard)" ]]; then
  git stash push -u -m "signal-digest-autostash $(date -u +%Y%m%dT%H%M%SZ)" || true
  STASHED=1
fi
git pull --ff-only origin master

echo "[digest] running news_digest.py..."
"${PYTHON_BIN}" agent/news_digest.py

if git diff --quiet -- digests/data.json; then
  echo "[digest] no changes to digests/data.json — skipping commit/newsletter"
  echo "==== done (no changes) ===="
  exit 0
fi

echo "[git] committing digests/data.json..."
git add digests/data.json
TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
git commit -m "digest: ${TIMESTAMP}"
git push origin master
echo "[git] pushed"

echo "[newsletter] sending..."
if "${PYTHON_BIN}" agent/send_newsletter.py; then
  echo "[newsletter] ok"
else
  echo "[newsletter] failed (digest was still committed)" >&2
fi

if [[ "$STASHED" == "1" ]]; then
  git stash pop || echo "[git] stash pop had conflicts — resolve manually" >&2
fi

echo "==== done ===="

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

has_digest_for_today_utc() {
  "${PYTHON_BIN}" - <<'PY'
from datetime import datetime, timezone
from pathlib import Path
import json
path = Path("digests/data.json")
if not path.exists():
    raise SystemExit(1)
try:
    entries = json.loads(path.read_text())
except Exception:
    raise SystemExit(1)
if not entries:
    raise SystemExit(1)
stamp = (entries[0] or {}).get("timestamp") or ""
try:
    dt = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
except ValueError:
    raise SystemExit(1)
today = datetime.now(timezone.utc).date()
bullets = (entries[0] or {}).get("bullets") or []
raise SystemExit(0 if dt.date() == today and isinstance(bullets, list) and len(bullets) >= 2 else 1)
PY
}

# Gate: run at 08:00 Europe/Lisbon, or later the same day if today's digest is still missing.
# Manual: DIGEST_SKIP_LISBON_GATE=1 ./scripts/run-daily-digest.sh  OR  --force-now
if [[ "${DIGEST_SKIP_LISBON_GATE:-0}" != "1" && "${1:-}" != "--force-now" ]]; then
  LISBON_HOUR="$(TZ=Europe/Lisbon date +%H)"
  LISBON_HOUR_NUM=$((10#${LISBON_HOUR}))
  if [[ "$LISBON_HOUR_NUM" -lt 8 ]]; then
    echo "Before 08:00 Europe/Lisbon (hour=${LISBON_HOUR}) — skipping"
    exit 0
  fi
  if [[ "$LISBON_HOUR_NUM" -gt 8 ]]; then
    if has_digest_for_today_utc; then
      echo "After 08:00 Europe/Lisbon and today's digest already exists — skipping"
      exit 0
    fi
    echo "After 08:00 Europe/Lisbon and today's digest is missing — catch-up run"
  else
    echo "08:00 Europe/Lisbon — primary daily run"
  fi
fi

STASHED=0
restore_stash() {
  if [[ "$STASHED" == "1" ]]; then
    git stash pop || echo "[git] stash pop had conflicts — resolve manually" >&2
    STASHED=0
  fi
}
trap restore_stash EXIT

echo "[git] syncing master..."
git fetch origin master
git checkout master
# Don't fail the digest if local WIP exists (schedule/docs edits, etc.)
if ! git diff --quiet || ! git diff --cached --quiet || [[ -n "$(git ls-files --others --exclude-standard)" ]]; then
  git stash push -u -m "signal-digest-autostash $(date -u +%Y%m%dT%H:%M:%SZ)" || true
  STASHED=1
fi
git pull --ff-only origin master

# If pull already brought today's digest (e.g. generated elsewhere), stop cleanly.
if has_digest_for_today_utc && [[ "${1:-}" != "--force-now" && "${FORCE_DIGEST:-}" != "true" ]]; then
  echo "[digest] today's UTC digest already present after sync — nothing to do"
  echo "==== done (already have today) ===="
  exit 0
fi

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

echo "==== done ===="

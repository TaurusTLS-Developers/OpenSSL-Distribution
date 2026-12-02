#!/usr/bin/env bash
set -euo pipefail

# =========================================================================
# Script: retry.sh
# Desc:   Executes a command with configurable retries, equal delay, and
#         graceful per-attempt timeout.
#
# Environment Variables (workflow env: or repository variables):
#   RETRY_MAX_ATTEMPTS    (default: 4)
#   RETRY_DELAY_SECONDS   (default: 15)
#   RETRY_TIMEOUT_SECONDS (default: 120)
#
# Usage:
#   bash ./scripts/common/retry.sh "<Description>" <command> [args...]
# =========================================================================

if [ "$#" -lt 2 ]; then
    echo "Usage: retry.sh <Description> <command> [args...]" >&2
    exit 2
fi

DESCRIPTION="$1"
shift

MAX_ATTEMPTS="${RETRY_MAX_ATTEMPTS:-4}"
DELAY_SECONDS="${RETRY_DELAY_SECONDS:-15}"
TIMEOUT_SECONDS="${RETRY_TIMEOUT_SECONDS:-120}"

# Sanitize defaults if env vars are empty or non-numeric
[[ "$MAX_ATTEMPTS" =~ ^[0-9]+$ ]] && [ "$MAX_ATTEMPTS" -gt 0 ] || MAX_ATTEMPTS=4
[[ "$DELAY_SECONDS" =~ ^[0-9]+$ ]] || DELAY_SECONDS=15
[[ "$TIMEOUT_SECONDS" =~ ^[0-9]+$ ]] && [ "$TIMEOUT_SECONDS" -gt 0 ] || TIMEOUT_SECONDS=120

TIMEOUT_BIN=""
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_BIN="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_BIN="gtimeout"
fi

LAST_EXIT_CODE=1

for ((attempt = 1; attempt <= MAX_ATTEMPTS; attempt++)); do
    echo "[RETRY] Attempt ${attempt}/${MAX_ATTEMPTS}: ${DESCRIPTION} (timeout: ${TIMEOUT_SECONDS}s)..."

    set +e
    if [ -n "$TIMEOUT_BIN" ]; then
        "$TIMEOUT_BIN" --kill-after=10 "${TIMEOUT_SECONDS}" "$@"
        EXIT_CODE=$?
    else
        "$@"
        EXIT_CODE=$?
    fi
    set -e

    if [ "$EXIT_CODE" -eq 0 ]; then
        if [ "$attempt" -eq 1 ]; then
            echo "[RETRY] ✅ Succeeded on attempt 1/${MAX_ATTEMPTS}: ${DESCRIPTION}."
        else
            echo "[RETRY] ✅ Recovered and succeeded on attempt ${attempt}/${MAX_ATTEMPTS}: ${DESCRIPTION}."
        fi
        exit 0
    fi

    LAST_EXIT_CODE="$EXIT_CODE"
    if [ "$EXIT_CODE" -eq 124 ] || [ "$EXIT_CODE" -eq 137 ]; then
        echo "[RETRY] ⚠️ Attempt ${attempt}/${MAX_ATTEMPTS} timed out after ${TIMEOUT_SECONDS}s (exit code ${EXIT_CODE}): ${DESCRIPTION}."
    else
        echo "[RETRY] ⚠️ Attempt ${attempt}/${MAX_ATTEMPTS} failed with exit code ${EXIT_CODE}: ${DESCRIPTION}."
    fi

    if [ "$attempt" -lt "$MAX_ATTEMPTS" ]; then
        echo "[RETRY] ⏳ Waiting ${DELAY_SECONDS}s before attempt $((attempt + 1))/${MAX_ATTEMPTS}..."
        sleep "$DELAY_SECONDS"
    fi
done

echo "[RETRY] ❌ FATAL: ${DESCRIPTION} failed after ${MAX_ATTEMPTS}/${MAX_ATTEMPTS} attempts (last exit code: ${LAST_EXIT_CODE})." >&2
exit "$LAST_EXIT_CODE"

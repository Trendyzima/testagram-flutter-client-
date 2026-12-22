#!/usr/bin/env bash
# Retry only transient Gradle/plugin-repository resolution failures.
set -uo pipefail

if [[ "$#" -eq 0 ]]; then
  echo "Usage: $0 command [args...]" >&2
  exit 64
fi

max_attempts=3
base_delay="${RETRY_BASE_DELAY_SECONDS:-5}"
transient_pattern="Plugin \\[id: 'org\\.gradle\\.kotlin\\.kotlin-dsl'|Could not resolve plugin artifact|Could not GET|UnknownHostException|Connection timed out|Read timed out|HTTP (429|5[0-9][0-9])"

for attempt in $(seq 1 "$max_attempts"); do
  log_file="$(mktemp)"
  set +e
  "$@" 2>&1 | tee "$log_file"
  status=${PIPESTATUS[0]}
  set -e

  if [[ "$status" -eq 0 ]]; then
    rm -f "$log_file"
    exit 0
  fi

  if ! grep -Eqi "$transient_pattern" "$log_file"; then
    echo "Build failed for a non-retryable reason; preserving the original exit code ($status)." >&2
    rm -f "$log_file"
    exit "$status"
  fi

  if [[ "$attempt" -eq "$max_attempts" ]]; then
    echo "Gradle dependency resolution still failed after 3 bounded attempts (three bounded attempts total; $max_attempts attempts)." >&2
    rm -f "$log_file"
    exit "$status"
  fi

  delay=$((base_delay * attempt))
  echo "::warning::Transient Gradle plugin/dependency resolution failure; retrying in ${delay}s (attempt $((attempt + 1))/$max_attempts)." >&2
  rm -f "$log_file"
  sleep "$delay"
done

exit 1

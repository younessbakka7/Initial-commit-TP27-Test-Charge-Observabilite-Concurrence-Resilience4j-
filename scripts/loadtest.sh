#!/usr/bin/env bash
set -euo pipefail

BOOK_ID="${1:-1}"
REQUESTS="${2:-50}"
PORTS=(8081 8083 8084)
OUT_DIR="$(mktemp -d)"
SUCCESS="$OUT_DIR/success.txt"
CONFLICT="$OUT_DIR/conflict.txt"
OTHER="$OUT_DIR/other.txt"
touch "$SUCCESS" "$CONFLICT" "$OTHER"

run_one() {
  local i="$1"
  local port="${PORTS[$((i % 3))]}"
  local body_file="$OUT_DIR/body_$i.json"
  local status
  status="$(curl --max-time 15 -sS -o "$body_file" -w '%{http_code}' -X POST \
    "http://localhost:${port}/api/books/${BOOK_ID}/borrow" || true)"
  case "$status" in
    200) printf '%s %s %s\n' "$port" "$status" "$(cat "$body_file")" >> "$SUCCESS" ;;
    409) printf '%s %s %s\n' "$port" "$status" "$(cat "$body_file")" >> "$CONFLICT" ;;
    *) printf '%s %s %s\n' "$port" "$status" "$(cat "$body_file" 2>/dev/null || true)" >> "$OTHER" ;;
  esac
}

echo "== Charge parallèle : book=$BOOK_ID, requêtes=$REQUESTS, ports=${PORTS[*]} =="
pids=()
for ((i=1; i<=REQUESTS; i++)); do
  run_one "$i" & pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done

echo "Success (200): $(wc -l < "$SUCCESS")"
echo "Conflict (409): $(wc -l < "$CONFLICT")"
echo "Other: $(wc -l < "$OTHER")"
echo "Détails : $OUT_DIR"

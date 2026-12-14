#!/usr/bin/env bash
# Push the SQL the Snowflake tasks run up to the bucket. The tasks read the copy in the bucket, so an edit here changes nothing until this runs.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"; BUCKET=snorkel-supply-allocations-mirror
export CLOUDSDK_PYTHON="${CLOUDSDK_PYTHON:-$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11}"; export PYTHONWARNINGS=ignore
GC="$HOME/google-cloud-sdk/bin/gcloud"
"$GC" storage cp "$DIR/sql/10_mapping.sql" "gs://${BUCKET}/spd/sql/mapping.sql" 2>&1 | tail -1
"$GC" storage cp "$DIR/sql/20_numbers.sql" "gs://${BUCKET}/spd/sql/numbers.sql" 2>&1 | tail -1
"$GC" storage cp "$DIR/sql/30_unload.sql"  "gs://${BUCKET}/spd/sql/unload.sql" 2>&1 | tail -1
for p in 10_mapping:mapping 20_numbers:numbers 30_unload:unload; do l="${p%%:*}"; r="${p##*:}"
  L=$(wc -c < "$DIR/sql/$l.sql" | tr -d " "); R=$("$GC" storage ls -l "gs://${BUCKET}/spd/sql/$r.sql" | awk 'NR==1{print $1}')
  [ "$L" = "$R" ] && echo "  ok   $r.sql  $R bytes match" || { echo "  MISMATCH $r: local $L remote $R"; exit 1; }
done
echo "STAGE_SQL_END"

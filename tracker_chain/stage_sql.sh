#!/usr/bin/env bash
# Push the SQL the Snowflake tasks run up to the stage.
#
# ⚠ WHY THIS EXISTS. TRACKER_CHAIN_A/B and TRACKER_UNLOAD run `EXECUTE IMMEDIATE FROM
# @GSHEET_MIRROR_STAGE/tracker/sql/...`, i.e. the copy in GCS -- Snowflake cannot read the
# laptop. So editing a script here changes NOTHING about the 5:15am run until it is uploaded.
# That drift bit on 2026-09-09: the basis was changed the night before, the scheduled run
# succeeded, and it quietly produced the OLD basis because the staged copy was a day behind.
# A comment saying "remember to upload" was not enough. This is the thing to run instead.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
BUCKET=snorkel-supply-allocations-mirror
TMP=$(mktemp -d)
export CLOUDSDK_PYTHON="${CLOUDSDK_PYTHON:-$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11}"
GC="$HOME/google-cloud-sdk/bin/gcloud"

cat "$DIR"/01_plan_domains.sql "$DIR"/02_honeybee_plan.sql "$DIR"/03_xwalk_and_rules.sql \
    "$DIR"/04_actives_chain.sql "$DIR"/05_dp_chain.sql \
    "$DIR"/23_asimov_deepdive.sql                                 > "$TMP/chainA.sql"
cat "$DIR"/08_alloc_pipeline.sql "$DIR"/09_rate_params.sql "$DIR"/10_activation_from_platform.sql \
    "$DIR"/11_fix_funnel_scope.sql "$DIR"/12_section2_rebuild.sql > "$TMP/chainB.sql"
cp  "$DIR"/21_unload_tracker_csvs.sql                              "$TMP/unload.sql"

for f in chainA chainB unload; do printf "  %-8s %8d bytes\n" "$f" "$(wc -c < "$TMP/$f.sql")"; done
"$GC" storage cp "$TMP"/chainA.sql "$TMP"/chainB.sql "$TMP"/unload.sql \
      "gs://${BUCKET}/tracker/sql/" 2>&1 | tail -1

# Verify, because a silent partial upload is the same failure in a new coat.
for f in chainA chainB unload; do
  L=$(wc -c < "$TMP/$f.sql" | tr -d " ")   # macOS wc pads its output
  R=$("$GC" storage ls -l "gs://${BUCKET}/tracker/sql/$f.sql" | awk 'NR==1{print $1}')
  [ "$L" = "$R" ] && echo "  ok   $f.sql  $R bytes match" || { echo "  MISMATCH $f: local $L remote $R"; exit 1; }
done
rm -rf "$TMP"
echo "staged -- the 5:15am tasks will run these."

#!/usr/bin/env bash
# Deploy the two Cloud Run jobs for the Supply Project Dashboard and their daily schedules.
#   04:30 ET  spd-pull    Airtable project list -> bucket
#   04:45 ET  Snowflake SPD_MAPPING_TASK
#   05:15 ET  (tracker's own Snowflake chain)
#   05:40 ET  Snowflake SPD_NUMBERS_TASK -> SPD_UNLOAD_TASK
#   on file arrival  spd-build-svc  builds the page when Snowflake writes spd/out/_done.csv (nightly ~05:45 ET, or after Sync now)
#   then a Claude scheduled task publishes the page.
set -euo pipefail
export CLOUDSDK_PYTHON="${CLOUDSDK_PYTHON:-$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11}"; export PYTHONWARNINGS=ignore
export PATH="$HOME/google-cloud-sdk/bin:$PATH"
PROJECT=sheets-mcp-503412; REGION=us-west1; BUCKET=snorkel-supply-allocations-mirror
cd "$(dirname "$0")/job"
SRC="$HOME/supply_project_dash_1124"
cp "$SRC/page.src.html" "$SRC/logo_light.b64" "$SRC/logo_dark.b64" .
cp "$HOME/Documents/tracker-refresh/airtable_feeds.py" "$HOME/Documents/tracker-refresh/mosaic_activated.json" .
gcloud config set project "$PROJECT" >/dev/null
PN=$(gcloud projects describe "$PROJECT" --format='value(projectNumber)'); SA="${PN}-compute@developer.gserviceaccount.com"
for J in spd-pull:pull:"30 4 * * *" spd-build:build:NONE; do
  JOB="${J%%:*}"; REST="${J#*:}"; MODE="${REST%%:*}"; SCHED="${REST#*:}"
  gcloud run jobs deploy "$JOB" --source . --region "$REGION" --task-timeout=900s --max-retries=0 --memory=1Gi --set-env-vars="PROJECT_ID=${PROJECT},BUCKET=${BUCKET},MODE=${MODE}"
  [ "$SCHED" = "NONE" ] && continue      # spd-build has no timer: kept only for a by-hand rebuild (FORCE=1)
  URI="https://${REGION}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${PROJECT}/jobs/${JOB}:run"
  if gcloud scheduler jobs describe "${JOB}-daily" --location "$REGION" >/dev/null 2>&1; then
    gcloud scheduler jobs update http "${JOB}-daily" --location "$REGION" --schedule="$SCHED" --time-zone="America/New_York" --uri="$URI" --http-method=POST --oauth-service-account-email="$SA"
  else
    gcloud scheduler jobs create http "${JOB}-daily" --location "$REGION" --schedule="$SCHED" --time-zone="America/New_York" --uri="$URI" --http-method=POST --oauth-service-account-email="$SA"
  fi
done
# The page build itself: a private service woken by the bucket when Snowflake writes spd/out/_done.csv.
# One-time wiring (done 2026-11-25): topic spd-done, push subscription spd-done-push, bucket notification with prefix spd/out/_done.csv.
gcloud run deploy spd-build-svc --source . --region "$REGION" --no-allow-unauthenticated --memory 1Gi --timeout 300 --max-instances 1 --concurrency 1 \
  --command python --args server.py --set-env-vars="PROJECT_ID=${PROJECT},BUCKET=${BUCKET},MODE=build"
echo "DEPLOY_SCRIPT_END"

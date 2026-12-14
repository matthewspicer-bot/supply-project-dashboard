#!/usr/bin/env bash
# Deploy the Supply Project Dashboard's Cloud Run pieces from THIS repository's files. Nothing is copied in from other folders.
#
#   ./deploy.sh          build job/ once, deploy it to the service spd-build-svc, then point the jobs spd-pull and spd-build at the same image
#   ./deploy.sh gate     deploy gate/ to the service spd-gate
#
# Every flag below restates the live settings read on 12/14/2026 (gcloud run services/jobs describe), so a deploy changes only the image.
# If you change a setting on purpose, change it here too and commit.
#
# What runs what (all Pacific time):
#   1:30 AM  Cloud Scheduler spd-pull-daily runs job spd-pull (MODE=pull): Airtable list + forecast tags from AIN Forecast v3's PostgreSQL
#            (needs the Cloud SQL connection below).
#   on file  The bucket sends spd/out/_done.csv (build) and spd/out/_pullreq.csv (the page's Refresh asks for a pull) to Pub/Sub topic spd-done,
#            push subscription spd-done-push, which calls the private service spd-build-svc (python server.py). It also needs Cloud SQL.
#   by hand  Job spd-build (MODE=build) rebuilds the page files; nothing schedules it. Add --update-env-vars FORCE=1 to one execution to rebuild
#            when the inputs have not changed.
# One-time wiring, not redone here: the scheduler entry, topic spd-done, subscription spd-done-push, the two bucket notifications,
# the secrets airtable-pat and spd-gate-token, and the Cloud SQL login for the compute service account.
set -euo pipefail
export CLOUDSDK_PYTHON="${CLOUDSDK_PYTHON:-$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11}" PYTHONWARNINGS=ignore
export PATH="$HOME/google-cloud-sdk/bin:$PATH"
PROJECT=sheets-mcp-503412; REGION=us-west1; BUCKET=snorkel-supply-allocations-mirror
SA=148208473874-compute@developer.gserviceaccount.com
SQL_INSTANCE=sheets-mcp-503412:us-west1:ain-forecast-v3
ROOT="$(cd "$(dirname "$0")" && pwd)"
G=(--region "$REGION" --project "$PROJECT" --quiet)

if [ "${1:-}" = "gate" ]; then
  cd "$ROOT/gate"
  # Public address, locked by the password in secret spd-gate-token (the value is never read or printed here).
  gcloud run deploy spd-gate --source . "${G[@]}" --allow-unauthenticated --ingress all --service-account "$SA" \
    --memory 512Mi --cpu 1 --timeout 60 --concurrency 80 --max-instances 2 --cpu-boost \
    --set-env-vars "BUCKET=${BUCKET}" --set-secrets "GATE_TOKEN=spd-gate-token:latest"
  gcloud run services describe spd-gate "${G[@]}" --format="value(status.latestReadyRevisionName,status.traffic)"
  echo "DEPLOY_SCRIPT_END"; exit 0
fi

[ -z "${1:-}" ] || { echo "usage: ./deploy.sh [gate]"; exit 2; }
cd "$ROOT/job"
[ -n "$(git -C "$ROOT" status --porcelain -- job)" ] && { echo "job/ has uncommitted changes: commit first, so the deployed code is in git"; exit 1; }

# 1. The build service (private: only the compute service account, which Pub/Sub uses, may call it).
gcloud run deploy spd-build-svc --source . "${G[@]}" --no-allow-unauthenticated --ingress all --service-account "$SA" \
  --memory 1Gi --cpu 1 --timeout 300 --concurrency 1 --max-instances 1 --cpu-boost \
  --command python --args server.py \
  --set-env-vars "PROJECT_ID=${PROJECT},BUCKET=${BUCKET},MODE=build" \
  --set-cloudsql-instances "$SQL_INSTANCE"
IMAGE=$(gcloud run services describe spd-build-svc "${G[@]}" --format="value(spec.template.spec.containers[0].image)")
echo "built image: $IMAGE"

# 2. The two jobs run the same image; its default command (Dockerfile) is python main.py, and MODE picks pull or build.
gcloud run jobs deploy spd-pull --image "$IMAGE" "${G[@]}" --service-account "$SA" --tasks 1 --max-retries 0 --task-timeout 900s \
  --memory 1Gi --cpu 1 --set-env-vars "PROJECT_ID=${PROJECT},BUCKET=${BUCKET},MODE=pull" --set-cloudsql-instances "$SQL_INSTANCE"
gcloud run jobs deploy spd-build --image "$IMAGE" "${G[@]}" --service-account "$SA" --tasks 1 --max-retries 0 --task-timeout 900s \
  --memory 1Gi --cpu 1 --set-env-vars "PROJECT_ID=${PROJECT},BUCKET=${BUCKET},MODE=build"

# 3. Show what now serves, so the revision can go in the commit message or CONTEXT.md.
gcloud run services describe spd-build-svc "${G[@]}" --format="value(status.latestReadyRevisionName,status.traffic)"
for J in spd-pull spd-build; do echo "$J: $(gcloud run jobs describe "$J" "${G[@]}" --format="value(spec.template.spec.template.spec.containers[0].image)")"; done
echo "DEPLOY_SCRIPT_END"

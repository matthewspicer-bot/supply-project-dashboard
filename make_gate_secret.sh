#!/usr/bin/env bash
# Run once, by Matt. Makes a random password for the dashboard hand-off point, stores it in Google Secret Manager,
# lets the cloud service read it, and prints it ONCE so you can paste it into the Claude environment settings.
set -euo pipefail
export CLOUDSDK_PYTHON="$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11" PYTHONWARNINGS=ignore PATH="$HOME/google-cloud-sdk/bin:$PATH"
P=sheets-mcp-503412; SA="148208473874-compute@developer.gserviceaccount.com"
T=$(python3 -c "import secrets; print(secrets.token_urlsafe(40))")
if gcloud secrets describe spd-gate-token --project $P >/dev/null 2>&1; then printf '%s' "$T" | gcloud secrets versions add spd-gate-token --project $P --data-file=- >/dev/null
else printf '%s' "$T" | gcloud secrets create spd-gate-token --project $P --replication-policy=automatic --data-file=- >/dev/null; fi
gcloud secrets add-iam-policy-binding spd-gate-token --project $P --member="serviceAccount:${SA}" --role=roles/secretmanager.secretAccessor >/dev/null
echo; echo "Password for the Claude environment (copy it now; it is not shown again):"; echo; echo "  $T"; echo

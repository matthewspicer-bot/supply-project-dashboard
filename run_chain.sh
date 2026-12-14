#!/usr/bin/env bash
# Run the whole chain by hand, in nightly order: Airtable pull -> mapping -> numbers -> unload -> page build -> fetch the built files.
set -euo pipefail
cd "$(dirname "$0")"
export CLOUDSDK_PYTHON="${CLOUDSDK_PYTHON:-$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11}" PYTHONWARNINGS=ignore PATH="$HOME/google-cloud-sdk/bin:$HOME/.local/bin:$PATH"
gcloud run jobs execute spd-pull --region us-west1 --wait 2>&1 | grep -E "successfully|failed|ERROR"
printf 'EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/mapping.sql;\nEXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/numbers.sql;\nEXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/unload.sql;\n' > sql/_chain.sql
uv run -q --with pyarrow runsql.py sql/_chain.sql | tail -1
gcloud run jobs execute spd-build --region us-west1 --wait 2>&1 | grep -E "successfully|failed|ERROR"
OUT="${1:-/tmp/spd_site}"; rm -rf "$OUT"; mkdir -p "$OUT"; gcloud storage cp "gs://snorkel-supply-allocations-mirror/spd/site/*" "$OUT/" >/dev/null 2>&1
cat "$OUT/status.json"; echo; echo "RUN_CHAIN_END"

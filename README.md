# Supply Project Dashboard 2.0

Code behind the Supply Project Dashboard 2.0 page on claude.ai.

## How a refresh runs
1. `job/` (Cloud Run service `spd-build-svc`, project sheets-mcp-503412, us-west1) pulls Airtable project status and the forecast site's tags, runs the Snowflake steps in `sql/`, and writes the built files to the storage bucket.
2. `gate/` (Cloud Run service `spd-gate`) serves those built files to the nightly Claude task behind a password kept in Google Secret Manager (`spd-gate-token`). The password is never stored here.
3. The nightly Claude task (see `tasks/README.md` and `routine_load_prompt.md`) loads the files into the dashboard page's data store.
4. `site/dashboard.html` is the published page. The Refresh button on it files a refresh request that starts step 1.

## Snowflake steps (`sql/`)
Numbered files run in order: `00_seeds`, `05_upcoming_pick`, `10_mapping`, `20_numbers`, `30_unload`, `40_tasks`. `spd_row_setting_v.sql` and `upcoming_show_v3.sql` define the views that read tags and the upcoming list from AIN Forecast v3. Files starting with `_` are one-off checks and fixes.

## Deploy
`deploy.sh` builds and deploys `job/`. `run_chain.sh` runs the Snowflake steps by hand.

## Not in this repository
Run logs, old hand-made backup copies, and built data files (they hold expert-level rows).

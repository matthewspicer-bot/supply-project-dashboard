# Supply Project Dashboard 2.0: hand-over notes

Written 12/14/2026 from the code in this repository, the deploy logs and backup copies on Matt's laptop, Claude's memory notes and the 12/13 to 12/14 work sessions. Where a note and the code disagree, this file follows the code and says so. All times are Pacific time (PT) unless a line says otherwise.

Read `AGENTS.md` first if you are an agent about to change anything.

---

## 1. What the page is and who uses it

- **The page:** a private claude.ai page, https://claude.ai/artifact/3uYEUjqT2NRW5fTTyB95gy, title "Supply Project Dashboard 2.0". Nina Anziska calls it "the 2.0 tracker". It replaces the Excel Supply Project Status Tracker (Drive file 1Gxwu3WkZHtEuxKd3RPwNJOriG7KQ7ASa), which Matt plans to retire.
- **Owner:** Matt Spicer. Only the owner can approve or decline mappings, A Refresh by anyone who can use the page writes the new data into the shared store for everyone (since 12/14, page v51; see section 6).
- **Readers and editors:** the AIN allocation team. Nina Anziska, Pawan and Erin type notes and next steps on it; Matt and Nina decide which upcoming projects show (through tags on the forecast site, section 7).
- **What it shows, per project:** active experts and accepted datapoints in the last reporting week (Monday to Sunday, PT) or the trailing 7 days; the ramp plan's need for the same week; a split by domain; pod and AIN owner; a "Samples" marker; a free-text summary and next steps; open supply issues; an allocation funnel and a weekly trend line per project.
- **Three tabs:** Summary (with "Potential Upcoming Projects" and "Open supply issues"), Project deep-dive (per-expert funnel and weekly chart), and Codename / pipeline mapping approvals.
- **Spec:** Google Doc 1-MIJWRez3wMqON4pr-FEwqTCkowE4VgH3bUe8kYERtI ("11/24 Supply Project Dashboard Update").

## 2. Which projects show

The list is built by `job/main.py`, function `pull()`, from Airtable live (never from the Snowflake copy of Airtable, which stopped syncing on 11/10).

- Supply base `apphjOsJHFKQsliXs`, table Projects `tblwb5zZd143l94L8`.
- A project shows when its Project Status (`fldZi3SEGtacU0h6Z`) is **Actively Allocating, Steady State or Early Onboarding** (`STATUSES` in `job/main.py`). A project with a blank Project Status but "Early Onboarding" in the second status field (`fldEfKgdPmMGrTfAZ`, values Actively Tasking / Early Onboarding / Paused) also comes in (rule from 12/3).
- **Paused and Closed projects do not show**, even when they have an Airtable record, a plan and live work. Example 12/14: Gondolin (Airtable `reciTCgWfMEsOJVA7`) is Paused, so it is not a dashboard project. The forecast still counts its demand from its filed plan, and supply counts its allocations, whatever Airtable says.
- The page draws one section per status (`TYPES` in `job/page.src.html`). The status list lives in exactly these two places; no SQL filters on status.
- `main.pull()` refuses to write a list with fewer than 5 or more than 200 projects.
- Note: the hand-over brief said the list comes from `airtable_feeds.py STATUSES` (Actively Allocating, Steady State). That is wrong for this page. `airtable_feeds.py` is a copy of the Excel tracker's file; its `STATUSES` feeds only the tracker's own list. The dashboard uses only its Mosaic code.

Other Airtable fields read: name `fldaJJhZvvbv9uhhF`, codename `fldvkbVp3A0arYFzT`, AIN owner `fldMFxqBDgAgzW034`, platform project id `fldMHquwfj6udtOiw`, Project Pod `fldpHjDJFPAVUWUsD`, and "Enquiry Purpose (from Ramp Plan Intake)" `fld2veOj7DDdhGcAy` (a project is "Samples" when this starts with "Samples"; source view `viwmnGA1GgYDMfSpQ`).

**Project keys.** Each project has a key that is also the id of its notes in the page's store, so a key must never change. Seventeen early projects have short keys from the hand table `STRATEGY.SPD_KEYS` (Airtable record id to key, e.g. `rec1z1pL9fQ26m09v` to `kora`). Every later project's key is its Airtable record id in lower case. When a project moves to a new key, its notes must be carried over (section 7).

## 3. Data sources

### Airtable
| What | Base / table | Read by |
|---|---|---|
| Project list, status, owner, pod, samples | Supply `apphjOsJHFKQsliXs` / Projects `tblwb5zZd143l94L8` | `job/main.py` `pull()` |
| Mosaic (Whole Company Simulations) activity, run off the platform | Hollie Wright's "Project Mosaic Ops Dash" `appNk4jjzoJVHuIqj`: roster `tblAwTRfe7c58Xyv2` (domain `fldw6iIBZNu1zQyAK`, fine domain `fldNZxr6YaIOJ89yr`), tasks `tblgca2d3US3J3shG` (date `fldlSxHATGcGk0pGR`, who `fldBdKBIzFSDEQnPV`), interviews `tbldtQ81CWZvjKxMm` (completed date `flddlOHVcWMIRvlj2`, who `fld3l45yibjMaGk34`) | `job/mosaic_week.py`, domain rules `MOSAIC_RULES` in `job/airtable_feeds.py` |

The Airtable token is Google secret `airtable-pat` in project sheets-mcp-503412.

### AIN Forecast v3 (the 12-week demand forecast)
- Cloud Run service `ain-forecast-v3`, stable address https://ain-forecast-v3-148208473874.us-west1.run.app/ . Code lives in the AIN_Forecast repository, not here.
- **Tags** people set on its pages are stored in Snowflake since the 12/15 cutover: `SNORKEL_DB.COWORK_SCRATCH.AIN_V3_CTL_PAGE_RECORD` (collection `row_settings`; `item_key` = row id, `value_json`). `SPD_ROW_SETTING_V` reads it live. The old PostgreSQL copy is frozen and no longer read (12/16).
- **Published runs** reach Snowflake as tables in `SNORKEL_DB.COWORK_SCRATCH`, refilled by every verified release (each holds exactly one run, the one the Outlook serves): `AIN_V3_LIVE_COVERAGE` (with view `AIN_V3_LIVE_DEMAND` over it), `AIN_V3_LIVE_PROJECT`, `AIN_V3_LIVE_WORK_PACKAGE`, `AIN_V3_LIVE_ROW_SETTING`, `AIN_V3_LIVE_RUN` (`run_id`, `released_at`; replaces `AIN_V3_RELEASE`, which is retired and will be dropped). A release verifies about every 15 minutes on weekdays when inputs change.
- Forecast 2.0 (tables `F2_*`) was retired on 12/13. Nothing in the live SQL reads it. `F2_RADAR` and friends still exist and are unread.

### Snowflake (database SNORKEL_DB)
Platform tables (always `RAW_PUBLIC_V`, never the frozen `RAW_PUBLIC`): `SUBMISSION`, `SUBMISSION_VERSION`, `REVIEW`, `PROJECT`, `PIPELINE`.

Tables owned by the Excel tracker's nightly chain (`TRACKER_CHAIN_A_TASK`, 2:15 AM PT; SQL in `tracker_chain/` since 12/15) that this page needs. **Retiring the tracker must keep these:**
- `STRATEGY.MS_PLAN_LONG_T7`, `MS_PLAN_DOMAINS_T7`: ramp plan need by week and domain (tracker step 01). The only plan feed.
- `STRATEGY.MS_T7_DPSUBS_W`: Shasta's accepted datapoints (tracker step 05).
- `STRATEGY.MS_PROJ_XWALK` (the crosswalk: pipeline to codename), `SUPPLY_PROJECT_SCOPE`, `MS_XWALK_CUTOFF`. This page both reads and writes the crosswalk and scope (section 4, step 3).
- Also read: `STRATEGY.ALL_POST_ALLOCATION_FUNNEL` (who was allocated), `STRATEGY.USER_TAG_HIST_V` (role history), `STRATEGY.MS_PD_CATS_HAND` (five old hand-written domain lists).

Hand tables in `sql/00_seeds.sql`: `SPD_KEYS`, `SPD_PODS` (fallback pods), `SPD_ALLOC_MAP` (allocation funnel project name to key), `SPD_OTHER_RAMP` (old keys and names for upcoming rows). Other hand tables: `SPD_CODENAMES`, `SPD_UPCOMING_PICK` (`sql/05_upcoming_pick.sql`, now only pod overrides and old keys), `SPD_UPCOMING_TAG_RULE` (which tag puts a row under which heading), `SPD_PLAN_ALIAS` (forecast name to codename, copied 12/13 from Forecast 2.0), `SPD_USE_CASE_MAP_COPY` (hand copy of the data team's `CLEARWATER_SANDBOX.V_PROJECT_USE_CASE_MAP`, made by `sql/_copy.sql`, goes stale).

Tables the nightly steps rebuild: `SPD_AT_PROJECTS`, `SPD_DECISIONS_IN`, `SPD_DEC`, `SPD_CODE_SUGGEST`, `SPD_PROJ`, `SPD_PROJ_PLAT`, `SPD_MAP_CAND`, `SPD_AI_*`, `SPD_XW_*`, `SPD_COUNTED`, `SPD_TAB_ROWS`, `SPD_WEEK`, `SPD_PLAN_HIST` (keeps every plan week ever seen, because the tracker's plan table drops past weeks), `MS_PD_*`, `SPD_V3_FCST`, `SPD_FCST_MATCH`, `SPD_POD_NOW`, `SPD_UPCOMING`, `SPD_FIRST_SEEN`, `SPD_RUNLOG`.

Views: `STRATEGY.SPD_ROW_SETTING_V` (`sql/spd_row_setting_v.sql`) and `STRATEGY.SPD_UPCOMING_SHOW_V` (`sql/upcoming_show_v3.sql`).

### Storage bucket `gs://snorkel-supply-allocations-mirror` (Snowflake stage `STRATEGY.GSHEET_MIRROR_STAGE`)
| Path | Written by | Holds |
|---|---|---|
| `spd/in/airtable_projects.csv` | `main.pull()` | the dashboard's project list |
| `spd/in/airtable_projects_all.csv` | `main.pull()` | every project, every status (for the forecast; check whether v3 still reads it) |
| `spd/in/row_settings.json`, `row_settings_status.json` | nothing since 12/16 (was `main.pull_tags()`) | old copies of the forecast tags from PostgreSQL; unread |
| `spd/in/decisions.csv`, `codename_suggestions.csv` | `main.pull()` (empty stubs) | old inputs, kept because the load needs the files |
| `spd/sql/mapping.sql`, `numbers.sql`, `unload.sql` | `stage_sql.sh` | the copies the Snowflake tasks run |
| `spd/out/*.csv` | `SPD_UNLOAD_TASK` | build inputs (folder emptied first; a missing file means "no rows") |
| `spd/out/_done.csv` | `SPD_UNLOAD_TASK`, last | wakes the build |
| `spd/out/_pullreq.csv` | `SPD_PULL_WAIT` | asks the build service for a fresh Airtable list |
| `spd/site/*` | `main.build()` | `status.json`, `db_current.json`, `db_main.json`, `db_ecs<i>.json`, `summary.json`, `ecs.json`, `mapq.json`, `dashboard.html`. **Expert-level rows: never copy into git.** |

Bucket notifications send `spd/out/_done.csv` and `spd/out/_pullreq.csv` events to Pub/Sub topic `spd-done`, push subscription `spd-done-push`, which calls Cloud Run service `spd-build-svc`.

## 4. The nightly refresh, step by step

Snowflake tasks and Cloud Scheduler run on New York time, so they stay fixed in PT all year. Claude scheduled tasks run on UTC, so in summer (daylight time) they run one hour later in PT than shown.

| PT (winter) | Step | What it does |
|---|---|---|
| 1:00 AM | Claude task "codename search" (`trig_01WRVHZsz8HVt7TS47pXNLWL`, 09:00 UTC) | Reads view `SPD_CODE_NEEDED` (projects with no codename), searches Slack, saves suggestions through procedure `SPD_CODE_SUGGEST_SAVE` into `SPD_CODE_SUGGEST_IN`. A project new today gets its suggestion the next night. |
| 1:30 AM | Cloud Run job `spd-pull` (scheduler `spd-pull-daily`) | `main.pull()`: Airtable list to `spd/in/airtable_projects*.csv`. (Until 12/16 it also copied forecast tags from PostgreSQL; they are now read in Snowflake.) |
| 1:45 AM | Snowflake `SPD_MAPPING_TASK` (`sql/10_mapping.sql`) | Loads the Airtable list (fails if under 5, over 200 or older than 26 hours); applies saved approval decisions; finds pipelines for each project (crosswalk, platform project link, data team's map, then an AI match by name); **writes new rows into `MS_PROJ_XWALK` and `SUPPLY_PROJECT_SCOPE`** and takes back only rows it wrote itself (listed in `SPD_XW_WRITES`); builds `SPD_COUNTED` (what counts) and `SPD_TAB_ROWS` (the approvals tab). |
| 2:15 AM | Snowflake `TRACKER_CHAIN_A_TASK`, then `TRACKER_CHAIN_B_TASK`, `TRACKER_UNLOAD_TASK` (SQL in `tracker_chain/` since 12/15) | Refreshes the plan, crosswalk filter, Shasta datapoint and scope tables listed above. Which steps the page needs: `README.md` section 4. |
| 2:40 AM | Snowflake `SPD_NUMBERS_TASK` (`sql/20_numbers.sql`) | Sets the week; saves plan weeks into `SPD_PLAN_HIST`; counts active experts and accepted datapoints for both views; runs the AI domain sorter (`AI_CLASSIFY`) for any project whose plans list two or more domains; reads the forecast into `SPD_V3_FCST`, matches it to projects (`SPD_FCST_MATCH`), picks pods (`SPD_POD_NOW`: forecast pod, then Airtable Project Pod, then `SPD_PODS`, then "Not set"), and lists upcoming other work (`SPD_UPCOMING`). |
| right after | Snowflake `SPD_UNLOAD_TASK` (`sql/30_unload.sql`) | Empties `spd/out/`, writes 17 CSV files (including `upcoming.csv` from `SPD_UPCOMING_SHOW_V`), then `_done.csv`. |
| seconds later | Cloud Run service `spd-build-svc` (`job/server.py` then `main.build()`) | Builds the summary, checks it, writes `spd/site/*`. Builds only when `_done.csv` is newer than the last good `status.json` (or `FORCE=1`). On a failed check it writes `status.json` state FAILED and the page keeps the last good run. |
| 3:15 AM | Claude task "nightly data load" (`trig_012AYFCb2sRYKLrJzyCr5E4y`, 11:15 UTC, Sonnet, Full internet, no connectors) | Fetches `db_current.json`, `db_main.json`, `db_ecs<i>.json` from the gate service and writes them into the page's store (`dash/ecs<i>_<run>`, `dash/main_<run>`, then `dash/current`), then deletes the old run's documents. **Holds the gate password: see AGENTS.md.** |
| 3:25 AM | Claude task "Slack to-dos and open issues" (`trig_01HEGA94GKY1hrHQjoUV8vkq`, 11:25 UTC) | Reads Slack; adds up to 3 next steps per project; adds, closes or flags issues; carries notes to a project's new key. Adds only; never changes text a person wrote. Prompt copy: `tasks/slack_todos_prompt_1204.txt` (matched the live task on 12/15). |
| 3:45 AM | Claude task "morning check" (`trig_01RQyziWfquPSmtZ5VVnvfuR`, 11:45 UTC) | Slack direct message to Matt every morning. When data is stale it calls `SPD_STATUS()` and adds a "Why" line. It cannot tell a failed build from a failed load. |
| 4:00 AM | Pipeline digest email (not this repo) | Checks `spd/site/status.json` is OK and under 26 hours old. |

Checks in `main.build()` that stop a bad build: fewer than 5 projects; zero active experts in total; active experts moving by more than half for the same week (only projects on both the old and new list are compared, since 12/13); a placeholder left in the page; page size changing by more than half; a value that is not valid JSON (NaN); a packed summary over 240,000 characters. Projects that left the Airtable list since the last run are a warning, not a failure.

## 5. The Refresh button (on demand): REMOVED 12/16

Matt removed the "Refresh all data" button from the page on 12/16 (page code only; the Snowflake chain below still exists and "Sync now" on the approvals tab still uses it). The page now updates with the 3:15 AM load. The steps below describe how the button worked.

"Refresh all data" (owner and anyone with the Snowflake connector) runs the whole chain and loads the result. Path, built 12/13:

1. The page calls `call SNORKEL_DB.STRATEGY.SPD_REFRESH_REQUEST()` through the viewer's own Snowflake connector (role `SNOWFLAKE-TRANSFORMER`). The procedure runs with the owner's rights, inserts a row into `SPD_SYNC_REQ` and answers the plain word `queued`.
2. Stream `SPD_SYNC_REQ_STREAM` wakes `SPD_SYNC_TASK` (checks every minute) then `SPD_SYNC_PULL_TASK`, which calls `SPD_PULL_WAIT()`: it writes `spd/out/_pullreq.csv`; the bucket wakes `spd-build-svc`, which sees the `_pullreq.csv` name and runs `main.pull()` (Airtable list and forecast tags) instead of a build. `SPD_PULL_WAIT` waits up to 4 minutes for a newer `airtable_projects.csv`, else goes on with the old list.
3. `SPD_SYNC_MAPPING_TASK`, `SPD_SYNC_NUMBERS_TASK`, `SPD_SYNC_UNLOAD_TASK` run the same three SQL files as the night.
4. `_done.csv` wakes the build, which writes `spd/site/*`.
5. The page polls `call SPD_SITE_FILE('status.json')` every 20 seconds (up to 15 minutes) until the run id changes, then reads `db_current.json`, `db_main.json`, `db_ecs<i>.json` through `SPD_SITE_FILE` (which serves only those names).
6. The page writes them to `dash/ecs<i>_<run>`, `dash/main_<run>`, `dash/current`, so everyone sees the new run. Since 12/14 (page v51) the `dash` rule is write `interact`, so any signed-in viewer who can use the page can do this, not only the owner. If the write is refused, the new run stays in that viewer's tab only (session storage) until the 3:15 AM load, and the page says so.

The approvals tab's "Sync now" button uses the same task chain through `SPD_SYNC_REQUEST(decisions, 'sync')`, which also saves the decisions into `SPD_DECISIONS_SAVED`.

Where these Snowflake objects are defined: `sql/live_ddl/`, one file per object, read from Snowflake with GET_DDL on 12/14. It covers every `SPD_*` procedure, task, stream and file format, the view `SPD_CODE_NEEDED`, and the tables no script recreates (`SPD_UPCOMING_TAG_RULE`, `SPD_PLAN_ALIAS`, `SPD_CODENAMES`, `SPD_SYNC_REQ`, `SPD_SYNC_LOG`, `MS_PD_LAB`, `MS_PD_CATS_HAND`, and the unused `SPD_COUNTED_SIM`, `SPD_DECISIONS`, `SPD_LINK_CAND`). Tables are structure only, no rows. The one-off scripts `_mkproc.py`, `_mkcode.py`, `_mkstatus.py` made some of these first but no longer match (for example the Sync now chain now starts with `SPD_SYNC_PULL_TASK`); trust `sql/live_ddl/`. To change one of these objects: edit its file, run it with `~/run_sql_file.py`, commit. The live task `SPD_MAPPING_TASK` still carries the old comment "report-only for the crosswalk"; it does write the crosswalk.

## 6. The page's data store

The page declares these capabilities: `db` (shared store), `user` (owner check and names), `mcp` (Snowflake `sql_exec`), `room` (who is editing). When republishing, leave `capabilities` out so they carry forward.

| Collection / document | Written by | Holds |
|---|---|---|
| `dash/current` | load task, owner's Refresh, hand load | `{run, ecs_parts, built_utc, week}`: which run to show |
| `dash/main_<run>` | same | `{gz, run}`: gzip + base64 of `{summary, mapq}` |
| `dash/ecs<i>_<run>` | same | `{gz, run}`: per-expert rows in parts of 200,000 characters (documents are capped at 256 KB) |
| `tldr/<project key>` | people on the page; Slack task (adds only) | `{tldr, next[], updatedAt, by, tab}`, plus `carried_from`, `carried_at`, `carried_name` when copied from an old key |
| `tldr_hist/<key>_<ms>` | every save | `{before, after}`: the backup; restore from here |
| `issues/<id>` | people; Slack task | `{pkey, text, src (slack or manual), date, link, channel, resolved, resolved_at, note, note_at, note_by, auto, tab}` |
| `issues_hist/<id>_<ms>` | every note save | `{before, after}` |
| `mapdec/all` | page owner | `{d: {row id: {decision, decided_at}}, saved_at, synced_at}` |
| `mapq/all` | old | approvals list fallback, no longer written nightly |
| `fcnote/all` | by hand | `{project key: {text, date}}`: drives the "Clarification needed" tag |
| `slacktodo/<key>`, `slacktodo/_state` | Slack task | lines it added; `last_run_utc` |
| `slackcfg/all` | Slack task, by hand | Slack channels per project |
| `keynames/all` | Slack task | every name each key has gone by, for carrying notes |

On load the page reads `dash/current`, then `dash/main_<run>`; it falls back to the copy baked into the page after 4 seconds. It shows "Newer data is ready: reload" when `dash/current` changes while open.

To load a run by hand: read `dash/current` first (the run may already be loaded); copy `db_*.json` from `gs://snorkel-supply-allocations-mirror/spd/site/`; one ArtifactData batch: set `dash/ecs0_<run>` (and any further parts), set `dash/main_<run>`, then set `dash/current` with `if_version` pinned to the version you read.

## 7. Tags, notes and issues: who owns what

- **Upcoming projects list** ("Potential Upcoming Projects"): people tag rows on the AIN Forecast v3 site; anyone @snorkel.ai can tag. Claude never sets these tags. The tag rule rows in `SPD_UPCOMING_TAG_RULE` say which tag puts a row on the list and under which heading ("Waiting for contract signature", "Active conversations").
  - `SPD_ROW_SETTING_V` full-outer-joins the forecast's live tags (`AIN_V3_CTL_PAGE_RECORD`) with `AIN_V3_LIVE_ROW_SETTING` (the tags published with the last v3 run). The control-table row wins when its date is the same or newer. A row tagged since the last v3 run has no work-package link yet, so the view matches it by name: slug(work package label) = row id, or slug(row name) (12/14, the Sakana case).
  - `SPD_UPCOMING_SHOW_V` turns tagged rows into list rows: other work (forecast kind `other` or `plan`) and sales deals (kind `deal`, hours from the v3 "all win" scenario, sized as if signed). Rows that are already dashboard projects are left out. The name shown is the row's name on the forecast page.
  - Tag changes reach the dashboard at the next numbers run (2:40 AM) or a Refresh, with no Airtable pull needed.
- **Notes (TLDR and next steps) and issue notes:** typed by people on this page. Saves happen only after typing; a 5-second lock, a re-read, and on a clash nothing is written and the person picks Combine both / Keep mine / Keep theirs. Every save logs before and after. Length limits never cut text silently.
- **Machine writes:** the Slack task may only add lines and issues, and may mark its own untouched issues resolved. The load task writes only `dash/*`. No job or agent may change or delete text a person typed.
- **Notes when a project changes key:** the Slack task copies a note to a new key that has none when exactly one old key shares a name with it. A re-key with no shared name (example 12/3: `termeng` to the O64 record) must be copied by hand, with a history entry. Old notes are never deleted.
- **Approvals:** only the page owner decides. Decisions apply at the next night or Sync now.

## 8. Deploy and roll back

Set up first: `export CLOUDSDK_PYTHON=$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11 PYTHONWARNINGS=ignore PATH="$HOME/google-cloud-sdk/bin:$PATH"` (memory notes say the 3.10 uv Python also works; `~/gcloud-login.sh` sets it). If gcloud's login has expired, Matt runs `sh ~/gcloud-login.sh`. Project `sheets-mcp-503412`, region `us-west1`.

**`./deploy.sh`** (rewritten 12/14) builds `job/` from this repository once, deploys it to the service `spd-build-svc`, then points the jobs `spd-pull` and `spd-build` at the same image. `./deploy.sh gate` deploys `gate/`. Every flag restates the live settings read on 12/14 (service account, memory, CPU, timeouts, one instance, environment, the Cloud SQL connection, the gate's secret), so a deploy changes only the image. It refuses to run with uncommitted changes in `job/`. If you change a setting on purpose, change it in the script too. It no longer copies anything from `~/supply_project_dash_1124` or the tracker folder: `job/` is the only source. The commands in the table below do the same steps one at a time.

| Piece | Deploy | Roll back |
|---|---|---|
| Build service `spd-build-svc` (`job/`) | `cd job && gcloud run deploy spd-build-svc --source . --region us-west1 --project sheets-mcp-503412 --quiet` (keeps the existing settings: private, 1 GiB, timeout 300, one instance, `python server.py`, Cloud SQL instance attached). Current revision 12/15: `spd-build-svc-00036-2wj`; before it `00035-7sh` (12/14 Refresh crash fix), `00034-hqp` (12/13 tags from PostgreSQL), `00033-xpk` (12/13 Refresh). | `gcloud run services update-traffic spd-build-svc --region us-west1 --to-revisions <revision>=100`. Afterwards a new deploy stays pinned until you run `update-traffic --to-latest`. Or check out the old commit and deploy. |
| Airtable pull job `spd-pull` (same `job/` code) | `cd job && gcloud run jobs deploy spd-pull --source . --region us-west1 --project sheets-mcp-503412 --set-cloudsql-instances sheets-mcp-503412:us-west1:ain-forecast-v3 --quiet`. **Redeploy it whenever `pull()` or `pull_tags()` changes;** the nightly 1:30 AM pull runs this job, not the service. | Deploy the old commit the same way. |
| By-hand build job `spd-build` | Nothing schedules it; only `run_chain.sh` and people run it. Since 12/14 it runs the same image as `spd-build-svc` (`spd-build-svc@sha256:5055bcb0…`, built from `job/` at 12/14; was `spd-build@sha256:06d30d71…` from before 12/13). `deploy.sh` keeps it on the service's image. Add `--update-env-vars FORCE=1` to one execution to rebuild unchanged inputs. | `gcloud run jobs update spd-build --region us-west1 --image <older digest>` |
| Gate `spd-gate` (`gate/`) | `cd gate && gcloud run deploy spd-gate --source . --region us-west1 --allow-unauthenticated --set-secrets GATE_TOKEN=spd-gate-token:latest`. It also serves the Recruiter Offers page's files (`/rec/`). | Older commit, same command. |
| Snowflake task SQL (`10_mapping`, `20_numbers`, `30_unload`) | Edit, then `./stage_sql.sh` (copies to `spd/sql/` and checks sizes). An edit does nothing until staged. | `git checkout <commit> -- sql/<file>` then `./stage_sql.sh`. |
| Views and procedures | `uv run -q --with pandas --with pyarrow --with snowflake-connector-python python ~/run_sql_file.py <file>` (runs as `DAAS_STRATEGY_ADMIN` through the local Snowflake helper; start it first with `uv run ~/sfd.py start`). The Snowflake connector tool runs as `SNOWFLAKE-TRANSFORMER`, cannot create objects in STRATEGY and cannot see some grants. | Run the file from the older commit. |
| The page (`job/page.src.html` to the claude.ai page) | Deploy the service so builds bake the same page; rebuild; publish the built `spd/site/dashboard.html` to artifact `3uYEUjqT2NRW5fTTyB95gy` **without** `capabilities`; copy it to `site/dashboard.html` and commit. Never publish `page.src.html` itself (it holds placeholders). Current version v51 (12/14). | Publish `site/dashboard.html` from the older commit to the same artifact. |
| Snowflake task timing | `sql/40_tasks.sql` | |
| Gate password | Matt only: he runs `make_gate_secret.sh` in his own terminal, pastes the new password into the load task in the claude.ai web page, then `gcloud run services update spd-gate --region us-west1 --update-secrets GATE_TOKEN=spd-gate-token:latest`. The Recruiter Offers load task uses the same gate. | |

## 9. How to test a change end to end

1. Commit the change on a branch or on main (no `.pre_` copies).
2. SQL: run it through the **task** (`execute task SNORKEL_DB.STRATEGY.SPD_MAPPING_TASK`, then `SPD_NUMBERS_TASK`; the unload follows), not only by hand. The task role cannot read some schemas your own role can (`CLEARWATER_SANDBOX`, 11/25).
3. Wait for a **new run id** in `spd/site/status.json` (`gcloud storage cat gs://snorkel-supply-allocations-mirror/spd/site/status.json`). Do not trust "SUCCEEDED" rows in task history; an old row can look like your run.
4. Check `status.json`: `state` OK, `projects`, `active`, `warnings`.
5. Page changes: test first on the private copy "Notes Save Test" (artifact `FicEvncE2j8hELafK57oe8`, its own store with made-up rows). For note saving, test the stale-box case and the clash buttons in a browser. Chrome tools cannot see inside the page frame; use screenshots.
6. After every publish, open the live page and confirm the header shows a refresh time, not "Loading…". A syntax check does not catch bad data.
7. **Press Refresh all data on the live page** and wait for "New data is ready". Testing the SQL chain alone missed the 12/14 crash.
8. Check the thing you changed on the page (the project, the upcoming row, the note).
9. Commit `site/dashboard.html` after each publish, and push.

## 10. Lessons learned and past breakages

| Date | What broke | Fix and lesson |
|---|---|---|
| 11/25 | `SPD_SYNC_MAPPING_TASK` failed: the task role cannot read `CLEARWATER_SANDBOX`. | Mapping reads a hand copy, `SPD_USE_CASE_MAP_COPY`. Test by running the task. |
| 11/25 | Reading or updating the load task through RemoteTrigger echoed its password into the session. | Never get, list, run or update that task through RemoteTrigger. Judge it by its run list and by `dash/current`. |
| 11/25 | A poll saw old SUCCEEDED task rows and reported done at once. | Wait for a new run id in `status.json`. |
| 11/25 | Another session renamed the morning check task. | Before editing a Claude task, read it and check it is still this page's. |
| 11/27 | One Airtable read hung and failed the tracker build. | Retries added to `airtable_feeds._get`. `main.py`'s own `airtable()` still has none. |
| 11/30 | A "last plan week" fallback for Mosaic baked a stale need. | Matt rejected it: Mosaic uses the same week as every project, from Hollie's Airtable; plan carry-over skips Mosaic. |
| 12/2 | Cheetah showed 0 in every domain: it was not on the hand list for the AI sorter. | No hand list: any project with two or more plan domains gets the sorter. Experts no rule places show as "Activation domain unmapped". |
| 12/3 | Pawan lost a Reflection note: the page saved on every focus-out, so an old tab overwrote newer text. | Safe save (section 7). A browser test on 12/4 found two more faults in the 12/3 fix (clash test compared with the wrong copy; clash buttons vanished mid-click). Never claim a save is safe from reading code. |
| 12/4 | Page stuck on "Loading…": a forecast row at 0 hours gave NaN, which broke the page's JSON. | `allow_nan=False` fails the build instead; the view falls back to a name or key; rows with no hours show "TBD". |
| 12/10 | `SPD_PODS.PKEY` and `MS_PD_LAB.PKEY` were too narrow for keys made from Airtable record ids (17 characters). | Widened (to 100 and 200). No script recreates `MS_PD_LAB`. |
| 12/10 | `run_chain.sh` hung 40 minutes at its local Snowflake step. | Run `execute task` through the Snowflake connector, then let the build wake, then load by hand. |
| 12/10 | Three projects Nina expected were missing: their Airtable status changed after the night's pull. | Refresh (now a button). |
| 12/12 to 12/13 | Page stopped updating for two days: Telemanus went Paused, total active experts fell from 372 to 149 for the same week, and the guard failed every build. | Guard compares only projects on both lists; projects that left are a warning. |
| 12/13 | `SPD_PULL_WAIT` failed: "Unsupported statement type LIST_FILES". | Reads `metadata$file_last_modified` instead. |
| 12/14 | Refresh crashed: "Unexpected token 'q', "queued" is not valid JSON". The procedure answers plain text; the page parsed it as JSON. | `sql()` in the page returns non-strings as they are and falls back to the raw string (page v49, `spd-build-svc-00035-7sh`). Test the button itself. |
| 12/14 | A newly tagged Sakana row did not show: no work-package link until the next v3 run. | Name match in `SPD_ROW_SETTING_V`. |
| 12/14 | Gondolin left the upcoming list: v3 changed its kind from `other` to `plan`. | `SPD_UPCOMING_SHOW_V` takes kind `other` or `plan`. |
| 12/14 | DDL through the Snowflake connector tool failed or could not see grants. | Run DDL with `~/run_sql_file.py` (section 8). |
| 12/15 | The tracker's nightly chain A failed every night 12/11 to 12/15: the data team renamed `PROJECT_ID` to `PIPELINE_ID` in `BASE.SUBMISSION_LIFECYCLE_LOG`, read by step 05 (Otter's accepted datapoints). Chain B (activation rates, and the scope sync in its step 11) and the tracker unload run only after A succeeds, so they stopped too. Three pipelines Matt mapped by hand on 12/14 (Red Team Pilot x2, analog chip design) reached the crosswalk but not the supply scope. | Fixed `tracker-refresh/05_dp_chain.sql` line 131 (backup `.bak.1215`; that folder is not in git), staged with `stage_sql.sh`. Added the 5 missing scope rows by hand: `sql/_scope_sync_1215.sql`. The morning check does not watch tracker task failures. |

## 11. Open items and things that look wrong

1. ~~Refresh objects not in git~~: saved in `sql/live_ddl/` on 12/14. ~~Rule table rows only in Snowflake~~: the rows of `SPD_UPCOMING_TAG_RULE` and `SPD_PLAN_ALIAS` are in `sql/live_ddl/rule_table_rows.sql` since 12/15.
2. ~~Two versions of `SPD_UPCOMING_SHOW_V`~~: fixed 12/14. `sql/05_upcoming_pick.sql` no longer defines the view; `sql/upcoming_show_v3.sql` is the one source, and its body matches the live view (as does `sql/spd_row_setting_v.sql`; only the column list GET_DDL adds differs).
3. ~~`deploy.sh` out of date~~: rewritten 12/14 (section 8) and first run 12/15, so the build service and both jobs now run the code in git, including the 12/14 Refresh change (page v51).
4. **Stale comments in `job/main.py`:** the top note says a Claude task publishes `dashboard.html` (it loads `db_*` files; the page is not republished nightly); `build()` says "Runs every 5 minutes" (it is woken by the bucket); `fcst_run` says Forecast 2.0 `F2_COVERAGE_WEEK`, run by hand (it is v3, hourly on weekdays).
5. **Names instead of ids** (the standing rule is ids): `SPD_ALLOC_MAP` maps allocation-funnel project names to keys, so any project not in it shows "No allocation record" in the deep-dive; `main.py` checks keys `mosaic` and `blacklodge` by name and has a fixed `ORDER` list; `20_numbers.sql` reads Shasta's datapoints by codename; `SPD_PLAN_ALIAS` and `SPD_FCST_MATCH` match by exact name.
6. **`SPD_USE_CASE_MAP_COPY` goes stale** until the data team grants `DAAS_STRATEGY_ADMIN` read on `V_PROJECT_USE_CASE_MAP`.
7. **Tracker retirement:** the plan tables, crosswalk filter and Shasta table come from the Excel tracker's chain (SQL moved into `tracker_chain/` on 12/15; keep and drop lists in `README.md` section 4). `10_mapping.sql` restates the tracker's count filter (step 04 `MS_XW_F`); if that filter changes, change both.
8. ~~Non-owner Refresh updates only that person's tab~~: fixed 12/14 (page v51, `dash` write `interact`).
9. **Morning check** cannot tell a failed build from a failed load.
10. ~~Task instruction copies may be stale~~: checked 12/15. `tasks/slack_todos_prompt_1204.txt` matches the live Slack task word for word (last edited 12/4); copies of the codename search and morning check tasks added as `tasks/codename_search_prompt.txt` and `tasks/morning_check_prompt.txt`. The nightly data load task is not copied (it holds the password). After editing any task, update its copy here.
11. **`main.py` Airtable read has no retry** (the tracker's copy has one).
12. Old Forecast 2.0 tables (`F2_RADAR`, `F2_PAGE_STATUS_LIST`) are unread; dropping them needs Matt's yes.
13. Known data oddities (12/1, may have changed): Terminal Engineering (Google)'s plan was broken; Mojave had a plan with no weekly rows; some new projects have no plan rows.
14. ~~Crosswalk end dates off by one~~: fixed 12/14. `MS_XWALK_CUTOFF.ACTIVE_TO` is exclusive; `20_numbers.sql` now keeps a pipeline in the week while `active_to > wk0` (was `>=`) and counts weekly work while `created_at < active_to` (was `< active_to + 1 day`), the same rule as the tracker's 04 and 05. Copperhead's 22 closed pipelines keep their 12/6 end date (no work after 12/5); only 076c70d4, 5f88784c, 9ff1d766 count.
15. **Confirm the 12/16 tracker run:** `TRACKER_CHAIN_A_TASK`, `TRACKER_CHAIN_B_TASK` and `TRACKER_UNLOAD_TASK` should all show SUCCEEDED after 2:15 AM PT 12/16. Chains B and the later part of A had not run since 12/10, so another renamed column could still surface there.
16. **Active pipelines in neither map (12/15), decided by Matt the same day:** added by hand to both maps (`sql/_pipeline_adds_1215.sql`, tracker step 3y16): `HC-Leo-Imaging` (8c3fe808…) under HC-Leo, and `telemanus_openended` (eda0dabb…) under Telemanus. Declined three AI suggestions for HC-Leo that are old Terminus queues. Not mapped, by decision: `Meerkat_Samples`, `Koala Samples v2`, `Cedar Samples` (no Airtable project yet; Pawan to file requests, then the name match finds them), `Merlot` (forecast other work, no need, no work since 12/7), `[Production]Daedalus_Project_Shadow_Brief_Validation` (draft; the matcher adds it once published), `Mosaic-Task-Check` (a check step, not delivery). Open: why Telemanus left the Airtable list; [TML] CritPT (`recJuDlKPAAicVYUd`) still has no pipeline (ask Pawan).

## 12. Change log (reconstructed)

Built from the backup file names (`<file>.pre_<change>_<MMDD>`), deploy logs and memory notes. From 12/14 on, use `git log`.

| Date | Change | Files |
|---|---|---|
| 11/24 | First page: Airtable project list by hand, per-project numbers, domain split, issues seeded from Slack. | (outside this repo, `~/supply_project_dash_1124`) |
| 11/25 | Nina's asks: AIN owner, editable summary and next steps, pods, upcoming projects. Nightly cloud chain built: Airtable pull job, Snowflake mapping/numbers/unload tasks, build on file arrival, gate service, four Claude tasks. Mapping writes the crosswalk and supply scope live (13:06 PT). AI pipeline matching, Sync now, codename suggestions, page loads data from its store. | `10_mapping.pre_live`, `.pre_ai2`, `.pre_codesuggest`, `20_numbers.pre_fcstlists`, `30_unload.pre_fcstlists`, `gate/main.pre_rec_1125` (gate also serves the Recruiter Offers page) |
| 11/30 | Mosaic counted from Hollie's Airtable in the same week; "Data refreshed" stamp; samples become a column and filter; Airtable retries in the tracker copy. | `main.pre_mosaic_1130`, `.pre_stamp_1130`, `.pre_samples_1130`, `.fallback_1130`, `30_unload.pre_mosaic_1130`, `airtable_feeds.pre_retry_1130` |
| 12/1 | Early Onboarding status added; chart runs to the plan's last week; numbers read Forecast 2.0; "Clarification needed" tag (`fcnote/all`); Daedalus codename. | `main.pre_earlyonb_1201`, `.pre_f2_1201`, `20_numbers.pre_f2_1201`, `30_unload.pre_f2_1201`, `_codename_daedalus_1201.sql` |
| 12/2 | AI domain sorter for every multi-domain project; "Activation domain unmapped"; trailing 7 days view. | `main.pre_t7_1202`, `mosaic_week.pre_t7_1202`, `20_numbers.pre_t7_1202`, `30_unload.pre_t7_1202` |
| 12/3 | Blank status plus second-field Early Onboarding counts; hand pods for new projects; Gerbil is Real World (Google CAD); safe note saving; hand-picked upcoming list in two groups; notes like the WBR page (author, who is editing, clash choice); sticky header. | `main.pre_stage_1203`, `.pre_pick_1203`, `00_seeds.pre_o35pod_1203`, `.pre_tbed6_1203`, `30_unload.pre_pick_1203`, deploy logs `safesave`, `authors`, `pick`, `stage` |
| 12/4 | Upcoming list from the forecast page's radar column; note carry-over by shared name; issue notes protected; NaN fix and "TBD". | `main.pre_notecarry_1204`, `.pre_nanfix_1204`, `05_upcoming_pick.pre_notecarry_1204`, `.pre_nanfix_1204`, `.pre_radar2_1204`, `20_numbers.pre_notecarry_1204`, `30_unload.pre_notecarry_1204`, `_f2_radar_1204.sql` |
| 12/7 | Upcoming rows show the forecast page's exact row name. | `05_upcoming_pick.pre_fcname_1207` |
| 12/10 | Second Airtable file with every status (for the forecast); 7-day view uses the current week's plan; pod falls back to Airtable Project Pod; tags replace the status field for the upcoming list. | `main.pre_allstatus_1210`, `.pre_atpod_1210`, `20_numbers.pre_t7cur_1210`, `.pre_atpod_1210`, `10_mapping.pre_atpod_1210`, `05_upcoming_pick.pre_tags_1210`, `run_chain.pre_pyarrow_1210` |
| 12/13 | Forecast 2.0 retired: numbers and upcoming list read AIN Forecast v3; same-week guard compares only common projects; Refresh all data button; tags read straight from v3 PostgreSQL. Page v47, v48. | `main.pre_guard_1213`, `.pre_pgtags_1213`, `server.pre_refresh_1213`, `page.src.pre_refresh_1213`, `requirements.pre_pgtags_1213`, `20_numbers.pre_v3_1213`, `30_unload.pre_v3_1213`, `05_upcoming_pick.pre_v3_1213`, `backup_1213/` |
| 12/14 | Refresh crash fixed (page v49, `spd-build-svc-00035-7sh`); name match for newly tagged rows; plan-backed rows stay on the upcoming list; code put under git (commit 6a5f0c4); this file. Later: `deploy.sh` rewritten to use only this repository and the live settings; live Snowflake definitions saved in `sql/live_ddl/`; `05_upcoming_pick.sql` stops defining the view; job `spd-build` moved to the service's current image (generation 35). | `page.src.pre_refreshfix_1214`, `backup_1213/spd_row_setting_v.pre_namematch_1214`, `backup_1213/upcoming_show_v3.pre_plans_1214` |
| 12/15 | First run of the rewritten `deploy.sh`: `spd-build-svc-00036-2wj`, jobs `spd-pull` and `spd-build` on the same image (`sha256:8c5ec3b6…`), so the nightly build bakes the 12/14 Refresh change (page v51). Forced rebuild 9:59 AM PT checked OK. Rule table rows saved in `sql/live_ddl/rule_table_rows.sql`. Task instruction copies checked and the missing two added under `tasks/`. | git |
| 12/16 | Domain sorter input reads every version of a submission and puts the file name and review/quality-check text first (Gerbil was 70% "None of these"; tested: 46 to 0 unmapped ECs in the 7-day view). Deployed 12/16 (PR 5; `numbers.sql` staged to the bucket, 26,209 bytes). Labels for the four sorted projects were backed up to `MS_PD_LAB_PRE_1216` and cleared once (the job keeps existing labels), then mapping, tracker chain A/B, numbers and unload were run by hand; build `20261216T165915Z`, drift view empty. Result: Gerbil unmapped ECs 0 (7-day) and 3 (week). | `20_numbers.sql` (branch `claude/project-thread-wvock8`) |
| 12/17 | Matt asked for pipeline `38fdaf62-3eff-4e6d-b658-c2e4ee8e5012` (platform name "Koala Samples v2", published 12/9) to be mapped to Crit Pt. Open item 16 had listed Koala Samples v2 as unmapped and CritPT as having no pipeline. | Added by hand to `MS_PROJ_XWALK` and `SUPPLY_PROJECT_SCOPE` under codename `TML CritPT` (`sql/_pipeline_adds_1217.sql`, tracker step 3y17), then ran the refresh chain. |

The backup copies are on Matt's laptop only (ignored by git). Diff one against the current file to see a change in full.

## 13. Files in this repository

- `job/main.py`: Airtable pull, forecast tag pull, page build. `job/server.py`: the service wrapper (pull on `_pullreq.csv`, build otherwise). `job/mosaic_week.py`: Mosaic weekly counts. `job/airtable_feeds.py`: copy of the tracker's file, used for Mosaic domain rules. `job/page.src.html`: the page template. `job/logo_*.b64`: logos. `job/mosaic_activated.json`: old Mosaic snapshot.
- `gate/main.py`: read-only, password-locked hand-off of built files.
- `sql/00_seeds.sql` to `sql/40_tasks.sql`: setup, nightly steps and task timing. `sql/spd_row_setting_v.sql`, `sql/upcoming_show_v3.sql`: the two live views. `sql/_*.sql`: one-off checks and fixes, kept for reference.
- `sql/live_ddl/`: live definitions of Snowflake objects no other file defines (read with GET_DDL, 12/14).
- `tracker_chain/`: the Excel tracker's Snowflake steps (moved here 12/15; `~/Documents/tracker-refresh` links to these files). Some build tables this page reads; `README.md` section 4 says which. `tracker_chain/stage_sql.sh` uploads them for the three `TRACKER_*` tasks.
- `_mkproc.py`, `_mkcode.py`, `_mkstatus.py`: one-off scripts that first made the Sync now, codename and status objects; out of date, see `sql/live_ddl/`. `carry.py`: obsolete.
- `deploy.sh` (section 8), `stage_sql.sh`, `run_chain.sh` (whole chain by hand; may hang at the local Snowflake step), `runsql.py`, `make_gate_secret.sh` (Matt only).
- `tasks/`: notes and copies of the Claude task instructions. `routine_load_prompt.md`: where the load task lives. `writing_rules_for_tasks.md`: paste into any task that writes text people read.
- `site/dashboard.html`: the page as last published.

## 12/16 change log: sync with the AIN Forecast Snowflake cutover
- Forecast moved off Google Cloud (12/15, AIN_Forecast PRs 13 and 20). `AIN_V3_RELEASE` is retired: `sql/20_numbers.sql` reads `released_at` from `AIN_V3_LIVE_RUN`. `AIN_V3_LIVE_*` are tables now; columns the dashboard reads are unchanged (checked against Snowflake 12/16: 2,592 demand rows, one run).
- Tags: `sql/spd_row_setting_v.sql` reads `AIN_V3_CTL_PAGE_RECORD` instead of the frozen PostgreSQL copy; `pull_tags()` removed from `job/main.py`. Follow-up (needs Matt): redeploy `spd-pull`/`spd-build-svc` with `./deploy.sh`, re-run the two SQL files in Snowflake, then drop the Cloud SQL attachment and `psycopg` from `deploy.sh` and `job/requirements.txt`.

- 12/16 (Matt): Project deep-dive filters stay in view while scrolling (`.panel[hidden]{display:none}` added; before it, a hidden tab panel still took space in a plain browser). The weekly Active experts line cannot follow the week, domain or source filters because `MS_PD_WEEKLY` counts by project, not by expert; the page now says so when filters are on. Allocated and Assigned-role lines and the funnel bars follow the filters. Page v53. Making Active follow filters needs a per-expert weekly table in the build.

# Supply Project Dashboard 2.0

Everything needed to refresh and maintain the Supply Project Dashboard 2.0, a private claude.ai page (https://claude.ai/artifact/3uYEUjqT2NRW5fTTyB95gy, owner Matt Spicer). For each project the AIN team is allocating to, the page shows active experts and accepted datapoints against the ramp plan, the allocation funnel, the team's notes and open supply issues, and upcoming work from the forecast.

This file is the overview. `CONTEXT.md` has the detail (every table, bucket path and Claude task, deploy and roll back, lessons learned, open items). Read `AGENTS.md` before changing anything.

Times below are Eastern (ET), with Pacific (PT) in brackets. Snowflake tasks and Cloud Scheduler run on New York time. Claude scheduled tasks run on UTC, so in summer they run an hour later in local time.

## 1. How the page gets its data, end to end

Every night, in this order:

| ET (PT) | Step | What it does |
|---|---|---|
| 3:00–3:55 (12:00–12:55) | Cloud Run export jobs: `gsheet-export`, `recruiter-sheet-export`, `staffing-config-export`, `ramp-plan-export` | Copy Google Sheets and Airtable into the storage bucket: the Supply Allocations sheet (who was allocated where), the recruiter roster, and the ramp plans with their Airtable intake records. |
| 4:00 | Snowflake `GSHEET_MIRROR_TASK`, then `SUPPLY_ALLOC_STAGE_ALL_TASK`, `RECRUITING_SHEET_MIRROR_TASK`, `ALL_POST_ALLOCATION_FUNNEL_TASK` | Load those sheets into Snowflake and rebuild `ALL_POST_ALLOCATION_FUNNEL`: every allocated expert, by project, date and source. |
| 4:10, 4:15 | `RAMP_PLAN_INTAKE_LIVE_TASK`, `RAMP_PLANS_LONG_TASK` | Load the ramp plans and intake records. Each refuses a file more than 26 hours old. |
| 4:30 (1:30) | Cloud Run job `spd-pull` | Reads the live Airtable project list (which projects show, owner, pod, samples) and the tags people set on the forecast site. Writes them to the bucket. |
| 4:45 (1:45) | `SPD_MAPPING_TASK` (`sql/10_mapping.sql`) | Matches each project to its platform pipelines. Applies the owner's approvals. Adds new pipelines to both pipeline maps (section 3). |
| 5:15 (2:15) | `TRACKER_CHAIN_A_TASK`, then `TRACKER_CHAIN_B_TASK` and `TRACKER_UNLOAD_TASK` (`tracker_chain/`) | The old Excel tracker's Snowflake steps. Several build tables this page needs: plan need by week and domain, the filtered pipeline map, Shasta's accepted datapoints, and the scope sync. See section 4. |
| 5:40 (2:40) | `SPD_NUMBERS_TASK` (`sql/20_numbers.sql`), then `SPD_UNLOAD_TASK` (`sql/30_unload.sql`) | Counts active experts and accepted datapoints per project and domain, reads the forecast, picks pods and the upcoming list, and writes the build inputs to the bucket. The last file written wakes the build. |
| seconds later | Cloud Run service `spd-build-svc` (`job/`) | Builds and checks the page data. On a failed check it keeps the last good run. |
| 6:15 (3:15) | Claude task "nightly data load" | Copies the new run into the page's shared store, so everyone sees it. |
| 6:25 (3:25) | Claude task "Slack to-dos and open issues" | Adds next steps and open issues from Slack. Never changes what a person wrote. |
| 6:45 (3:45) | Claude task "morning check" | Messages Matt. It does not watch the tracker steps, so a failure there can go unnoticed (it did, 12/11 to 12/15). |

The AIN Forecast v3 runs on its own schedule (every 15 minutes on weekdays, 7 AM to 7:45 PM ET) from its own repository. The numbers step reads whatever run v3 last published.

**Refresh during the day.** "Refresh all data" on the page (or `call SNORKEL_DB.STRATEGY.SPD_REFRESH_REQUEST()`) runs the same steps from `spd-pull` to the build, then writes the result to the page. It does not re-run the tracker steps or the 4 AM loads. To refresh those too, run `execute task SNORKEL_DB.STRATEGY.TRACKER_CHAIN_A_TASK` first and wait about 6 minutes for all three tracker tasks to succeed.

## 2. Data sources

| Source | What the page uses it for | How it arrives |
|---|---|---|
| Airtable, Supply base, Projects table | Which projects show (status Actively Allocating, Steady State or Early Onboarding), codename, owner, pod, samples marker | Live API, read by `spd-pull` |
| Airtable, "Project Mosaic Ops Dash" | Mosaic's activity, which happens off the platform | Live API, read at build time |
| Platform data (`SNORKEL_DB.RAW_PUBLIC_V`: pipelines, submissions, reviews, assignments, user roles) | Active experts, accepted datapoints, roles, pipeline names | Fivetran. Always read `RAW_PUBLIC_V`, never the frozen `RAW_PUBLIC`. |
| Data team tables (`SNORKEL_DB.BASE.SUBMISSION_LIFECYCLE_LOG`, `SUBMISSION_PIPELINE_STATUS`) | Accepted datapoints for one project (Otter) | Owned by the data team. They renamed `PROJECT_ID` to `PIPELINE_ID` in December, which stopped the tracker steps for five nights; check here first when a tracker step fails on an unknown column. |
| Supply Allocations sheet | The allocation funnel (who was allocated, when, from which source) | `gsheet-export`, then the 4 AM tasks, into `STRATEGY.ALL_POST_ALLOCATION_FUNNEL` |
| Ramp plans and Airtable ramp plan intake | Plan need by week and domain | `ramp-plan-export`, then the 4:10 and 4:15 tasks, then tracker step 01 into `MS_PLAN_LONG_T7` and `MS_PLAN_DOMAINS_T7` |
| AIN Forecast v3 | Pods, the "Differs from forecast" tag, the upcoming projects list | Published views in `SNORKEL_DB.COWORK_SCRATCH` (`AIN_V3_LIVE_*`), plus the tags on its pages (its PostgreSQL database, read by `spd-pull`) |
| Slack | Next steps and open issues | Claude tasks; channel list in the page's store |
| The page's own store | Notes, issues, approvals, the loaded run | Written by people on the page and by the Claude tasks |
| Hand tables in Snowflake | Project keys, fallback pods, codenames, name aliases | `sql/00_seeds.sql` and the tables listed in `CONTEXT.md` section 3 |

## 3. The two pipeline maps

A project's numbers come from the pipelines mapped to it. Two tables hold that mapping and must list the same pipelines:

- `STRATEGY.MS_PROJ_XWALK`, the crosswalk: pipeline to project codename. The page counts from this.
- `STRATEGY.SUPPLY_PROJECT_SCOPE`: which pipelines count when measuring whether an allocated expert started work (activation rates).

Rows get in three ways:
1. **The mapping job** adds pipelines it finds under a project's linked platform project, or that the owner approved on the page. It takes back only rows it added itself, for example when a project leaves the Airtable list.
2. **By hand**, in `tracker_chain/03_xwalk_and_rules.sql` (one dated step per change, by pipeline id). Hand rows are never taken back by the job.
3. **The scope sync** (`tracker_chain/11_fix_funnel_scope.sql`) copies crosswalk rows into the scope each night. It runs only when tracker chain A succeeds.

`STRATEGY.SUPPLY_SCOPE_XWALK_DRIFT_V` lists any pipeline in one map but not the other. It should return no rows. It compares against the filtered crosswalk (`MS_XW_F`), so a hand row shows as drift until tracker chain A next runs.

## 4. The tracker steps this page depends on

The Excel Supply Project Status Tracker is being retired. Its Snowflake steps run as one chain of three tasks, and some of them build tables this page reads. Their SQL lives in `tracker_chain/`; the old folder `~/Documents/tracker-refresh` now links to these files, so nothing else had to change.

| File | Needed by the page? | Builds |
|---|---|---|
| `01_plan_domains.sql` | Yes | `MS_PLAN_LONG_T7`, `MS_PLAN_DOMAINS_T7`: plan need by week and domain. The only plan feed. |
| `02_honeybee_plan.sql` | Yes | Adds plan rows for projects whose plans are built by hand (Honeybee, Black Lodge and others) to `MS_PLAN_DOMAINS_T7`. |
| `03_xwalk_and_rules.sql` | Yes | The crosswalk's hand rows, end dates (`MS_XWALK_CUTOFF`) and domain rules. |
| `04_actives_chain.sql` | Yes | The filtered crosswalk `MS_XW_F` and the reporting windows that step 05 and the scope sync use. |
| `05_dp_chain.sql` | Yes | `MS_T7_DPSUBS_W`: accepted datapoints, which the page uses for Shasta. |
| `11_fix_funnel_scope.sql` | Yes | The scope sync (section 3). |
| `23_asimov_deepdive.sql` | No, Excel only | An Asimov table for the workbook. |
| `08`, `09`, `10`, `12` | No, Excel only | The workbook's allocation pipeline, rate model and forecast tab. Step 11 runs between them in chain B. |
| `21_unload_tracker_csvs.sql` | No, Excel only | Writes the workbook's inputs to the bucket for the `tracker-build` Cloud Run job. |
| `22_tracker_tasks.sql` | Yes | Defines the three Snowflake tasks. |
| `stage_sql.sh` | Yes | Joins the files into `chainA.sql`, `chainB.sql` and `unload.sql` and uploads them. |

Chain A runs 01, 02, 03, 04, 05, 23. Chain B runs 08, 09, 10, 11, 12. The unload runs 21. Each runs only after the one before it succeeds.

**When the Excel tracker is retired:** keep 01 to 05 and 11 as a page-only chain; drop 23, 08, 09, 10, 12, 21, the `tracker-build` Cloud Run job and its 6:15 AM ET schedule. The Python steps in `~/Documents/tracker-refresh` and `~/Documents/tracker-build-job` build only the workbook and are not kept here.

## 5. Changing things

- **Snowflake tasks run the copy in the bucket, not the file on disk.** After editing SQL, upload it: `bash stage_sql.sh` for `sql/` and `bash tracker_chain/stage_sql.sh` for the tracker steps. Both check the upload byte for byte.
- **Map a pipeline by hand:** add a dated step to `tracker_chain/03_xwalk_and_rules.sql` (keep `;` out of comments), stage it, run the insert, and add the matching scope row (example: `sql/_pipeline_adds_1215.sql`). Then check the drift view.
- **Approve or decline a suggested mapping:** the page owner, on the approvals tab. Decisions apply at the next night or the next Refresh.
- **Deploy the Cloud Run code:** `deploy.sh` (see `CONTEXT.md` section 8).
- **Record every change here:** commit the code, and add a dated line to `CONTEXT.md` (lessons learned or open items) for anything done by hand in Snowflake, with the SQL saved under `sql/_<what>_<MMDD>.sql`.

## 6. When the numbers look wrong

1. Check the tasks: `select name, state, scheduled_time, error_message from table(SNORKEL_DB.INFORMATION_SCHEMA.TASK_HISTORY(scheduled_time_range_start=>dateadd(day,-2,current_timestamp()))) where name ilike 'TRACKER%' or name ilike 'SPD%' or name ilike 'ALL_POST%' or name ilike 'RAMP%' order by scheduled_time desc`. A failed tracker chain A also stops the scope sync.
2. Check the build: `gcloud storage cat gs://snorkel-supply-allocations-mirror/spd/site/status.json` (state, run id, warnings).
3. Check the maps: `select * from SNORKEL_DB.STRATEGY.SUPPLY_SCOPE_XWALK_DRIFT_V`.
4. Check for active pipelines in neither map, and whether the project is still on the Airtable list (only three statuses show).

## 7. What is not in this repository

Run logs, built data files (they hold expert-level rows), passwords and tokens, and old hand-made backup copies. The page itself is published from `site/dashboard.html`, but its live data sits in the page's store, not in git.

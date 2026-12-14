# Rules for agents working in this repository

Read `CONTEXT.md` before you change anything. These rules come from Matt Spicer, who owns the Supply Project Dashboard 2.0. If a rule here and a request seem to clash, ask Matt.

## Never
- Never view, print, fetch or change the password in the Claude task "Supply Project Dashboard: nightly data load" (`trig_012AYFCb2sRYKLrJzyCr5E4y`) or in Google secret `spd-gate-token`. Do not get, list, run or update that task through RemoteTrigger: each of those calls echoes the password. Only Matt changes that task, in the claude.ai web page.
- Never commit built data (`spd/site/*.json`, `ecs.json`, anything with expert-level rows), logs, passwords, tokens or keys. Never write personal email addresses into docs; use names.
- Never overwrite or delete text a person typed on the page (`tldr`, `issues` and their notes). Jobs and agents may only add. Every note write also writes a history document (`tldr_hist`, `issues_hist`). Never delete note documents when a project leaves the page.
- Never change a project's key: keys are the ids of its notes.
- Never set the forecast tags that choose upcoming projects. People set them on the AIN Forecast v3 site.
- Never publish `job/page.src.html` itself: it holds placeholders. Publish the built page.
- Never deploy from anywhere but this repository's committed files. `./deploy.sh` (and `./deploy.sh gate`) does this with the live settings; if you change a Cloud Run setting, change it in `deploy.sh` in the same commit.
- Never install a Snowflake object from a scratch file. Its definition lives in `sql/` (nightly steps and views) or `sql/live_ddl/` (everything else); edit that file, run it, commit.
- Never weaken a build check to make a run pass.

## Always
- Commit every change, with a message that says why, and push (`git push github main`). Do not make `.pre_` backup copies any more.
- After each publish of the page, copy the built page to `site/dashboard.html` and commit it.
- When republishing the page (artifact `3uYEUjqT2NRW5fTTyB95gy`), leave out `capabilities` so the page keeps them.
- Show every time in Pacific time, labelled PT.
- Point at projects by id (Airtable record id, Salesforce opportunity id, forecast project id), never by name, in new code and tables.
- Read Snowflake platform data from `RAW_PUBLIC_V`, never `RAW_PUBLIC`.
- Start the local Snowflake helper (`uv run ~/sfd.py start`) before the first local query of the day. Run DDL with `~/run_sql_file.py`, not the Snowflake connector tool.
- After editing `sql/10_mapping.sql`, `20_numbers.sql` or `30_unload.sql`, run `./stage_sql.sh`; the tasks run the staged copy.
- Test the way section 9 of `CONTEXT.md` says, including pressing Refresh all data on the live page. Say plainly what you did and did not test.
- Before editing a Claude scheduled task, read it and check it is still this page's task; other sessions share the list.
- Write for a reader with no context: short words, active voice, no acronyms or shorthand (`writing_rules_for_tasks.md`). Paste those rules into any Claude task that writes text people read.
- When you learn something, add it to `CONTEXT.md` (lessons, open items, change log) in the same commit.

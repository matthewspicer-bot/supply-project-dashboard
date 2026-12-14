# Supply Project Dashboard 2.0

Code behind the Supply Project Dashboard 2.0, a private claude.ai page (artifact 3uYEUjqT2NRW5fTTyB95gy) that shows, for each project AIN is allocating to, active experts and accepted datapoints against the ramp plan, with the team's notes and open issues.

- **`CONTEXT.md`**: the full hand-over: data sources, the nightly and Refresh paths, the page's data store, deploy and roll back, testing, lessons learned, open items and change log.
- **`AGENTS.md`**: rules to follow before changing anything here.

In short: `job/` (Cloud Run service `spd-build-svc` and job `spd-pull`) pulls Airtable and the forecast's tags and builds the page data; `sql/` holds the Snowflake steps; `gate/` hands built files to the nightly Claude task that loads them into the page; `site/dashboard.html` is the page as last published.

Not in this repository: run logs, old hand-made backup copies, built data files (they hold expert-level rows) and any password.

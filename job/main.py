#!/usr/bin/env python3
"""Supply Project Dashboard: nightly build, unattended. Holds no Snowflake login: Snowflake pushes CSVs to the bucket (spd/out/), this reads them.

MODE=pull   Airtable project list -> gs://<bucket>/spd/in/airtable_projects.csv   (runs BEFORE the Snowflake mapping task)
MODE=build  spd/out/*.csv -> summary.json, ecs.json, dashboard.html, mapq.json -> gs://<bucket>/spd/site/   (runs AFTER the unload task)

A Claude scheduled task then fetches spd/site/dashboard.html and publishes it. Nothing here can publish a Claude artifact.
"""
import base64, csv, gzip, io, json, os, re, sys, urllib.parse, urllib.request
from datetime import datetime, timezone, timedelta
from zoneinfo import ZoneInfo
import pandas as pd
from google.cloud import secretmanager, storage

PROJECT_ID = os.environ.get("PROJECT_ID", "sheets-mcp-503412")
BUCKET = os.environ.get("BUCKET", "snorkel-supply-allocations-mirror")
MODE = os.environ.get("MODE", "build")
HERE = os.path.dirname(os.path.abspath(__file__))
PT = ZoneInfo("America/Los_Angeles")
bkt = storage.Client(project=PROJECT_ID).bucket(BUCKET)

def log(m): print(f"[spd {datetime.now(PT):%H:%M:%S}] {m}", flush=True)
def secret(name):
    c = secretmanager.SecretManagerServiceClient()
    return c.access_secret_version(request={"name": f"projects/{PROJECT_ID}/secrets/{name}/versions/latest"}).payload.data.decode()
def put(path, data, ctype):
    b = bkt.blob(path); b.cache_control = "no-store"; b.upload_from_string(data, content_type=ctype); log(f"wrote gs://{BUCKET}/{path} ({len(data):,} bytes)")
def get_text(path, required=True):
    b = bkt.blob(path)
    if not b.exists():
        if required: raise SystemExit(f"FATAL: gs://{BUCKET}/{path} is missing")
        return None
    return b.download_as_text()
def age_hours(path):
    b = bkt.get_blob(path)
    return None if b is None else (datetime.now(timezone.utc) - b.updated).total_seconds() / 3600

# ---------------------------------------------------------------- pull
SUPPLY_BASE, PROJECTS_TBL = "apphjOsJHFKQsliXs", "tblwb5zZd143l94L8"
F = dict(name="fldaJJhZvvbv9uhhF", code="fldvkbVp3A0arYFzT", status="fldZi3SEGtacU0h6Z", phase="fld2veOj7DDdhGcAy", owner="fldMFxqBDgAgzW034", plat="fldMHquwfj6udtOiw", stage="fldEfKgdPmMGrTfAZ", pod="fldpHjDJFPAVUWUsD")   # pod = Airtable "Project Pod" (12/10 Matt: used when the forecast has no pod); stage = the second status field (Actively Tasking / Early Onboarding / Paused)
STATUSES = ("Actively Allocating", "Steady State", "Early Onboarding")   # 12/1 Nina: Early Onboarding (Airtable option seluzuLDpZWtVK5Jc) also brings a project in
def airtable(pat):
    out, offset = [], None
    while True:
        q = [("returnFieldsByFieldId", "true"), ("pageSize", "100")] + [("fields[]", f) for f in F.values()]
        if offset: q.append(("offset", offset))
        req = urllib.request.Request(f"https://api.airtable.com/v0/{SUPPLY_BASE}/{PROJECTS_TBL}?{urllib.parse.urlencode(q)}", headers={"Authorization": f"Bearer {pat}"})
        with urllib.request.urlopen(req, timeout=60) as r: d = json.load(r)
        out += d.get("records", []); offset = d.get("offset")
        if not offset: return out
def sel(v): return v.get("name") if isinstance(v, dict) else v
# 11/30 Nina + Matt: samples = Enquiry Purpose (lookup from the Ramp Plan Intake) "Samples: Request supply"; SOT view viwmnGA1GgYDMfSpQ. Stored in the old "phase" column.
def purpose(v): return " / ".join(str(sel(x)) for x in v if x) if isinstance(v, list) else (sel(v) or "")
def pull():
    recs = airtable(secret("airtable-pat").strip()); now = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S +00:00"); rows = []; every = []
    for r in recs:
        f = r.get("fields", {}); st = sel(f.get(F["status"]))
        # 12/10 Matt: the forecast keeps a Paused project and keeps a deal under its project whatever the project's status, so it needs every
        # project with the status Airtable holds. They go to a second file; the dashboard's own file and list below do not change.
        own_ = f.get(F["owner"]) or []; own_ = own_ if isinstance(own_, list) else [own_]
        every.append([r["id"], (f.get(F["name"]) or "").strip(), (f.get(F["code"]) or "").strip(), st or "", sel(f.get(F["stage"])) or "", purpose(f.get(F["phase"])),
                      " / ".join(o.get("name", "") for o in own_ if isinstance(o, dict)), (f.get(F["plat"]) or "").strip(), now])
        # 12/3 Matt: a project with a blank Project Status but "Early Onboarding" in the second status field also comes in
        # (first case: [Google] - O64 - BDD - Umbrella Placeholder, the production Google CAD project). Closed projects stay out.
        if not st and sel(f.get(F["stage"])) == "Early Onboarding": st = "Early Onboarding"
        if st not in STATUSES: continue
        own = f.get(F["owner"]) or []; own = own if isinstance(own, list) else [own]
        rows.append([r["id"], (f.get(F["name"]) or "").strip(), (f.get(F["code"]) or "").strip(), st, purpose(f.get(F["phase"])), " / ".join(o.get("name", "") for o in own if isinstance(o, dict)), (f.get(F["plat"]) or "").strip(), now, sel(f.get(F["pod"])) or ""])
    if not 5 <= len(rows) <= 200: raise SystemExit(f"FATAL: Airtable returned {len(rows)} allocating, steady-state or early-onboarding projects; refusing to overwrite the list")
    buf = io.StringIO(); w = csv.writer(buf, quoting=csv.QUOTE_ALL); w.writerow(["rec_id", "use_case", "at_code", "status", "phase", "owner", "plat_id", "pulled_at", "at_pod"]); w.writerows(rows)
    put("spd/in/airtable_projects.csv", buf.getvalue(), "text/csv")
    buf = io.StringIO(); w = csv.writer(buf, quoting=csv.QUOTE_ALL); w.writerow(["rec_id", "use_case", "at_code", "status", "stage", "phase", "owner", "plat_id", "pulled_at"]); w.writerows(every)
    put("spd/in/airtable_projects_all.csv", buf.getvalue(), "text/csv")   # every project, every status: read by the forecast only (forecast2/11_plan_demand.sql)
    for name, head in (("decisions.csv", "id,decision,decided_at\n"), ("codename_suggestions.csv", "rec_id,suggestion,why\n")):   # the Snowflake load needs both files to exist
        if not bkt.blob("spd/in/" + name).exists(): put("spd/in/" + name, head, "text/csv")
    log(f"{len(rows)} projects; {len(every)} of every status")
    pull_tags()

def pull_tags():
    """12/13 Matt: Outlook tags are read straight from AIN Forecast v3's PostgreSQL (page_record, collection row_settings).
    One JSON line per row goes to spd/in/row_settings.json; Snowflake view SPD_ROW_SETTING_V prefers a row here over the
    tags published with the last v3 run when this one is as new or newer. The login (this service's Google account) can
    read page_record only. If the read fails, the old file stays and the status file says why."""
    inst = os.environ.get("AIN_CONTROL_INSTANCE", "sheets-mcp-503412:us-west1:ain-forecast-v3")
    user = os.environ.get("AIN_TAG_READER", "148208473874-compute@developer")
    status = dict(read_at=datetime.now(timezone.utc).isoformat(), source="AIN Forecast v3 PostgreSQL page_record (row_settings)")
    try:
        import google.auth, google.auth.transport.requests, psycopg
        creds, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/sqlservice.login"])
        creds.refresh(google.auth.transport.requests.Request())
        with psycopg.connect(host="/cloudsql/" + inst, dbname="forecast", user=user, password=creds.token, connect_timeout=20) as db:
            rows = db.execute("select item_key, value_json, revision, actor, updated_at from page_record where collection = 'row_settings'").fetchall()
        lines = [json.dumps(dict(row_id=k, data=json.loads(v), revision=r, actor=a, updated_at=u)) for k, v, r, a, u in rows]
        if not lines: raise RuntimeError("page_record has no row_settings rows; refusing to blank the tags")
        put("spd/in/row_settings.json", "\n".join(lines) + "\n", "application/json")
        status.update(state="OK", rows=len(lines))
        log(f"{len(lines)} Outlook tag settings read from PostgreSQL")
    except Exception as e:
        status.update(state="FAILED", error=f"{type(e).__name__}: {e}"[:400])
        log("WARNING: Outlook tags not refreshed from PostgreSQL: " + status["error"])
    put("spd/in/row_settings_status.json", json.dumps(status), "application/json")

# ---------------------------------------------------------------- build
ORDER = ['kora','suitelife','starfish','mosaic','hcsds','osworld','shasta','asimov','telemanus','cheetah','viper','mojave','termeng','hue','reflection','blacklodge']
UNM = 'Activation domain unmapped'   # 12/2 (Matt): anyone not placed in a plan domain lands in this row
COLS = dict(ad='PKEY LAB N B', dd='PKEY LAB N B', plan='CODENAME PLAN_DOMAIN DIMENSION QTY B', planwk='CODENAME WK Q', pdoms='CODENAME PLAN_DOMAIN SORT_ORD', pipeact='PKEY NAME N B', cls='PKEY', pdall='CODENAME PLAN_DOMAIN',
            weekly='PKEY WK ACTIVE', ec='PKEY AW SRC ALLOC_DOM RW SW SUB_DOM IN_ALLOC', tabrows='ID KIND PROJECT REC_ID PIPELINE_ID PLAT_ID VALUE ITEM SUB ECS_14D ACTION NEEDS WHY RATIONALE',
            upcoming='KEY NAME POD START_WK PEAK HRS W0 W1 ASOF BUCKET SORT KIND NAMES', fcst_range='W0 W1 ASOF')
def df(name):
    # Snowflake writes no file for a query with no rows, and the unload step empties the folder first: a missing optional file means "no rows".
    t = get_text(f"spd/out/{name}.csv", required=name not in COLS)
    if t is None: log(f"{name}.csv not written (no rows)"); return pd.DataFrame(columns=COLS[name].split())
    d = pd.read_csv(io.StringIO(t), dtype=str, keep_default_na=False, na_values=[""])
    d.columns = [c.upper() for c in d.columns]; return d
def num(x):
    try: return None if x is None or pd.isna(x) else float(x)
    except (TypeError, ValueError): return None
def nz(x): return None if x is None or (isinstance(x, float) and pd.isna(x)) or x in ('None', '') else x
def truthy(x): return str(x).strip().lower() in ('true', '1', 't', 'yes')
def src_label(s):
    if s is None or s in ('None', 'Unknown'): return 'Unknown'
    s = s.strip()
    if s == 'Crossing Hurdles': return 'BPO - Crossing Hurdles'
    return {'Snorkel EC': 'Existing network', 'Snorkel EC Marketplace': 'Existing network (marketplace)', 'recruiter_hireart': 'Recruiter (HireArt)', 'recruiter_remofirst': 'Recruiter (RemoFirst)', 'self_serve': 'Self-serve referral'}.get(s, s)

def build():
    # Runs every 5 minutes. Snowflake writes spd/out/_done.csv last; build only when that marker is newer than the last good page.
    done = bkt.get_blob("spd/out/_done.csv"); last = bkt.get_blob("spd/site/status.json")
    if done is None: log("no finished export in the bucket yet; nothing to build"); return
    if last is not None and last.updated >= done.updated and json.loads(last.download_as_text()).get("state") == "OK" and os.environ.get("FORCE") != "1":
        log(f"page is up to date (export {done.updated:%m-%d %H:%M} UTC, built {last.updated:%m-%d %H:%M} UTC)"); return
    wk = df("week"); WK = wk.WK0[0]; run_pt = wk.RUN_PT[0]; T7 = dict(start=wk.T7_FROM[0], end=wk.T7_TO[0], plan_wk=wk.T7_PLAN_WK[0])
    CLS = set(df("cls").PKEY); pdall = df("pdall")   # 12/2: projects with the AI domain pass come from Snowflake (two or more plan domains), not a hand list
    proj = df("proj"); tot = df("tot"); ad = df("ad"); dd = df("dd"); plan = df("plan"); planwk = df("planwk"); pdoms = df("pdoms"); pipes = df("pipes"); pipeact = df("pipeact"); weeklyd = df("weekly"); ec = df("ec"); tab = df("tabrows"); up = df("upcoming"); fr = df("fcst_range")
    prev = get_text("spd/site/summary.json", required=False); prev = json.loads(prev) if prev else None
    PREV = {p['key']: p for p in prev['projects']} if prev and prev.get('week') == WK else {}
    TOT = {r.PKEY: (int(float(r.ACTIVE)), int(float(r.DPS))) for r in tot.itertuples()}
    TOT7 = {r.PKEY: (int(float(r.ACTIVE_T7)), int(float(r.DPS_T7))) for r in tot.itertuples()}
    pa = {(r.PKEY, r.NAME, r.B): int(float(r.N)) for r in pipeact.itertuples()}
    mos_counts = mos_note = None
    try:
        os.environ["AIRTABLE_PAT"] = secret("airtable-pat").strip(); os.environ["TRACKER_OUT"] = "/tmp"
        sys.path.insert(0, HERE); import airtable_feeds
        mos_counts, mos_note, _ = airtable_feeds.mosaic_activated()
    except Exception as e: log(f"! Whole Company Simulations hand count unavailable: {e}")
    # 11/30 Matt: Mosaic uses the same reporting week as every project: experts with a task or completed interview that week (Hollie's Airtable)
    mos_week = mos_t7 = None
    try:
        import mosaic_week; from datetime import date as _d
        mos_week, mos_t7, mos_unpl = mosaic_week.activity(_d.fromisoformat(T7['start']), _d.fromisoformat(T7['end'])); mos_read = datetime.now(PT).strftime('%-m/%-d %-I:%M %p PT')
        if mos_unpl: log(f"! Mosaic: {len(mos_unpl)} active expert(s) no domain rule placed; they show as '{UNM}' (add a rule in airtable_feeds.MOSAIC_RULES)")
    except Exception as e: log(f"! Mosaic weekly activity unavailable: {e}")
    keys = sorted(proj.PKEY.unique(), key=lambda k: (ORDER.index(k) if k in ORDER else 999, k))
    P = []; warn = []
    for k in keys:
        g = proj[proj.PKEY == k]; t = g.CODENAME.iloc[0]; has_code = truthy(g.HAS_CODE.iloc[0])
        alts = [x.strip() for x in (nz(g.ALT_CODENAMES.iloc[0]) or '').split('|') if x.strip()]
        codes = ([t] + [a for a in alts if a != t]) if has_code else []
        phases = [nz(x) for x in g.PHASE]; status = g.STATUS.iloc[0]
        ptype = status   # the page makes one section per Airtable status (12/1: Early Onboarding added); 11/30: samples are a tag, not their own section
        samples = any((p or '').startswith('Samples') for p in phases)
        owner = ' / '.join(dict.fromkeys(x for x in (nz(o) for o in g.OWNER) if x)) or None
        cur = [r.PLAN_DOMAIN for r in pdoms[pdoms.CODENAME == t].itertuples()]
        ever = sorted(set(pdall[pdall.CODENAME == t].PLAN_DOMAIN))
        def split(b):
            """Domain rows for one view: b='wk' reporting week, b='t7' trailing 7 days."""
            pl = plan[(plan.CODENAME == t) & (plan.B == b)]
            need = {r.PLAN_DOMAIN: num(r.QTY) for r in pl[pl.DIMENSION == 'EC Headcount'].itertuples()}
            dpn = {r.PLAN_DOMAIN: num(r.QTY) for r in pl[pl.DIMENSION == 'Datapoints'].itertuples()}
            has_plan = len(pl) > 0
            a = {r.LAB: int(float(r.N)) for r in ad[(ad.PKEY == k) & (ad.B == b)].itertuples()}; d = {r.LAB: int(float(r.N)) for r in dd[(dd.PKEY == k) & (dd.B == b)].itertuples()}
            active, dps = (TOT if b == 'wk' else TOT7).get(k, (0, 0)); doms = []; method = ''
            if k == 'mosaic':
                wkc = ((mos_week or {}).get(str(WK), {}) if b == 'wk' else (mos_t7 or {}))
                span = 'this week' if b == 'wk' else 'in the trailing 7 days'
                if mos_week is not None:
                    method = f"The project runs off the platform. Active = experts who did a task or completed an interview {span}, from Hollie Wright's Project Mosaic Ops Dash in Airtable (read {mos_read})."
                    active = sum(wkc.values())
                else:
                    method = "The project runs off the platform; tonight's read of Hollie Wright's Project Mosaic Ops Dash in Airtable failed, so the count is missing."
                    active = 0
                for dn in sorted(set(list(need) + list(wkc)) - {UNM}):
                    doms.append(dict(d=dn, a=wkc.get(dn, 0), need=need.get(dn), dp=None, dpn=dpn.get(dn), kind='plan'))
                if wkc.get(UNM): doms.append(dict(d=UNM, a=wkc[UNM], need=None, dp=None, dpn=None, kind='none'))
            elif k in CLS:
                method = "Classifier: each submission is read and placed in one domain from the plan's list (current and earlier domains). Experts with no submission placed in a plan domain count in Activation domain unmapped."
                labs = set(a) | set(d); plan_names = [x for x in (cur or ever) if not (k == 'blacklodge' and x == 'Law')]
                for dn in plan_names: doms.append(dict(d=dn, a=a.get(dn, 0), need=need.get(dn), dp=d.get(dn, 0), dpn=dpn.get(dn), kind='plan'))
                for dn in sorted(labs - set(plan_names) - {UNM}, key=lambda x: -a.get(x, 0)):
                    doms.append(dict(d=dn, a=a.get(dn, 0), need=None, dp=d.get(dn, 0), dpn=None, kind='old'))
                if a.get(UNM) or d.get(UNM): doms.append(dict(d=UNM, a=a.get(UNM, 0), need=None, dp=d.get(UNM, 0), dpn=None, kind='none'))
            else:
                names = cur or ever
                if len(names) == 1:
                    method = 'One domain on every plan to date, so all work counts in it. No classifier needed.'
                    doms.append(dict(d=names[0], a=active, need=need.get(names[0]), dp=dps, dpn=dpn.get(names[0]), kind='plan'))
                else:   # no plan domains at all: no one can be placed
                    method = 'No ramp plan lists a domain for this project, so every active expert counts in Activation domain unmapped.'
                    doms.append(dict(d=UNM, a=active, need=None, dp=dps, dpn=None, kind='none'))
            return active, dps, need, dpn, has_plan, doms, method
        active, dps, need, dpn, has_plan, doms, method = split('wk')
        a7, d7, need7, dpn7, hp7, doms7, method7 = split('t7')
        t7v = dict(active=a7, dps=d7, need=(sum(v for v in need7.values() if v) if hp7 else None), dpneed=(sum(v for v in dpn7.values() if v) if hp7 else None), has_plan=hp7, doms=doms7, method=method7)
        tn = sum(v for v in need.values() if v) if has_plan else None; tdp = sum(v for v in dpn.values() if v) if has_plan else None
        pwk = {r.WK: float(r.Q) for r in planwk[planwk.CODENAME == t].itertuples() if num(r.Q) is not None}
        o = PREV.get(k)
        if not has_plan and o and o.get('has_plan') and k != 'mosaic':   # 11/30: Mosaic's plan weeks are all in SPD_PLAN_HIST; never carry an old need forward       # the plan table no longer holds this past week: reuse what was published for the same week
            has_plan, tn, tdp = True, o.get('need'), o.get('dpneed'); on = {x['d']: x for x in o['doms']}
            for x in doms:
                if x['d'] in on: x['need'] = on[x['d']].get('need'); x['dpn'] = on[x['d']].get('dpn')
            if k == 'mosaic':
                have = {x['d'] for x in doms}
                doms += [dict(d=x['d'], a=0, need=x.get('need'), dp=None, dpn=x.get('dpn'), kind='plan') for x in o['doms'] if x['d'] not in have]; doms.sort(key=lambda x: x['d'])
            if k not in CLS and k != 'mosaic' and len(o['doms']) == 1 and len(doms) == 1 and o['doms'][0]['d'] != UNM and doms[0]['d'] != UNM:
                doms[0]['d'] = o['doms'][0]['d']; doms[0]['need'] = o['doms'][0].get('need'); doms[0]['dpn'] = o['doms'][0].get('dpn'); method = o.get('method') or method
        if o: pwk = {**(o.get('planwk') or {}), **pwk}
        pl_ = [dict(n=r.NAME, s=r.SRCS, inc=truthy(r.INCLUDED), why=nz(r.WHY), a=pa.get((k, r.NAME, 'wk'), 0)) for r in pipes[pipes.PKEY == k].itertuples()]
        t7v['pipes'] = [dict(x, a=pa.get((k, x['n'], 't7'), 0)) for x in pl_]
        P.append(dict(key=k, use=list(g.USE_CASE), status=status, codes=codes, active=active, dps=dps, need=tn, dpneed=tdp, has_plan=has_plan, doms=doms, method=method, pipes=pl_,
                      off=(k == 'mosaic'), t7=t7v, planwk=pwk, owner=owner, pod=nz(g.POD.iloc[0]) or 'Not set', type=ptype, samples=samples, first_seen=(nz(g.FIRST_SEEN.iloc[0]) if 'FIRST_SEEN' in g.columns else None)))
    weekly = {}
    for r in weeklyd.itertuples(): weekly.setdefault(r.PKEY, {})[r.WK] = int(float(r.ACTIVE))
    if mos_week is not None:   # trend line uses the same Airtable count, not the platform test pipeline
        wks = set(weekly.get('mosaic', {})) | {w for w in mos_week if w <= str(WK)}
        weekly['mosaic'] = {wk: sum((mos_week.get(wk) or {}).values()) for wk in sorted(wks)}   # includes experts in Activation domain unmapped
    E = {}
    for r in ec.itertuples():
        ad_ = [x.strip() for x in re.split(r'\s*\|\s*', nz(r.ALLOC_DOM) or '') if x.strip()]
        sd_ = [x.strip() for x in (nz(r.SUB_DOM) or '').split(' | ') if x.strip() and x.strip() not in ('None of these', '(no answer)')]   # empty = unmapped; the page shows it that way
        aw = nz(r.AW); aw = aw[:10] if aw else None; ia = truthy(r.IN_ALLOC)
        E.setdefault(r.PKEY, []).append([aw, src_label(nz(r.SRC)) if ia else 'No allocation record', ad_, nz(r.RW), nz(r.SW), sd_, 1 if ia else 0])
    # 12/3 (Matt + Nina call): hand-picked rows in two groups, in the order set in SPD_UPCOMING_PICK; deals are sized as if signed
    ups = [dict(key=r.KEY, name=nz(r.NAME) or str(r.KEY), pod=nz(r.POD) or '', start=nz(r.START_WK), peak=round(num(r.PEAK) or 0), hrs=round(num(r.HRS) or 0), bucket=nz(r.BUCKET) or '', sort=int(num(r.SORT) or 0), kind=nz(r.KIND) or 'other',
                names=[x.strip() for x in (nz(getattr(r, 'NAMES', None)) or '').split(' | ') if x.strip()]) for r in up.itertuples()]   # 12/4: every name the row goes by, for carrying its note to the project it becomes
    BUCKETS = ['Waiting for contract signature', 'Active conversations']
    ups.sort(key=lambda u: (BUCKETS.index(u['bucket']) if u['bucket'] in BUCKETS else 9, u['sort']))
    D = dict(week=WK, t7=T7, projects=P, weekly=weekly, upcoming=ups)
    RUN = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ'); D['run'] = RUN
    # ---- checks: stop and keep yesterday's page rather than publish something broken
    if len(P) < 5: raise SystemExit(f"FATAL: only {len(P)} projects")
    if sum(p['active'] for p in P) == 0: raise SystemExit("FATAL: every project shows zero active experts")
    if prev:
        gone = sorted(set(p['key'] for p in prev['projects']) - set(p['key'] for p in P))
        if gone: warn.append("left the Airtable list since the last run: " + ", ".join(gone))
        # 12/13: compare only projects on both lists; a project that left Airtable (Telemanus paused 12/11) is a warning above, not broken data
        both = set(p['key'] for p in prev['projects']) & set(p['key'] for p in P)
        pa_, na_ = sum(p['active'] for p in prev['projects'] if p['key'] in both), sum(p['active'] for p in P if p['key'] in both)
        if prev.get('week') == WK and pa_ and abs(na_ - pa_) / pa_ > 0.5: raise SystemExit(f"FATAL: total active experts moved from {pa_} to {na_} for the same week")
    # ---- page
    s = open(os.path.join(HERE, "page.src.html")).read()
    L = open(os.path.join(HERE, "logo_light.b64")).read(); Dk = open(os.path.join(HERE, "logo_dark.b64")).read()
    logos = ('<img class="logo lt" alt="Snorkel DaaS Strategy &amp; Operations" src="data:image/png;base64,' + L + '"><img class="logo dk" alt="Snorkel DaaS Strategy &amp; Operations" src="data:image/png;base64,' + Dk + '">')
    md = lambda w: str(int(w[5:7])) + '/' + str(int(w[8:10]))
    rd = datetime.strptime(run_pt, "%Y-%m-%d %H:%M"); pulled = rd.strftime("%A ") + f"{rd.month}/{rd.day}"
    fa = fr.ASOF[0][:10] if len(fr) else ''
    D['fcst_run'] = fr.ASOF[0][:16] if len(fr) and fa else None   # 12/1: when the forecast (F2_COVERAGE_WEEK, run by hand) was last loaded, Pacific time
    D['pulled'] = pulled; D['pulled_at'] = run_pt; D['up_range'] = ('weeks of ' + md(fr.W0[0]) + ' to ' + md(fr.W1[0]) + ', forecast as of ' + md(fa)) if len(fr) and fa else 'forecast not loaded'
    json.dumps(D, allow_nan=False)   # 12/4: NaN is not valid JSON and stops the whole page loading; fail the build instead (the page keeps the last good run)
    s = s.replace('__LOGOS__', logos).replace('__SUMMARY__', json.dumps(D).replace('<', '\\u003c'))
    if '__' in re.sub(r'data:image[^"]*', '', s.split('<script id="data"')[0]): raise SystemExit("FATAL: a placeholder was left in the page")
    if prev and not 0.5 < len(s) / max(1, prev.get('_html_bytes', len(s))) < 2: raise SystemExit("FATAL: page size changed by more than half")
    rows = []
    for r in tab.itertuples():
        rows.append(dict(id=r.ID, kind=r.KIND, project=r.PROJECT, rec_id=nz(r.REC_ID), pipeline_id=nz(r.PIPELINE_ID), plat_id=nz(r.PLAT_ID), value=nz(r.VALUE), item=r.ITEM, sub=nz(r.SUB) or '',
                         ecs_14d=(None if num(r.ECS_14D) is None else int(num(r.ECS_14D))), action=nz(r.ACTION) or '', needs=truthy(r.NEEDS), why=nz(r.WHY) or '', rationale=nz(r.RATIONALE) or ''))
    D['_html_bytes'] = len(s)
    put("spd/site/dashboard.html", s, "text/html"); put("spd/site/ecs.json", json.dumps(E, separators=(',', ':')), "application/json")
    mapq = dict(rows=rows, run=run_pt, run_utc=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))
    put("spd/site/mapq.json", json.dumps(mapq), "application/json"); put("spd/site/summary.json", json.dumps(D), "application/json")
    # The same run, packed for the page's data store (documents are capped at 256 KB): gzip + base64, the per-expert rows cut into parts.
    pack = lambda o: base64.b64encode(gzip.compress(json.dumps(o, separators=(',', ':')).encode(), 9)).decode()
    main = pack(dict(summary=D, mapq=mapq)); ecsz = pack(E); parts = [ecsz[i:i + 200000] for i in range(0, len(ecsz), 200000)]
    if len(main) > 240000: raise SystemExit(f"FATAL: packed summary is {len(main):,} characters; it no longer fits one data-store document")
    put("spd/site/db_main.json", json.dumps(dict(gz=main, run=RUN)), "application/json")
    for i, part in enumerate(parts): put(f"spd/site/db_ecs{i}.json", json.dumps(dict(gz=part, run=RUN)), "application/json")
    put("spd/site/db_current.json", json.dumps(dict(run=RUN, ecs_parts=len(parts), built_utc=mapq["run_utc"], week=WK)), "application/json")
    put("spd/site/status.json", json.dumps(dict(state="OK", run=RUN, ecs_parts=len(parts), built_utc=datetime.now(timezone.utc).isoformat(), week=WK, projects=len(P), active=sum(p['active'] for p in P), tab_rows=len(rows), waiting=sum(1 for r in rows if r['needs']), warnings=warn)), "application/json")
    for p in P: log(f"{p['key']:<11} active {p['active']:>4}  need {p['need']}  dps {p['dps']}")
    log("build OK" + ("; warnings: " + "; ".join(warn) if warn else ""))

if __name__ == "__main__":
    try: pull() if MODE == "pull" else build()
    except SystemExit as e:
        if MODE != "pull":
            try: put("spd/site/status.json", json.dumps(dict(state="FAILED", built_utc=datetime.now(timezone.utc).isoformat(), detail=str(e))), "application/json")
            except Exception: pass
        log(str(e)); sys.exit(1)

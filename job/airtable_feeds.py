"""Two Airtable feeds for step 25 (added 2026-11-24, Nina's asks via Matt).

1. ALLOCATING -- which projects Supply is actively allocating to. Nina: "align the projects that show in
   your tracker with the list we have in the 'to allocate' view in airtable". Source: Supply base
   apphjOsJHFKQsliXs, table ♠️ Projects (tblwb5zZd143l94L8), Project Status = 'Actively Allocating'.
   ⚠ Read LIVE through the REST API. The Snowflake copy (AIRTABLE_SNORKEL_SUPPLY_...PROJECTS) stopped
   syncing 2026-11-10 and still lists Black Lodge, Lullaby, Zipper, Node... as allocating.
   Matt: projects not on the list "don't need to be in the tracker anymore", but no underlying data is
   deleted -- 25 leaves them out of the roll-up and hides (does not delete) their detail rows.

2. MOSAIC -- Whole-Company Simulations' hand-tracked activations from Hollie Wright's "Project Mosaic Ops
   Dash" base (appNk4jjzoJVHuIqj), working roster table tblAwTRfe7c58Xyv2. An EC counts when the
   base's own 'Is Activated' formula is 1 (completed an interview or a platform task). Each EC's free-text
   fine domain is sorted into the 7 ramp-plan domains by MOSAIC_RULES below.
   ⚠ As of 11/24 Matt has interface-only access to that base, so the API returns 403 and the job uses
   the saved snapshot. Once Hollie grants base (or table) read access and the base is added to the
   airtable-pat token, the live pull starts working with no code change.

Each feed: live pull -> write a fresh snapshot next to this file's output; on failure -> fall back to the
newest snapshot (the one shipped with the code at deploy time, or one written by an earlier local run)
and say so in the log. Never silently empty: no snapshot at all is FATAL for the allocating list.
"""
import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
SNAP_DIR = os.environ.get("TRACKER_OUT", HERE)
API = "https://api.airtable.com/v0"

# ---------------------------------------------------------------- 1. actively allocating
SUPPLY_BASE, PROJECTS_TBL = "apphjOsJHFKQsliXs", "tblwb5zZd143l94L8"
F_STATUS, F_NAME, F_CODE = "fldZi3SEGtacU0h6Z", "fldaJJhZvvbv9uhhF", "fldvkbVp3A0arYFzT"
# Nina 11/24 pm: Steady State projects belong on the tracker too.
STATUSES = ("Actively Allocating", "Steady State")

# Airtable project record -> tracker project (the name in Project-Domain Detail column B). Keyed on the
# RECORD ID so a rename in Airtable cannot break it. An allocating record missing here still shows on the
# roll-up, as a GREY "not on the tracker yet" row, and the log names it -- add it here once mapped.
ALLOC_TO_TRACKER = {
    "recaZwjLxb7byrlff": "Viper",                          # [VEG] Placeholder (Airtable code: Viper)
    "receDLUOnoSGjfkdn": "Mojave",                         # [Meta] HEKA 2 Extension (Airtable: Knowledge Project)
    "rec73ozWRcANbIqCR": "Suite Life",                     # [Google] Senior SWE-bench E1 (SE)
    "recteLqacCTBJ2LMw": "Rudder",                         # [Reflection AI] Preference Labeling Add-on Q3
    "reck8B5xlOSgIhc0F": "Terminal Engineering (Google)",  # [Snorkel AI] Terminal Bench
    "recPMRZsT4zrKB4Hx": "Shasta",                         # [SSI] Research Survey Project
    "recRiloBmGKmxwfhE": "Asimov",                         # Agents' Last Exam [OBG] (Airtable: Atlantic)
    "rec1z1pL9fQ26m09v": "Kora",                           # KORA Bench [OBG] (Airtable: Kiwifruit)
    "recDVC3w5yEmrAIPO": "HC SDS",                         # Internal Test International Clinical Tasking
    "recVh08bsdDmsQ1FE": "Telemanus",                      # [TML] Video-MME-v2 (Airtable: Telemanus)
    "rec9SBrcYHopa9bmD": "Whole Company Simulations",      # Whole Company Simulations
    "recljkIpUuh1pEo6D": "Hue",                            # [Harvey] Lab V2 -- platform plan 11/20 (01 step 0a2)
    "recYOe3CPXHkHLtAA": "Cheetah",                        # [Mistral AI] SDS SRW Chip Design (Matt 11/18)
    # Steady State (added 11/24 pm)
    "rec81Wd4ryxHdOZtr": "Starfish / TBench Science",      # Scientific Terminal-Bench (Airtable: Starfish)
    "recGTw24qS3OgPDvj": "Starfish / TBench Science",      # [ByteDance] TB Science E1 (Airtable: Starfish)
    "recd4KvAEg0L1IVwr": "Otter",                          # [Google] MLE Dataset
    "rectrZ4gZHjjpLrDs": "Black Lodge",                    # [Clio] VRED Expansion
    # recK9STNjoixAoJ2s [Meta] OSWorld 2.0 pilot: no tracker project yet -> GREY row
}
# Matt 11/24: "keep the code names of the projects as we understand them now". The tracker's internal
# key stays (forecast and label lookups use it); only the published name changes. Same names as the WBR.
DISPLAY_NAME = {"Viper": "Vitae", "Whole Company Simulations": "Mosaic"}   # Telemanus stays (Matt 11/18)


def _token():
    return (os.environ.get("AIRTABLE_PAT") or "").strip()


def _get(url, tries=4):
    # 11/27: one Airtable read hung past 60s and failed the whole nightly tracker
    # build. Retry timeouts, network errors, 429 and 5xx with backoff (5, 15, 45s).
    import time, socket, urllib.error
    for i in range(tries):
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {_token()}"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code != 429 and e.code < 500 or i == tries - 1:
                raise
        except (TimeoutError, socket.timeout, urllib.error.URLError, ConnectionError):
            if i == tries - 1:
                raise
        time.sleep(5 * 3 ** i)


def _records(base, table, fields, formula=None):
    out, offset = [], None
    while True:
        q = [("returnFieldsByFieldId", "true"), ("pageSize", "100")] + [("fields[]", f) for f in fields]
        if formula:
            q.append(("filterByFormula", formula))
        if offset:
            q.append(("offset", offset))
        d = _get(f"{API}/{base}/{table}?{urllib.parse.urlencode(q)}")
        out += d.get("records", [])
        offset = d.get("offset")
        if not offset:
            return out


def _snap_path(name):
    return os.path.join(SNAP_DIR, name)


def _load_snapshot(name):
    for p in (_snap_path(name), os.path.join(HERE, name)):
        if os.path.exists(p):
            with open(p) as fh:
                return json.load(fh), p
    return None, None


def _save_snapshot(name, payload):
    os.makedirs(SNAP_DIR, exist_ok=True)
    with open(_snap_path(name), "w") as fh:
        json.dump(payload, fh, indent=1)


def _now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")


def allocating_projects():
    """[{id, name, code, status, tracker}] for every 'Actively Allocating' or 'Steady State' project, plus a source note."""
    snap = "airtable_allocating.json"
    err = "no AIRTABLE_PAT in the environment"
    if _token():
        try:
            recs = _records(SUPPLY_BASE, PROJECTS_TBL, [F_STATUS, F_NAME, F_CODE])
            rows = []
            for r in recs:
                f = r.get("fields", {})
                st = f.get(F_STATUS)
                st = st.get("name") if isinstance(st, dict) else st
                if st not in STATUSES:
                    continue
                rows.append({"id": r["id"], "name": (f.get(F_NAME) or "").strip(),
                             "code": (f.get(F_CODE) or "").strip(), "status": st})
            if not rows:
                raise RuntimeError("the live pull returned 0 allocating / steady-state projects")
            payload = {"pulled": _now(), "source": "live", "projects": rows}
            _save_snapshot(snap, payload)
            return _with_tracker(rows), f"live from Airtable {payload['pulled']}"
        except (urllib.error.URLError, RuntimeError, ValueError, KeyError) as e:
            err = f"live pull failed: {e}"
    payload, path = _load_snapshot(snap)
    if not payload:
        raise SystemExit(f"FATAL: allocating-projects list unavailable ({err}) and no snapshot at "
                         f"{_snap_path(snap)} -- refusing to publish a tracker that shows every project.")
    print(f"  ! allocating list: {err}; using snapshot pulled {payload['pulled']} ({path})")
    return _with_tracker(payload["projects"]), f"saved copy from {payload['pulled']} ({err})"


def _with_tracker(rows):
    return [dict(r, tracker=ALLOC_TO_TRACKER.get(r["id"])) for r in rows]


# ---------------------------------------------------------------- 2. Mosaic activations
MOSAIC_BASE, ROSTER_TBL = "appNk4jjzoJVHuIqj", "tblAwTRfe7c58Xyv2"
F_DOMAIN, F_FINE, F_ACTIVATED = "fldw6iIBZNu1zQyAK", "fldNZxr6YaIOJ89yr", "fld43Da9fbDrty6zZ"
MOSAIC_TRACKER = "Whole Company Simulations"

# Hollie's broad domain + fine-domain keywords -> the ramp plan's domain (Project-Domain Detail col E).
# First match wins, so the narrow rules sit above the catch-alls.
MOSAIC_RULES = [
    ("Medical", r"cod(ing|er)|billing|health information|prior auth", "Healthcare Medical Billing and Coding"),
    ("Medical", r"nurse practitioner", "Healthcare Physician/NP"),
    ("Medical", r"nurs|\brn\b|cno", "Healthcare Registered Nurse"),
    ("Medical", r"administrat|patient access|business office", "Healthcare Administration"),
    ("Medical", r".", "Healthcare Physician/NP"),
    ("Finance", r"private equity|\bpe\b|valuation|investment|financial model", "Private Equity Finance"),
    ("Finance", r".", "Financial Examiner"),
    ("Other", r".", "RevOps"),
]


def _plan_domain(domain, fine):
    d = (domain or "").strip().strip('"').lower()
    for broad, pat, plan in MOSAIC_RULES:
        if d.startswith(broad.lower()) and re.search(pat, (fine or "").lower()):
            return plan
    return None


def mosaic_activated():
    """{plan domain: activated ECs}, a source note, and the activated ECs no rule placed."""
    snap = "mosaic_activated.json"
    err = "no AIRTABLE_PAT in the environment"
    if _token():
        try:
            recs = _records(MOSAIC_BASE, ROSTER_TBL, [F_DOMAIN, F_FINE, F_ACTIVATED])
            ecs = [{"domain": r["fields"].get(F_DOMAIN), "fine": r["fields"].get(F_FINE)}
                   for r in recs if (r.get("fields", {}).get(F_ACTIVATED) or 0) >= 1]
            payload = {"pulled": _now(), "source": "live", "activated": ecs}
            _save_snapshot(snap, payload)
            note = f"read {payload['pulled']}"
        except (urllib.error.URLError, ValueError, KeyError) as e:
            err = f"live pull failed: {e}"
            payload = None
    else:
        payload = None
    if payload is None:
        payload, path = _load_snapshot(snap)
        if not payload:
            print(f"  ! Mosaic activations unavailable ({err}) and no snapshot -- platform counts kept")
            return None, None, []
        print(f"  ! Mosaic activations: {err}; using snapshot pulled {payload['pulled']} ({path})")
        note = f"as of {payload['pulled']}"
    counts, unplaced = {}, []
    for ec in payload["activated"]:
        plan = _plan_domain(ec["domain"], ec["fine"])
        if plan:
            counts[plan] = counts.get(plan, 0) + 1
        else:
            unplaced.append(f"{ec['domain']} / {ec['fine']}")
    return counts, note, unplaced

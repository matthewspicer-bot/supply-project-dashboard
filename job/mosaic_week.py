"""Mosaic (Whole Company Simulations) active experts by week, from Hollie Wright's Project Mosaic Ops Dash in Airtable.

Matt 11/30: Mosaic must use the same reporting week as every other project. The project runs off the platform, so
"active in the week" = the expert did a task (task table date) or completed an interview (interview table completed
date) during that Monday-Sunday Pacific week. Same base and domain rules as the tracker's airtable_feeds.mosaic_activated
(which counts activated-to-date); this file only adds the weekly view and leaves the tracker's file alone.
"""
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import airtable_feeds as af

PT = ZoneInfo("America/Los_Angeles")
ROSTER = af.ROSTER_TBL                       # tblAwTRfe7c58Xyv2
TASKS, T_DATE, T_WHO = "tblgca2d3US3J3shG", "fldlSxHATGcGk0pGR", "fldBdKBIzFSDEQnPV"
INTERVIEWS, I_DONE, I_WHO = "tbldtQ81CWZvjKxMm", "flddlOHVcWMIRvlj2", "fld3l45yibjMaGk34"   # I_DONE = date, set only when Completed


def _day(v):
    """Airtable date or datetime -> Pacific calendar date."""
    if not v:
        return None
    if "T" in v:
        return datetime.fromisoformat(v.replace("Z", "+00:00")).astimezone(PT).date()
    return date.fromisoformat(v[:10])


def _monday(d):
    return d - timedelta(days=d.weekday())


UNMAPPED = "Activation domain unmapped"


def activity(t7_from=None, t7_to=None):
    """12/2 (Matt): one Airtable read for both page views. Experts no domain rule places count in UNMAPPED instead of being dropped.
    Returns ({week start: {domain: experts}}, {domain: experts} for t7_from..t7_to inclusive, sorted unplaced roster ids)."""
    who_dom = {r["id"]: af._plan_domain(r["fields"].get(af.F_DOMAIN), r["fields"].get(af.F_FINE))
               for r in af._records(af.MOSAIC_BASE, ROSTER, [af.F_DOMAIN, af.F_FINE])}
    seen, t7 = {}, set()                           # week -> set of roster ids; roster ids active in the trailing window
    for tbl, fdate, fwho in ((TASKS, T_DATE, T_WHO), (INTERVIEWS, I_DONE, I_WHO)):
        for r in af._records(af.MOSAIC_BASE, tbl, [fdate, fwho]):
            d = _day(r["fields"].get(fdate))
            if not d:
                continue
            for w in r["fields"].get(fwho) or []:
                seen.setdefault(str(_monday(d)), set()).add(w)
                if t7_from and t7_from <= d <= t7_to:
                    t7.add(w)
    def tally(ids):
        out = {}
        for i in ids:
            dom = who_dom.get(i) or UNMAPPED
            out[dom] = out.get(dom, 0) + 1
        return out
    unplaced = sorted({i for ids in seen.values() for i in ids if not who_dom.get(i)})
    return {wk: tally(ids) for wk, ids in seen.items()}, tally(t7), unplaced


def weekly_active():
    """{week start 'YYYY-MM-DD': {plan domain: experts}}, plus experts no domain rule placed. Raises on a failed read."""
    who_dom = {r["id"]: af._plan_domain(r["fields"].get(af.F_DOMAIN), r["fields"].get(af.F_FINE))
               for r in af._records(af.MOSAIC_BASE, ROSTER, [af.F_DOMAIN, af.F_FINE])}
    seen = {}                                      # week -> set of roster ids
    for tbl, fdate, fwho in ((TASKS, T_DATE, T_WHO), (INTERVIEWS, I_DONE, I_WHO)):
        for r in af._records(af.MOSAIC_BASE, tbl, [fdate, fwho]):
            d = _day(r["fields"].get(fdate))
            if not d:
                continue
            for w in r["fields"].get(fwho) or []:
                seen.setdefault(str(_monday(d)), set()).add(w)
    out, unplaced = {}, set()
    for wk, ids in seen.items():
        for i in ids:
            dom = who_dom.get(i)
            if dom:
                out.setdefault(wk, {})[dom] = out.get(wk, {}).get(dom, 0) + 1
            else:
                unplaced.add(i)
    return out, sorted(unplaced)

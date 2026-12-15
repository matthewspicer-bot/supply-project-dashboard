-- =====================================================================================
-- Tracker refresh, step 12: REBUILD SECTION 2 of Forecasted at Peak on Matt's 8/17 spec.
--
-- WHAT CHANGED AND WHY. The old Section 2 read:
--     2a  allocated, never active, OLDER than 5 weeks      (memo, excluded from the sum)
--     2b  allocated, never active, WITHIN 5 weeks          (the base the forecast used)
--     2c  start rate on that not-yet-started pool
--     2d  keep rate
-- Three separate bases in four columns -- 2a and 2b are different cohorts, and 2c is a
-- rate on 2b but not on 2a. Matt: "Section 2 as it is is just very confusing to follow."
--
-- The new Section 2 puts every column on ONE base, the last-30-day allocation cohort:
--     2a  Total Allocated, Last 30D          count, the base for everything right of it
--     2b  Already Activated                  share of 2a active on platform to date
--     2c  Incremental Activation             share of 2a expected to activate BY PEAK
--     2d  Retention rate                     share of those still active AT peak
--     2e  = 2a x 2c x 2d                     Section 2's contribution to the forecast
--
-- ⭐ WHY 2c IS A SHARE OF 2a AND NOT OF THE NOT-YET-STARTED REMAINDER. The arithmetic
-- works either way, but only one of them is readable. Expressed against 2a, the two rates
-- sit on the same denominator and the row narrates itself: "of the 227 allocated in the
-- last 30 days, 9% are already working and we expect another 13% to start by peak." Put
-- 2c on the remainder instead and 9% and 13% are percentages of different things, which
-- is exactly the confusion this revision exists to remove. It is also still EXACT: the
-- per-EC increment is averaged over the whole cohort with already-active ECs contributing
-- zero, so 2a x 2c equals (not-yet-started count) x (conditional rate) to the decimal.
--
-- ⚠ ALREADY-ACTIVE ECs CONTRIBUTE ZERO TO 2c, NOT THE COHORT AVERAGE. They are already
-- counted in 1a; letting them carry an increment would book them twice. This is the same
-- double-count that bug 3 of the 8/14 rebuild fixed, and the restructure re-opens it
-- because 2a now INCLUDES them where the old 2b excluded them. The CASE below is the fix
-- and it is load-bearing -- drop it and Sentinel Ultra gains ~1,900 phantom ECs.
--
-- ⚠ 2b IS NOT AN INPUT TO THE FORECAST. It is measured context that tells you whether to
-- believe 2c: a cohort already converting at 20% is behaving unlike one at 2%, on the same
-- curve. The sum is still 1c + 2e, and 2e reads only 2a, 2c, 2d.
--
-- Section 3 is deliberately NOT built here. Matt: "let's remove section 3 'Allocations
-- Still to come'. We'll rebuild it later." PACE_PER_WEEK still lands in MS_ALLOC_PIPE
-- from step 10 and is simply not read by the workbook.
--
-- Basis is 2026-08-14 throughout, matching the rest of the workbook -- actives are the
-- trailing week 8/7-8/13 and the plan week is w/c 8/10. Do not move this date on its own;
-- see [[forecast-must-use-live-allocations]].
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

SET AOD = CURRENT_DATE();
SET PWK = DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE());

-- --------------------------------------------------------------------------- step 12a
-- The last-30-day allocation cohort, per EC, with everything the rates need.
--
-- ⚠ 30 DAYS, NOT 5 WEEKS. The old window was 5 weeks to match the activation curve's
-- horizon (C1..C5). Matt asked for 30 days by name, which is 4.3 weeks, so a small tail of
-- 30-35 day-old allocations that used to sit in 2b now falls out of Section 2 entirely.
-- That is intended -- it is the cohort a reader can reconcile against "what did we
-- allocate this month" -- but it means 2a is NOT comparable to the old 2b and the numbers
-- will not tie to the 8/14 tab. Expect Section 2 to shrink on every project.
CREATE OR REPLACE TABLE MS_S2_COHORT
  COMMENT = 'Section 2 base cohort: ECs allocated in the 30 days to 2026-08-14, by codename x plan domain, with platform activation state and weeks-since-allocation. One row per EC x domain.'
AS
SELECT
    a.CODENAME,
    a.PLAN_DOMAIN,
    a.EC_EMAIL,
    a.DATE_ALLOC,
    a.EVER_ACTIVE,
    -- weeks since allocation, clamped to the curve's domain. NOT floored at 1: a batch
    -- allocated three days ago genuinely has D=0 and the whole curve still ahead of it.
    -- Flooring collapses 2c to the wk1->wk2 increment (~2%) on a curve that is flat after
    -- week 1. This was bug 2 of the 8/14 rebuild; it stays fixed.
    LEAST(GREATEST(DATEDIFF('week', a.DATE_ALLOC, $AOD), 0), 5) AS D
FROM MS_ALLOC_ACT a
WHERE a.DATE_ALLOC IS NOT NULL
  AND a.PLAN_DOMAIN IS NOT NULL
  AND a.DATE_ALLOC >= DATEADD('day', -30, $AOD)
  AND a.DATE_ALLOC <= $AOD;

-- --------------------------------------------------------------------------- step 12b
-- 2a / 2b / 2c on that cohort, plus 2d carried from the retention curve.
CREATE OR REPLACE TABLE MS_S2_RATES
  COMMENT = 'Forecasted at Peak Section 2 (revised 2026-08-17): 2a count, 2b activated-to-date rate, 2c incremental activation expected by peak, 2d retention to peak. 2b and 2c are both shares of 2a. Section 2 contribution = 2a * 2c * 2d.'
AS
WITH w AS (
  -- weeks from the plan week to each domain's peak, clamped to the curve horizon
  SELECT CODENAME, PLAN_DOMAIN,
         LEAST(GREATEST(DATEDIFF('week', $PWK, ANY_VALUE(PEAK_WK)), 0), 5) AS WKS
  FROM MS_PLAN_PEAK_T7 WHERE PLAN_DOMAIN IS NOT NULL GROUP BY 1, 2
),
per_ec AS (
  SELECT
      c.CODENAME, c.PLAN_DOMAIN, c.EC_EMAIL, c.EVER_ACTIVE,
      CASE
        -- already working: counted in 1a, contributes nothing further to Section 2
        WHEN c.EVER_ACTIVE            THEN 0
        -- peak is this week or past: no time left to convert anyone
        WHEN w.WKS = 0                THEN 0
        -- curve already saturated at their current age
        WHEN COALESCE(cd.C_K, 0) >= 1 THEN 0
        -- P(activates by peak | not yet activated at age D), as a share of the whole cohort
        ELSE GREATEST(COALESCE(cw.C_K, 0) - COALESCE(cd.C_K, 0), 0) / (1 - COALESCE(cd.C_K, 0))
      END AS INCR
  FROM MS_S2_COHORT c
  JOIN w ON w.CODENAME = c.CODENAME AND w.PLAN_DOMAIN = c.PLAN_DOMAIN
  -- C(D) and C(D + weeks-to-peak) off the MONOTONISED curve view. No K=0 row exists, so
  -- the COALESCE supplies C(0) = 0 for a cohort allocated inside the last week.
  LEFT JOIN MS_RATE_ACT_V cd ON cd.CODENAME = c.CODENAME AND cd.K = c.D
  LEFT JOIN MS_RATE_ACT_V cw ON cw.CODENAME = c.CODENAME AND cw.K = LEAST(c.D + w.WKS, 5)
),
agg AS (
  SELECT CODENAME, PLAN_DOMAIN,
         COUNT(DISTINCT EC_EMAIL)                                        AS A2_ALLOC_30D,
         COUNT(DISTINCT IFF(EVER_ACTIVE, EC_EMAIL, NULL))                AS N_ACTIVATED,
         ROUND(AVG(IFF(EVER_ACTIVE, 1, 0)), 4)                           AS B2_ACT_TO_DATE,
         ROUND(AVG(INCR), 4)                                             AS C2_INCR_ACT
  FROM per_ec GROUP BY 1, 2
)
SELECT
    w.CODENAME,
    w.PLAN_DOMAIN,
    w.WKS,
    COALESCE(g.A2_ALLOC_30D, 0)   AS A2_ALLOC_30D,
    COALESCE(g.N_ACTIVATED, 0)    AS N_ACTIVATED,
    COALESCE(g.B2_ACT_TO_DATE, 0) AS B2_ACT_TO_DATE,
    -- ⭐ OFF_PLATFORM projects carry no Section 2 at all. If the work does not happen where
    -- we can see it, an activation rate measured from platform submissions is measuring our
    -- blindness, not their behaviour. Suite Life (0 of 484 ever submitting, work in GitHub)
    -- and Library Design Bench (no platform project mapped) go GREY and Section 2 zeroes --
    -- no invented conversion. 2a and 2b still SHOW, because the allocations are real and the
    -- zero activation rate is the evidence for the flag.
    IFF(rs.OFF_PLATFORM, 0, COALESCE(g.C2_INCR_ACT, 0)) AS C2_INCR_ACT,
    IFF(rs.OFF_PLATFORM, 0, ROUND(COALESCE(pmid.P_K, 1), 4)) AS D2_RETRATE,
    rs.ACT_SRC, rs.RET_SRC, rs.ACT_N1, rs.RET_N1, rs.ZERO_ACT, rs.OFF_PLATFORM
FROM w
LEFT JOIN agg g ON g.CODENAME = w.CODENAME AND g.PLAN_DOMAIN = w.PLAN_DOMAIN
JOIN MS_RATE_SRC rs ON rs.CODENAME = w.CODENAME
-- 2d unchanged from step 10: retention at the midpoint of the run-up, the convention the
-- tab already uses for a cohort that activates somewhere between now and peak.
LEFT JOIN MS_RATE_RET_V pmid ON pmid.CODENAME = w.CODENAME AND pmid.K = CEIL(w.WKS / 2.0);

-- --------------------------------------------------------------------------- step 12c
-- The right-hand REFERENCE block: "total allocations to date and the all-time activation
-- rate", BY DOMAIN (Matt, 8/17: "I want that to be differentiated by domain").
--
-- ⚠ THIS WAS PROJECT GRAIN IN THE FIRST CUT, AND THE CHANGE COSTS SOMETHING. Read at
-- project level the reference could be counted BEFORE domain resolution, so it included
-- allocations whose label matched no plan domain -- Asimov's strays ('Accounting',
-- 'IT/Help Desk'), Copperhead's 'Aerospace Engineering' (21), every Ares allocation. At
-- domain grain those rows have nowhere to go and necessarily drop out: you cannot put an
-- unmappable allocation on a specific domain row without inventing the mapping.
-- So the reference now answers "how many have we ever allocated to THIS domain" and no
-- longer answers "how many have we ever sent at this project". The project-level total is
-- still recoverable as the sum of the column, minus whatever is unmapped -- and
-- MS_S2_UNMAPPED below keeps that residual visible rather than letting it vanish silently.
--
-- Grain note: this IS now consistent with the standing PROJECT TOTAL = sum of domain rows
-- rule ([[expanded-domain-counting]]) -- an EC resolved onto two domains is counted on both
-- rows, so summing the column double-counts them exactly as every other domain column does.
CREATE OR REPLACE TABLE MS_S2_DOMREF
  COMMENT = 'Forecasted at Peak right-hand reference, BY DOMAIN: all-time allocated ECs and all-time platform activation rate per codename x plan_domain. Post-domain-resolution, so allocations with no plan domain are excluded (see MS_S2_UNMAPPED).'
AS
SELECT
    CODENAME,
    PLAN_DOMAIN,
    COUNT(DISTINCT EC_EMAIL)                                        AS REF_TOTAL_ALLOC,
    COUNT(DISTINCT IFF(EVER_ACTIVE, EC_EMAIL, NULL))                AS REF_EVER_ACTIVE,
    ROUND(COUNT(DISTINCT IFF(EVER_ACTIVE, EC_EMAIL, NULL))
          / NULLIF(COUNT(DISTINCT EC_EMAIL), 0), 4)                 AS REF_ACT_RATE
FROM MS_ALLOC_ACT
WHERE DATE_ALLOC IS NOT NULL
  AND DATE_ALLOC <= $AOD
  AND PLAN_DOMAIN IS NOT NULL
GROUP BY CODENAME, PLAN_DOMAIN;

-- What domain-grain reference cannot show: allocations that resolved to no plan domain.
-- Kept as its own table so the residual is auditable instead of just missing.
CREATE OR REPLACE TABLE MS_S2_UNMAPPED
  COMMENT = 'Allocated ECs per project that resolve to NO plan domain, and are therefore absent from the by-domain reference on Forecasted at Peak. The price of moving that block from project grain to domain grain on 2026-08-17.'
AS
WITH f AS (
  SELECT COALESCE(x.CODENAME, p.CODENAME) AS CODENAME, LOWER(a.EC_EMAIL) AS EC_EMAIL
  FROM ALL_POST_ALLOCATION_FUNNEL a
  LEFT JOIN MS_ALLOC_XW x ON x.FUNNEL_PROJECT = a.PROJECT
  LEFT JOIN (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7) p
         ON LOWER(p.CODENAME) = LOWER(a.PROJECT)
  WHERE COALESCE(x.CODENAME, p.CODENAME) IS NOT NULL
    AND NOT COALESCE(a.IS_DUPLICATE_EMAIL, FALSE)
    AND a.DATE_ALLOC IS NOT NULL AND a.DATE_ALLOC <= $AOD
),
mapped AS (SELECT DISTINCT CODENAME, LOWER(EC_EMAIL) AS EC_EMAIL FROM MS_ALLOC_ACT
           WHERE PLAN_DOMAIN IS NOT NULL AND DATE_ALLOC <= $AOD)
SELECT f.CODENAME,
       COUNT(DISTINCT f.EC_EMAIL)                                    AS ALLOC_ANY_LABEL,
       COUNT(DISTINCT m.EC_EMAIL)                                    AS ALLOC_ON_A_DOMAIN,
       COUNT(DISTINCT f.EC_EMAIL) - COUNT(DISTINCT m.EC_EMAIL)       AS ALLOC_UNMAPPED
FROM f LEFT JOIN mapped m ON m.CODENAME = f.CODENAME AND m.EC_EMAIL = f.EC_EMAIL
GROUP BY f.CODENAME;

-- --------------------------------------------------------------------------- step 12d
-- Verification. Print, do not assert -- these are read by a human before publishing.
SELECT 'cohort rows'          AS CHK, COUNT(*)::STRING AS VAL FROM MS_S2_COHORT
UNION ALL SELECT 'cohort ECs',      COUNT(DISTINCT EC_EMAIL)::STRING FROM MS_S2_COHORT
UNION ALL SELECT 'rate rows',       COUNT(*)::STRING FROM MS_S2_RATES
UNION ALL SELECT 'domain ref rows', COUNT(*)::STRING FROM MS_S2_DOMREF
-- 2b + 2c must never exceed 1: they are shares of the same base and cannot overlap.
UNION ALL SELECT '2b+2c > 1 (must be 0)',
       COUNT(*)::STRING FROM MS_S2_RATES WHERE B2_ACT_TO_DATE + C2_INCR_ACT > 1.0001
-- an already-fully-activated cohort must show no further conversion
UNION ALL SELECT '2b=1 but 2c>0 (must be 0)',
       COUNT(*)::STRING FROM MS_S2_RATES WHERE B2_ACT_TO_DATE >= 1 AND C2_INCR_ACT > 0
-- off-platform projects must carry no Section 2
UNION ALL SELECT 'off-platform w/ 2c>0 (must be 0)',
       COUNT(*)::STRING FROM MS_S2_RATES WHERE OFF_PLATFORM AND C2_INCR_ACT > 0
-- all-time allocated must be >= the 30-day cohort on EVERY domain row: the 30-day
-- cohort is a subset of all time, on the same grain, so a breach means the two are not
-- being counted the same way.
UNION ALL SELECT 'domain ref < its 2a (must be 0)',
       COUNT(*)::STRING FROM MS_S2_RATES r
       JOIN MS_S2_DOMREF d ON d.CODENAME = r.CODENAME AND d.PLAN_DOMAIN = r.PLAN_DOMAIN
       WHERE d.REF_TOTAL_ALLOC < r.A2_ALLOC_30D
-- and all-time activation must be >= the 30-day cohort's activated-to-date share is NOT a
-- valid check (a fresh cohort can out-convert history), so it is deliberately absent.
UNION ALL SELECT 'projects w/ unmapped allocations',
       COUNT(*)::STRING FROM MS_S2_UNMAPPED WHERE ALLOC_UNMAPPED > 0;

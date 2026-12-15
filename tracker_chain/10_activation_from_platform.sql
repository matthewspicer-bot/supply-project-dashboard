-- =====================================================================================
-- Tracker refresh, step 10: derive ACTIVATION from platform activity, not from the
-- funnel's FIRST_SUBMITTED_AT. Supersedes step 8's MS_ALLOC_PIPE and step 9's MS_RATE_ACT.
--
-- ⭐ WHY. ALL_POST_ALLOCATION_FUNNEL.FIRST_SUBMITTED_AT is NULL for whole projects whose
-- ECs are demonstrably submitting. Measured 2026-08-14, share of allocated ECs with any
-- first_submitted_at at all:
--     Asimov 0.0%   Suite Life 0.0%   Copperhead 0.0%   Library Design Bench 0.0%
--     Geranium 8.5%   Mojave 12.3%   Starfish 11.2%   Sentinel Ultra 35.9%
-- Asimov has 17 active ECs and Suite Life 5, so 0% is not a real activation rate -- the
-- funnel simply cannot see those projects' pipelines. It is the same root cause as the
-- project-name mismatch in step 8, one layer down.
--
-- Trusting it did two things, both wrong in the same direction as the bug Matt caught:
--   * the activation curve C_k read ~0 for those projects, so Section 2 of the forecast
--     collapsed to nothing however many ECs were allocated;
--   * every allocated EC read as never-submitted, so 2b counted people who ARE already
--     active and are therefore already counted in 1a -- double counting.
--
-- Fix: activation = the EC appears in MS_RATE_ECWEEK for that codename, which is the same
-- platform-side definition the actives chain uses (a SUBMISSION-source version attributed
-- to the submitter). Email -> user_id via SNORKEL_DB.STRATEGY.PLATFORM_USER_V.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- ---------------------------------------------------------------------------- step 10a
CREATE OR REPLACE TABLE MS_ALLOC_ACT
  COMMENT = 'Allocated EC x plan domain with activation taken from PLATFORM activity (MS_RATE_ECWEEK), not the funnel FIRST_SUBMITTED_AT. FIRST_ACT_WK is the first week they submitted on that project.'
AS
WITH u AS (
  SELECT LOWER(EMAIL) AS EMAIL, MIN(USER_ID) AS USER_ID
  FROM SNORKEL_DB.STRATEGY.PLATFORM_USER_V WHERE EMAIL IS NOT NULL GROUP BY 1
),
firstwk AS (
  SELECT CODENAME, USER_ID, MIN(WK) AS FIRST_ACT_WK FROM MS_RATE_ECWEEK GROUP BY 1,2
)
SELECT
    r.CODENAME, r.PLAN_DOMAIN, r.EC_EMAIL, r.DATE_ALLOC,
    u.USER_ID,
    f.FIRST_ACT_WK,
    (f.FIRST_ACT_WK IS NOT NULL)                                   AS EVER_ACTIVE,
    -- weeks from allocation to first activity; negative means they had already worked
    -- on the project before this allocation was recorded (sheet dates lag real access)
    DATEDIFF('day', r.DATE_ALLOC, f.FIRST_ACT_WK) / 7.0            AS WKS_TO_ACT
FROM MS_ALLOC_RESOLVED r
LEFT JOIN u ON u.EMAIL = LOWER(r.EC_EMAIL)
LEFT JOIN firstwk f ON f.CODENAME = r.CODENAME AND f.USER_ID = u.USER_ID;

-- ---------------------------------------------------------------------------- step 10b
-- Activation curve on the platform basis. Restricted to allocations inside the activity
-- observation window (20 weeks), so an EC allocated before we can see any activity is not
-- miscounted as a non-activator.
CREATE OR REPLACE TABLE MS_RATE_ACT
  COMMENT = 'C_k = cumulative share of allocated ECs first ACTIVE ON PLATFORM within k weeks of allocation. Platform basis (step 10), replaces the funnel FIRST_SUBMITTED_AT version.'
AS
WITH a AS (
  SELECT DISTINCT CODENAME, EC_EMAIL, DATE_ALLOC, WKS_TO_ACT
  FROM MS_ALLOC_ACT
  WHERE DATE_ALLOC IS NOT NULL
    AND DATE_ALLOC >= DATEADD('week', -18, CURRENT_DATE())
),
steps AS (SELECT COLUMN1 AS K FROM VALUES (1),(2),(3),(4),(5)),
elig AS (
  SELECT a.CODENAME, a.EC_EMAIL, s.K,
         IFF(a.WKS_TO_ACT IS NOT NULL AND a.WKS_TO_ACT <= s.K, 1, 0) AS ACTIVATED
  FROM a CROSS JOIN steps s
  WHERE DATEADD('week', s.K, a.DATE_ALLOC) <= CURRENT_DATE()
)
SELECT CODENAME AS PROJ, K, COUNT(*) AS N_K, AVG(ACTIVATED)::FLOAT AS C_K
FROM elig GROUP BY 1,2
UNION ALL
SELECT 'PORTFOLIO', K, COUNT(*), AVG(ACTIVATED)::FLOAT FROM elig GROUP BY 2;

-- ---------------------------------------------------------------------------- step 10c
-- Rebuild the curve-source decision and the pipeline counts on the platform basis.
-- ⭐⭐ 2026-09-11, Matt: "For Honeybee status update, let's just leave that as grey
-- permanently because we can't read active ECs for that project."
--
-- OFF_PLATFORM is otherwise MEASURED from the allocation funnel, and it cannot reach Honeybee:
-- Honeybee has 4 funnel rows and the measured rule defaults to FALSE for a project with almost
-- no funnel presence -- deliberately, because absence of ALLOCATIONS is not absence of WORK
-- (that default is what stopped Otter being flagged). So a project that is off-platform as a
-- matter of FACT rather than of measurement has to be declared, and declared is what this is.
--
-- ⚠ HONEYBEE IS NOT IDLE, AND THE REASON MUST NOT IMPLY IT IS. It has three platform
-- pipelines in MS_PROJ_XWALK and ZERO submitters in the window, because the work is submitted
-- through its own app: FIREBASE_HONEYBEE.HONEYBEESUBMISSIONS carried 168 submissions from 66
-- distinct people in the 7 days to 2026-09-11, the latest that same afternoon. So the platform
-- actives chain reads a FAKE zero, which is precisely why it must not be scored -- a 0 against
-- a 128-EC peak would print as the worst supply failure on the tracker.
-- ⚠ A permanent grey is a floor, not a ceiling: the Firebase count IS readable
-- (DATA:submittedBy / DATA:email), so this can be scored properly whenever Matt wants it
-- wired in. Greying it is the honest reading of what the tracker measures TODAY.
CREATE OR REPLACE TABLE MS_OFF_PLATFORM_DECLARED (CODENAME STRING, REASON STRING)
  COMMENT = 'Projects declared off-platform as a matter of fact, OR-ed into the measured OFF_PLATFORM rule. For work that happens somewhere the platform actives chain structurally cannot see.'
AS
SELECT * FROM VALUES
  ('Honeybee', 'Work is submitted through the Honeybee app, not a platform pipeline -- '
            || 'FIREBASE_HONEYBEE.HONEYBEESUBMISSIONS, 168 submissions from 66 people in the '
            || '7 days to 2026-09-11. The platform actives chain reads zero for it, so the '
            || 'row is greyed rather than scored against a 0 it cannot help.')
  AS t(CODENAME, REASON);

-- ⭐⭐ 2026-11-02, Matt: "Galileo ... shouldn't be grey." The MEASURED off-platform clause (>=25 allocated, not one
-- ever submitted) fired on Galileo: 379 allocated 10/1, zero submissions on either Galileo pipeline because tasking has
-- not STARTED. That is a project that has not begun on the platform, not one whose work happens elsewhere -- and the
-- right reading is 0 active against its plan (RED), not "cannot be scored". The mirror image of the declared table
-- above: a project declared ON platform as a matter of fact overrides the measured clause (never the declared one).
-- Remove a row once the project has submissions -- the measured rule then clears on its own.
CREATE OR REPLACE TABLE MS_ON_PLATFORM_DECLARED (CODENAME STRING, REASON STRING)
  COMMENT = 'Projects declared ON platform as a matter of fact; overrides the MEASURED off-platform clause (not MS_OFF_PLATFORM_DECLARED). For projects whose platform tasking has not started yet.'
AS
SELECT * FROM VALUES
  ('Galileo', 'Platform pipeline HC_Galileo_WF1_Production_tVYAR (10/07); 379 allocated, tasking not started as of 11/02. '
           || 'Matt 11/02: score it (0 active), do not grey it.')
  AS t(CODENAME, REASON);

CREATE OR REPLACE TABLE MS_RATE_SRC
  COMMENT = 'Per project: whether the retention / activation curve used is the project own or the portfolio fallback, with the n behind the decision. Platform-basis activation.'
AS
-- ⭐ THE ZERO-ACTIVATION RULE. A project with >= 25 allocated ECs observed and LITERALLY
-- ZERO activations is not evidence of a 0% activation rate -- a true zero is
-- indistinguishable from "we cannot see this project's work". Suite Life reads 0 of 425
-- and Copperhead 0 of 227, and Suite Life's own grey note says its work is tracked in
-- GitHub off-platform. Asserting a measured 0% would silently zero Section 2 for a project
-- with 401 allocated ECs; using the portfolio rate instead keeps the forecast honest, and
-- ZERO_ACT flags the row so the cell comment says the rate is UNVERIFIED rather than
-- letting either reading pass as measured.
WITH p AS (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7),

maxc AS (SELECT PROJ, MAX(C_K) AS CMAX FROM MS_RATE_ACT GROUP BY 1)
SELECT p.CODENAME,
       COALESCE(r.N_K, 0) AS RET_N1,
       IFF(COALESCE(r.N_K,0) >= 25, 'own', 'portfolio') AS RET_SRC,
       COALESCE(a.N_K, 0) AS ACT_N1,
       (COALESCE(a.N_K,0) >= 25 AND COALESCE(m.CMAX,0) = 0) AS ZERO_ACT,
       -- ⭐ OFF_PLATFORM. Matt's rule: if a project's work does not happen on the platform,
       -- we cannot score it, so it goes GREY rather than carrying an invented forecast.
       -- Two ways to be off-platform, both measured:
       --   * the funnel has no platform project mapped for it at all (SCOPE_MAPPED false)
       --     -- Sage / Library Design Bench;
       --   * it IS mapped, but >= 25 allocated ECs have been observed and NOT ONE has ever
       --     submitted on platform -- Suite Life, 0 of 484, whose work is tracked in GitHub.
       -- Contrast Copperhead: once the scope map was fixed it reads 5.9% and 22 ever-active,
       -- so it is on platform and stays scoreable.
       -- declared (a fact about the project) OR measured (from the funnel)
       ((COALESCE(sm.OFF_PLATFORM, FALSE)
         AND NOT EXISTS (SELECT 1 FROM MS_ON_PLATFORM_DECLARED o WHERE o.CODENAME = p.CODENAME))
        OR EXISTS (SELECT 1 FROM MS_OFF_PLATFORM_DECLARED d
                    WHERE d.CODENAME = p.CODENAME)) AS OFF_PLATFORM,
       IFF(COALESCE(a.N_K,0) >= 25 AND COALESCE(m.CMAX,0) > 0, 'own', 'portfolio') AS ACT_SRC
FROM p
LEFT JOIN MS_RATE_RET r ON r.PROJ = p.CODENAME AND r.K = 1
LEFT JOIN MS_RATE_ACT a ON a.PROJ = p.CODENAME AND a.K = 1
LEFT JOIN maxc m ON m.PROJ = p.CODENAME
LEFT JOIN (
  -- ⭐ OFF_PLATFORM. Matt's rule: if the work does not happen on the platform we cannot
  -- score it, so the project goes GREY rather than carrying an invented forecast.
  --   * no platform project mapped for it at all                -> Sage / Library Design Bench
  --   * mapped, but >=25 allocated ECs observed, NOT ONE ever
  --     submitted, and the project itself has almost no actives  -> Suite Life, 0 of 484,
  --                                                                 work tracked in GitHub
  -- ⚠ The actives clause is load-bearing. Without it OTTER got flagged: it has no allocation
  -- records under any name, so a scope-mapping test alone reads as off-platform -- but it has
  -- 159 active ECs and is plainly on it. Absence of ALLOCATIONS is not absence of WORK.
  -- ⚠ Defaults to FALSE, not TRUE, for the same reason: a project with no funnel rows must
  -- not be presumed off-platform.
  -- Contrast Copperhead: once the scope map was fixed it reads 5.9% and 22 ever-active, so it
  -- stays scoreable.
  -- ⭐ 2026-09-21, Matt: "Hazy shouldn't grey anymore ... since it's not off platform". Hazy has
  -- 247 allocated ECs, the funnel has NO scope mapping for it (SCOPE_MAPPED = 0 everywhere), and
  -- 3 ECs -- 2 of them allocated -- have saved submissions on Hazy_Task_Completion_Human+AI. The
  -- first clause fired on the funnel's blind spot, not on the project. So: an ALLOCATED EC who
  -- has submitted on a crosswalked pipeline (MS_T7_COHORT_W, either window) falsifies BOTH
  -- clauses. Suite Life is unaffected -- its one submitter is not on the allocation sheet, so
  -- N_ALLOC_ACTIVE stays 0 and it keeps its grey. Library Design Bench has no submitters at all.
  SELECT x.CODENAME,
         ((MAX(IFF(f.SCOPE_MAPPED, 1, 0)) = 0
           OR (COUNT(DISTINCT f.EC_EMAIL) >= 25
               AND COUNT(DISTINCT IFF(f.FIRST_SUBMITTED_AT IS NOT NULL, f.EC_EMAIL, NULL)) = 0
               AND COALESCE(ac.N_ACTIVE, 0) < 5))
          AND COALESCE(pa.N_ALLOC_ACTIVE, 0) = 0
         ) AS OFF_PLATFORM
  FROM ALL_POST_ALLOCATION_FUNNEL f
  JOIN (SELECT FUNNEL_PROJECT, CODENAME FROM MS_ALLOC_XW
        UNION ALL SELECT CODENAME, CODENAME FROM (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7)) x
    ON LOWER(x.FUNNEL_PROJECT) = LOWER(f.PROJECT)
  LEFT JOIN (SELECT CODENAME, COUNT(DISTINCT USER_ID) AS N_ACTIVE
             FROM MS_T7_COHORT GROUP BY 1) ac ON ac.CODENAME = x.CODENAME
  LEFT JOIN (SELECT c.CODENAME, COUNT(DISTINCT c.EMAIL) AS N_ALLOC_ACTIVE
             FROM MS_T7_COHORT_W c
             JOIN ALL_POST_ALLOCATION_FUNNEL f2 ON LOWER(f2.EC_EMAIL) = c.EMAIL
             JOIN (SELECT FUNNEL_PROJECT, CODENAME FROM MS_ALLOC_XW
                   UNION ALL SELECT CODENAME, CODENAME FROM (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7)) x2
               ON LOWER(x2.FUNNEL_PROJECT) = LOWER(f2.PROJECT) AND x2.CODENAME = c.CODENAME
             GROUP BY 1) pa ON pa.CODENAME = x.CODENAME
  GROUP BY x.CODENAME, ac.N_ACTIVE, pa.N_ALLOC_ACTIVE
) sm ON sm.CODENAME = p.CODENAME;

-- 2b now excludes anyone already active -- they are counted in 1a, so counting them here
-- too was double counting. 2a keeps the rest of the never-active pool (display only).
CREATE OR REPLACE TABLE MS_ALLOC_PIPE
  COMMENT = 'Forecast pipeline inputs 2a / 2b / weekly allocation pace by codename x plan domain, as of 2026-08-14. Activation on the platform basis; anyone already active is excluded from 2b.'
AS
SELECT
    CURRENT_DATE() AS AS_OF,
    CODENAME,
    PLAN_DOMAIN,
    COUNT(DISTINCT IFF(NOT EVER_ACTIVE AND DATE_ALLOC >= DATEADD('week',-5,CURRENT_DATE()),
                       EC_EMAIL, NULL)) AS B2_ACTIVATION_EXPECTED,
    COUNT(DISTINCT IFF(NOT EVER_ACTIVE AND DATE_ALLOC <  DATEADD('week',-5,CURRENT_DATE()),
                       EC_EMAIL, NULL)) AS A2_NO_FURTHER,
    COUNT(DISTINCT IFF(DATE_ALLOC >= DATEADD('day',-14,CURRENT_DATE()),
                       EC_EMAIL, NULL)) / 2.0 AS PACE_PER_WEEK
FROM MS_ALLOC_ACT
WHERE DATE_ALLOC IS NOT NULL AND PLAN_DOMAIN IS NOT NULL
GROUP BY CODENAME, PLAN_DOMAIN;

-- ---------------------------------------------------------------------------- step 10d
-- 2c / 2d / 3b / 3c on the platform basis. Same shape as step 9g; the pool is now
-- "allocated and NOT yet active on platform".
CREATE OR REPLACE TABLE MS_RATE_234
  COMMENT = 'Forecast rates 2c/2d/3b/3c by codename x plan domain, platform-basis activation curve.'
AS
WITH w AS (SELECT CODENAME, PLAN_DOMAIN,
                  LEAST(GREATEST(DATEDIFF('week',DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE()), ANY_VALUE(PEAK_WK)),0),5) AS WKS
           FROM MS_PLAN_PEAK_T7 WHERE PLAN_DOMAIN IS NOT NULL GROUP BY 1,2),
pool AS (
  SELECT CODENAME, PLAN_DOMAIN, EC_EMAIL,
         LEAST(GREATEST(DATEDIFF('week', DATE_ALLOC, CURRENT_DATE()), 0), 5) AS D
  FROM MS_ALLOC_ACT
  WHERE NOT EVER_ACTIVE
    AND DATE_ALLOC >= DATEADD('week', -5, CURRENT_DATE())
),
c2 AS (
  SELECT p.CODENAME, p.PLAN_DOMAIN, COUNT(*) AS N_POOL,
         ROUND(AVG(CASE WHEN w.WKS = 0 THEN 0
                        WHEN COALESCE(cd.C_K,0) >= 1 THEN 0
                        ELSE GREATEST(COALESCE(cw.C_K,0) - COALESCE(cd.C_K,0), 0)
                             / (1 - COALESCE(cd.C_K,0)) END), 4) AS C2
  FROM pool p
  JOIN w ON w.CODENAME = p.CODENAME AND w.PLAN_DOMAIN = p.PLAN_DOMAIN
  -- ⚠ D is used as-is, NOT GREATEST(D,1). Forcing a floor of 1 assumes every EC has
  -- already sat a full week without starting, so the available conversion collapses to the
  -- week-1-to-week-2 increment -- about 2% on a curve that is nearly flat after week 1.
  -- For a batch allocated days ago (Asimov 08-13, Copperhead 08-13) D is genuinely 0, C(0)
  -- is 0, and the whole curve is still ahead of them: 2c becomes C(w), ~15% not ~2%.
  -- No row exists at K=0 in MS_RATE_ACT_V, so the COALESCE below supplies C(0)=0.
  LEFT JOIN MS_RATE_ACT_V cd ON cd.CODENAME = p.CODENAME AND cd.K = p.D
  LEFT JOIN MS_RATE_ACT_V cw ON cw.CODENAME = p.CODENAME AND cw.K = LEAST(p.D + w.WKS, 5)
  GROUP BY 1,2
)
SELECT
    w.CODENAME, w.PLAN_DOMAIN, w.WKS,
    COALESCE(c2.N_POOL,0)                               AS N_POOL,
    COALESCE(c2.C2, 0)                                  AS C2_ACTRATE,
    ROUND(COALESCE(pmid.P_K, 1), 4)                     AS D2_RETRATE,
    IFF(w.WKS = 0, 0, ROUND(COALESCE(chalf.C_K, 0), 4)) AS B3_ACTRATE,
    ROUND(COALESCE(pq.P_K, 1), 4)                       AS C3_RETRATE,
    rs.ACT_SRC, rs.RET_SRC, rs.ACT_N1, rs.RET_N1, rs.ZERO_ACT, rs.OFF_PLATFORM
FROM w
LEFT JOIN c2 ON c2.CODENAME = w.CODENAME AND c2.PLAN_DOMAIN = w.PLAN_DOMAIN
JOIN MS_RATE_SRC rs ON rs.CODENAME = w.CODENAME
LEFT JOIN MS_RATE_RET_V pmid  ON pmid.CODENAME  = w.CODENAME AND pmid.K  = CEIL(w.WKS/2.0)
LEFT JOIN MS_RATE_ACT_V chalf ON chalf.CODENAME = w.CODENAME AND chalf.K = GREATEST(CEIL(w.WKS/2.0),1)
LEFT JOIN MS_RATE_RET_V pq    ON pq.CODENAME    = w.CODENAME AND pq.K    = CEIL(w.WKS/4.0);

-- 1b is unaffected by the activation basis, but rebuild it so it picks up any RET_SRC
-- change and drops the stray null-domain row.
CREATE OR REPLACE TABLE MS_RATE_1B
  COMMENT = 'Blended retention now->peak for the trailing-week actives, by codename x plan domain. P(min(t+w,5))/P(min(t,5)) capped at 1, weighted by the tenure mix of those actives.'
AS
WITH ten AS (
  SELECT r.CODENAME, r.PLAN_DOMAIN, r.USER_ID,
         LEAST(GREATEST(DATEDIFF('week', f.WK0, DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE())), 0), 5) AS T
  FROM MS_T7_RESOLVED r
  JOIN (SELECT CODENAME, USER_ID, MIN(WK) WK0 FROM MS_RATE_ECWEEK GROUP BY 1,2) f
    ON f.CODENAME = r.CODENAME AND f.USER_ID = r.USER_ID
  WHERE r.PLAN_DOMAIN IS NOT NULL
),
w AS (SELECT CODENAME, PLAN_DOMAIN,
             LEAST(GREATEST(DATEDIFF('week',DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE()), ANY_VALUE(PEAK_WK)),0),5) AS WKS
      FROM MS_PLAN_PEAK_T7 WHERE PLAN_DOMAIN IS NOT NULL GROUP BY 1,2)
SELECT
    t.CODENAME, t.PLAN_DOMAIN,
    COUNT(*)                  AS N_ACTIVES,
    ANY_VALUE(w.WKS)          AS WKS,
    ANY_VALUE(rs.RET_SRC)     AS RET_SRC,
    ANY_VALUE(rs.RET_N1)      AS RET_N1,
    ROUND(AVG(LEAST(IFF(p0.P_K IS NULL OR p0.P_K = 0, 1.0, p1.P_K / p0.P_K), 1.0)), 4) AS B1
FROM ten t
JOIN w  ON w.CODENAME = t.CODENAME AND w.PLAN_DOMAIN = t.PLAN_DOMAIN
JOIN MS_RATE_SRC rs ON rs.CODENAME = t.CODENAME
LEFT JOIN MS_RATE_RET_V p0 ON p0.CODENAME = t.CODENAME AND p0.K = t.T
LEFT JOIN MS_RATE_RET_V p1 ON p1.CODENAME = t.CODENAME AND p1.K = LEAST(t.T + w.WKS, 5)
GROUP BY t.CODENAME, t.PLAN_DOMAIN;

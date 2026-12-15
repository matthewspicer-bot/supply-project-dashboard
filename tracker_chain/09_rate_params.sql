-- =====================================================================================
-- Tracker refresh, step 9: rebuild the forecast RATE parameters from source.
--
-- Replaces the last thing still carried from the "REBASED 2026-08-12 (v3)" layer:
--   1b  blended retention of the trailing-week actives, from now to peak
--   2c  probability an allocated-but-not-yet-active EC activates before peak
--   2d  retention of those, from their activation to peak
--   3b  probability an EC allocated BETWEEN NOW AND PEAK activates before peak
--   3c  retention of those, from their activation to peak
--
-- Both curves are rebuilt here rather than read from MS_RET_CURVE / MS_PARAM_ACT2 (8/09).
-- Definitions follow the tab's own stated convention, so the printed explanation stays true:
--   retention  P_k = share of ECs still active k weeks after they FIRST activated
--   1b         = P(min(t+w,5)) / P(min(t,5)), capped at 100%, blended over the tenure
--                distribution of the project's CURRENT actives. w = weeks to peak.
--   activation C_k = cumulative share of allocated ECs who first submitted within k weeks
--
-- ⭐ CURVE SELECTION: a project's own curve is used only where it has >= 25 ECs behind
-- week 1; otherwise the portfolio curve. Each rate carries the source it used so the cell
-- comment can name it.
--
-- ⚠ Capped at 100%. Several projects read ABOVE 1.0 on later steps because those steps are
-- measured on far smaller, self-selected groups (the earliest joiners). We do not let that
-- manufacture headcount growth.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- ---------------------------------------------------------------------------- step 9a
-- EC x week activity for the tracker projects, 20 weeks back. One row per EC-week where
-- the EC submitted. Same activity definition as the actives chain: a SUBMISSION-source
-- version, attributed to the submitter.
CREATE OR REPLACE TABLE MS_RATE_ECWEEK
  COMMENT = 'EC x ISO week activity per project, 20 weeks. Feeds the retention curve. Activity = a SUBMISSION-source SUBMISSION_VERSION, attributed to SUBMISSION.submitter_user_id.'
AS
SELECT DISTINCT
    x.CODENAME,
    s.SUBMITTER_USER_ID                   AS USER_ID,
    DATE_TRUNC('week', v.CREATED_AT)::DATE AS WK
FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s
     ON s.SUBMISSION_ID = v.SUBMISSION_ID
    AND NOT COALESCE(s._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = s.PROJECT_ID
    AND v.CREATED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND v.CREATED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)   -- cutoff, 03 step 3t
WHERE v.VERSION_SOURCE_ENUM = 'SUBMISSION'
  AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE)
  AND v.CREATED_AT >= DATEADD('week', -20, CURRENT_DATE())
  AND v.CREATED_AT <  CURRENT_DATE();

-- ---------------------------------------------------------------------------- step 9b
-- Retention curve. k is weeks since the EC's first observed active week on that project.
-- An EC only contributes to step k if k weeks have actually elapsed since they started,
-- otherwise a young cohort would read as churned.
CREATE OR REPLACE TABLE MS_RATE_RET
  COMMENT = 'P_k = share of ECs still active k weeks after first activation, per project and for the portfolio. k capped at 5 (the curve is held flat past its last well-measured week).'
AS
WITH first_wk AS (
  SELECT CODENAME, USER_ID, MIN(WK) AS WK0 FROM MS_RATE_ECWEEK GROUP BY 1,2
),
last_obs AS (SELECT DATE_TRUNC('week', DATEADD('day',-1,CURRENT_DATE()))::DATE AS WKMAX),
steps AS (SELECT COLUMN1 AS K FROM VALUES (0),(1),(2),(3),(4),(5)),
elig AS (   -- EC x step, only where the step is old enough to observe
  SELECT f.CODENAME, f.USER_ID, s.K, DATEADD('week', s.K, f.WK0)::DATE AS TARGET_WK
  FROM first_wk f CROSS JOIN steps s CROSS JOIN last_obs l
  WHERE DATEADD('week', s.K, f.WK0) <= l.WKMAX
),
hit AS (
  SELECT e.CODENAME, e.USER_ID, e.K,
         IFF(a.USER_ID IS NOT NULL, 1, 0) AS ACTIVE
  FROM elig e
  LEFT JOIN MS_RATE_ECWEEK a
         ON a.CODENAME = e.CODENAME AND a.USER_ID = e.USER_ID AND a.WK = e.TARGET_WK
)
SELECT CODENAME AS PROJ, K, COUNT(*) AS N_K, AVG(ACTIVE)::FLOAT AS P_K
FROM hit GROUP BY 1,2
UNION ALL
SELECT 'PORTFOLIO', K, COUNT(*), AVG(ACTIVE)::FLOAT FROM hit GROUP BY 2;

-- ---------------------------------------------------------------------------- step 9c
-- Activation curve. C_k = cumulative share of allocated ECs who first submitted within k
-- weeks of allocation. Only ECs allocated at least k weeks ago count toward step k.
CREATE OR REPLACE TABLE MS_RATE_ACT
  COMMENT = 'C_k = cumulative share of allocated ECs first submitting within k weeks of allocation, per project and portfolio. From ALL_POST_ALLOCATION_FUNNEL via MS_ALLOC_RESOLVED.'
AS
WITH a AS (
  SELECT DISTINCT CODENAME, EC_EMAIL, DATE_ALLOC, FIRST_SUBMITTED_AT
  FROM MS_ALLOC_RESOLVED
  WHERE DATE_ALLOC IS NOT NULL
),
steps AS (SELECT COLUMN1 AS K FROM VALUES (1),(2),(3),(4),(5)),
elig AS (
  SELECT a.CODENAME, a.EC_EMAIL, s.K,
         IFF(a.FIRST_SUBMITTED_AT IS NOT NULL
             AND DATEDIFF('day', a.DATE_ALLOC, a.FIRST_SUBMITTED_AT) <= s.K * 7, 1, 0) AS ACTIVATED
  FROM a CROSS JOIN steps s
  WHERE DATEADD('week', s.K, a.DATE_ALLOC) <= CURRENT_DATE()
)
SELECT CODENAME AS PROJ, K, COUNT(*) AS N_K, AVG(ACTIVATED)::FLOAT AS C_K
FROM elig GROUP BY 1,2
UNION ALL
SELECT 'PORTFOLIO', K, COUNT(*), AVG(ACTIVATED)::FLOAT FROM elig GROUP BY 2;

-- ---------------------------------------------------------------------------- step 9d
-- Which curve each project is allowed to use: its own where it has >= 25 ECs behind step 1.
CREATE OR REPLACE TABLE MS_RATE_SRC
  COMMENT = 'Per project: whether the retention / activation curve used is the project own or the portfolio fallback, with the n behind the decision.'
AS
WITH p AS (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7)
SELECT p.CODENAME,
       COALESCE(r.N_K, 0) AS RET_N1,
       IFF(COALESCE(r.N_K,0) >= 25, 'own', 'portfolio') AS RET_SRC,
       COALESCE(a.N_K, 0) AS ACT_N1,
       IFF(COALESCE(a.N_K,0) >= 25, 'own', 'portfolio') AS ACT_SRC
FROM p
LEFT JOIN MS_RATE_RET r ON r.PROJ = p.CODENAME AND r.K = 1
LEFT JOIN MS_RATE_ACT a ON a.PROJ = p.CODENAME AND a.K = 1;

-- ---------------------------------------------------------------------------- step 9e
-- Curves resolved to the row each project will actually read, k = 0..5.
-- ⚠ MONOTONISED. Each step is measured on a DIFFERENT eligible cohort (only ECs old
-- enough to observe at step k count toward it), so the raw curves wobble: Sentinel Ultra
-- reads 0.5488 at k=4 then 0.5610 at k=5. A survival curve cannot rise. Taking a running
-- MIN holds it flat instead of letting a small, self-selected late cohort manufacture
-- headcount growth -- which is the same reason the 1b ratio is capped at 100%.
CREATE OR REPLACE VIEW MS_RATE_RET_V AS
SELECT CODENAME, K,
       MIN(P_K_RAW) OVER (PARTITION BY CODENAME ORDER BY K
                          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS P_K,
       SRC, N_K
FROM (
  SELECT s.CODENAME, k.K,
         COALESCE(IFF(s.RET_SRC='own', o.P_K, NULL), f.P_K) AS P_K_RAW,
         IFF(s.RET_SRC='own', 'own', 'portfolio')           AS SRC,
         COALESCE(IFF(s.RET_SRC='own', o.N_K, NULL), f.N_K) AS N_K
  FROM MS_RATE_SRC s
  CROSS JOIN (SELECT COLUMN1 AS K FROM VALUES (0),(1),(2),(3),(4),(5)) k
  LEFT JOIN MS_RATE_RET o ON o.PROJ = s.CODENAME AND o.K = k.K
  LEFT JOIN MS_RATE_RET f ON f.PROJ = 'PORTFOLIO' AND f.K = k.K
);

-- ⚠ MONOTONISED for the same reason, running MAX: a CUMULATIVE activation share cannot
-- fall, but Sentinel Ultra reads 0.3229 at k=2 then 0.2708 at k=3 off different cohorts.
-- Without this, the 2c increment (C(d+w) - C(d)) can go negative and get clamped to zero,
-- silently zeroing a real conversion expectation.
CREATE OR REPLACE VIEW MS_RATE_ACT_V AS
SELECT CODENAME, K,
       MAX(C_K_RAW) OVER (PARTITION BY CODENAME ORDER BY K
                          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS C_K,
       SRC, N_K
FROM (
  SELECT s.CODENAME, k.K,
         COALESCE(IFF(s.ACT_SRC='own', o.C_K, NULL), f.C_K) AS C_K_RAW,
         IFF(s.ACT_SRC='own', 'own', 'portfolio')           AS SRC,
         COALESCE(IFF(s.ACT_SRC='own', o.N_K, NULL), f.N_K) AS N_K
  FROM MS_RATE_SRC s
  CROSS JOIN (SELECT COLUMN1 AS K FROM VALUES (1),(2),(3),(4),(5)) k
  LEFT JOIN MS_RATE_ACT o ON o.PROJ = s.CODENAME AND o.K = k.K
  LEFT JOIN MS_RATE_ACT f ON f.PROJ = 'PORTFOLIO' AND f.K = k.K
);

-- ---------------------------------------------------------------------------- step 9f
-- 1b -- blended retention of the CURRENT actives, weighted by their tenure today.
CREATE OR REPLACE TABLE MS_RATE_1B
  COMMENT = 'Blended retention now->peak for the trailing-week actives, by codename x plan domain. P(min(t+w,5))/P(min(t,5)) capped at 1, weighted by the tenure mix of those actives.'
AS
WITH ten AS (   -- tenure in weeks of each currently-active EC, on its project
  SELECT r.CODENAME, r.PLAN_DOMAIN, r.USER_ID,
         LEAST(GREATEST(DATEDIFF('week', f.WK0, DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE())), 0), 5) AS T
  FROM MS_T7_RESOLVED r
  JOIN (SELECT CODENAME, USER_ID, MIN(WK) WK0 FROM MS_RATE_ECWEEK GROUP BY 1,2) f
    ON f.CODENAME = r.CODENAME AND f.USER_ID = r.USER_ID
),
w AS (SELECT CODENAME, PLAN_DOMAIN, ANY_VALUE(PEAK_WK) PEAK_WK,
             LEAST(GREATEST(DATEDIFF('week',DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE()), ANY_VALUE(PEAK_WK)),0),5) AS WKS
      FROM MS_PLAN_PEAK_T7 GROUP BY 1,2)
SELECT
    t.CODENAME, t.PLAN_DOMAIN,
    COUNT(*)                                              AS N_ACTIVES,
    ANY_VALUE(w.WKS)                                      AS WKS,
    ANY_VALUE(rs.RET_SRC)                                 AS RET_SRC,
    ROUND(AVG(LEAST(
        IFF(p0.P_K IS NULL OR p0.P_K = 0, 1.0, p1.P_K / p0.P_K), 1.0)), 4) AS B1
FROM ten t
JOIN w  ON w.CODENAME = t.CODENAME AND w.PLAN_DOMAIN = t.PLAN_DOMAIN
JOIN MS_RATE_SRC rs ON rs.CODENAME = t.CODENAME
LEFT JOIN MS_RATE_RET_V p0 ON p0.CODENAME = t.CODENAME AND p0.K = t.T
LEFT JOIN MS_RATE_RET_V p1 ON p1.CODENAME = t.CODENAME AND p1.K = LEAST(t.T + w.WKS, 5)
GROUP BY t.CODENAME, t.PLAN_DOMAIN;

-- ---------------------------------------------------------------------------- step 9g
-- 2c / 2d / 3b / 3c, per project-domain.
--   2c  blended over the allocation-age mix of the not-yet-active pool:
--       (C(min(d+w,5)) - C(d)) / (1 - C(d))  -- the chance they convert in the time left
--   2d  P(ceil(w/2)) -- they activate on average halfway to peak, so half the window remains
--   3b  C(ceil(w/2)) -- a future allocation lands on average halfway, so has half the window
--   3c  P(ceil(w/4)) -- and then activates on average halfway through what is left
-- w = 0 forces 2c and 3b to 0: there is no time to allocate someone and have them start.
CREATE OR REPLACE TABLE MS_RATE_234
  COMMENT = 'Forecast rates 2c/2d/3b/3c by codename x plan domain, from the rebuilt activation and retention curves.'
AS
WITH w AS (SELECT CODENAME, PLAN_DOMAIN,
                  LEAST(GREATEST(DATEDIFF('week',DATEADD('day', -(DAYOFWEEKISO(CURRENT_DATE())-1), CURRENT_DATE()), ANY_VALUE(PEAK_WK)),0),5) AS WKS
           FROM MS_PLAN_PEAK_T7 GROUP BY 1,2),
pool AS (   -- allocation age, in weeks, of each not-yet-active allocated EC
  SELECT CODENAME, PLAN_DOMAIN, EC_EMAIL,
         LEAST(GREATEST(DATEDIFF('week', DATE_ALLOC, CURRENT_DATE()), 0), 5) AS D
  FROM MS_ALLOC_RESOLVED
  WHERE FIRST_SUBMITTED_AT IS NULL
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
  LEFT JOIN MS_RATE_ACT_V cd ON cd.CODENAME = p.CODENAME AND cd.K = GREATEST(p.D,1)
  LEFT JOIN MS_RATE_ACT_V cw ON cw.CODENAME = p.CODENAME AND cw.K = LEAST(GREATEST(p.D,1) + w.WKS, 5)
  GROUP BY 1,2
)
SELECT
    w.CODENAME, w.PLAN_DOMAIN, w.WKS,
    COALESCE(c2.N_POOL,0)                        AS N_POOL,
    COALESCE(c2.C2, 0)                           AS C2_ACTRATE,
    ROUND(COALESCE(pmid.P_K, 1), 4)              AS D2_RETRATE,
    IFF(w.WKS = 0, 0, ROUND(COALESCE(chalf.C_K, 0), 4)) AS B3_ACTRATE,
    ROUND(COALESCE(pq.P_K, 1), 4)                AS C3_RETRATE,
    ANY_VALUE(rs.ACT_SRC)                        AS ACT_SRC,
    ANY_VALUE(rs.RET_SRC)                        AS RET_SRC
FROM w
LEFT JOIN c2 ON c2.CODENAME = w.CODENAME AND c2.PLAN_DOMAIN = w.PLAN_DOMAIN
JOIN MS_RATE_SRC rs ON rs.CODENAME = w.CODENAME
LEFT JOIN MS_RATE_RET_V pmid  ON pmid.CODENAME  = w.CODENAME AND pmid.K  = CEIL(w.WKS/2.0)
LEFT JOIN MS_RATE_ACT_V chalf ON chalf.CODENAME = w.CODENAME AND chalf.K = GREATEST(CEIL(w.WKS/2.0),1)
LEFT JOIN MS_RATE_RET_V pq    ON pq.CODENAME    = w.CODENAME AND pq.K    = CEIL(w.WKS/4.0)
GROUP BY w.CODENAME, w.PLAN_DOMAIN, w.WKS, c2.N_POOL, c2.C2, pmid.P_K, chalf.C_K, pq.P_K;

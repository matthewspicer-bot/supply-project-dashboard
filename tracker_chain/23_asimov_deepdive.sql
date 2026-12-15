-- =====================================================================================
-- Tracker refresh, step 23: the Asimov deep-dive dataset.
--
-- ⭐ 2026-09-09, Matt: "For each domain in the ramp plan (including the domains that are over),
-- I want to see everyone allocated, everyone who has activated, datapoints accepted in total so
-- far, and total cumulative datapoints in plan."
--
-- ⚠ THIS TAB IS CUMULATIVE, NOT WINDOWED, and that is the whole point of it. Every other tab in
-- the workbook scores a 7-day window against one plan week; Asimov's plan is a ROTATING campaign
-- (a different 3-4 domains get 35 ECs each week and never repeat), so a windowed view hides most
-- of the project most of the time -- 26 of its 41 domains are zero this week and zero at peak and
-- get dropped. Here nothing is dropped and nothing is windowed: allocated-ever, activated-ever,
-- accepted-to-date, planned-in-total.
--
-- ⚠ ALL 41 PLAN DOMAINS APPEAR, including ones whose weeks have passed and ones not yet started.
-- A domain reading 0 activated is making a claim -- either nobody has worked it yet, or its
-- platform project does not exist. HAS_PIPELINE distinguishes those two, because "0 because it
-- has not started" and "0 because we cannot see it" must never look the same.
-- =====================================================================================
USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- Asimov's platform projects carry the domain in a bracketed prefix: "[Asimov - Analytics]
-- Documents". MS_DOMAIN_RULES already maps them (step 3a, extended to all 17 live segments on
-- 2026-09-09), so this reuses that mapping rather than re-deriving it from the names.
CREATE OR REPLACE TABLE MS_ASIMOV_DEEPDIVE
  COMMENT = 'Per-plan-domain cumulative view of Asimov: allocated, activated, accepted DPs to date, planned DPs in total. Rebuilt nightly by TRACKER_CHAIN_A_TASK.'
AS
WITH -- ⚠ READ FROM THE RAW MIRROR, NOT MS_PLAN_LONG_T7. That table starts at the comparison week by
-- design, so a domain whose weeks have PASSED shows a planned total of 0 -- which is the exact
-- opposite of what this tab is for ("including the domains that are over"). The full plan
-- history is only in RAMP_PLANS_LONG_V, so that is what the cumulative columns read.
latest_sheet AS (
  SELECT v.SHEET_ID FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Asimov'
  GROUP BY v.SHEET_ID ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC LIMIT 1
),
full_plan AS (
  SELECT v.LEVEL AS PLAN_DOMAIN, v.DIMENSION, v.WEEK_START_DATE, GREATEST(v.QTY, 0) AS QTY
  FROM MS_RAMP_PLANS_V v JOIN latest_sheet l ON l.SHEET_ID = v.SHEET_ID
  WHERE v.LEVEL NOT ILIKE 'Project_Level'
),
dp_plan AS (                 -- (d) cumulative datapoints across the WHOLE plan, every week of it
  SELECT PLAN_DOMAIN, SUM(QTY) AS DP_PLANNED_TOTAL,
         MIN(IFF(QTY > 0, WEEK_START_DATE, NULL)) AS FIRST_WK,
         MAX(IFF(QTY > 0, WEEK_START_DATE, NULL)) AS LAST_ACTIVE_WK
  FROM full_plan WHERE DIMENSION = 'Datapoints' GROUP BY 1
),
plan_domains AS (SELECT DISTINCT PLAN_DOMAIN FROM full_plan),
hc_plan AS (
  SELECT PLAN_DOMAIN, MAX(QTY) AS PEAK_HC_ANY_WEEK,
         MIN(IFF(QTY > 0, WEEK_START_DATE, NULL)) AS HC_FIRST_WK,
         MAX(IFF(QTY > 0, WEEK_START_DATE, NULL)) AS HC_LAST_WK
  FROM full_plan WHERE DIMENSION = 'EC Headcount' GROUP BY 1
),
proj AS (                    -- plan domain -> the platform projects that serve it
  SELECT r.PLAN_DOMAIN, x.PROJECT_ID, x.NAME
  FROM MS_DOMAIN_RULES r
  JOIN MS_XW_F x ON x.NAME = r.PATTERN
  WHERE r.CODENAME = 'Asimov' AND r.METHOD = 'D_PIPELINE' AND r.RULE_TYPE = 'EXACT'
),
alloc AS (                   -- (a) everyone ever allocated to the domain
  SELECT PLAN_DOMAIN, COUNT(DISTINCT LOWER(EC_EMAIL)) AS ECS_ALLOCATED
  FROM MS_ALLOC_RESOLVED WHERE CODENAME = 'Asimov' AND PLAN_DOMAIN IS NOT NULL
  GROUP BY 1
),
activated AS (               -- (b) everyone who has ever submitted on that domain's projects
  SELECT p.PLAN_DOMAIN,
         COUNT(DISTINCT s.SUBMITTER_USER_ID) AS ECS_ACTIVATED,
         MAX(v.CREATED_AT)::DATE             AS LAST_SUBMISSION
  FROM proj p
  JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s ON s.PROJECT_ID = p.PROJECT_ID
       AND NOT COALESCE(s._FIVETRAN_DELETED, FALSE)
  JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v ON v.SUBMISSION_ID = s.SUBMISSION_ID
       AND v.VERSION_SOURCE_ENUM = 'SUBMISSION'
       AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE)
  GROUP BY 1
),
-- ⭐ 2026-09-09, Matt: for everyone allocated, how many are simply NEW, and how many are busy
-- on something else? A domain with 81 allocated and 4 activated is a different problem depending
-- on the answer -- people who have never started, versus people already producing elsewhere who
-- were allocated here on top. Both measured over the last 30 days, against the SAME denominator
-- as column C so the three columns read together.
-- ⚠ "Elsewhere" means any project OUTSIDE Asimov. Not "outside this domain" -- someone working
-- another Asimov domain is doing the project's work, and counting them as distracted would be
-- wrong. The two flags are not exclusive: a new EC can also be active elsewhere.
u AS (
  SELECT LOWER(EMAIL) AS EMAIL, MIN(USER_ID) AS USER_ID, MIN(CREATED_AT) AS CREATED_AT
  FROM SNORKEL_DB.STRATEGY.PLATFORM_USER_V WHERE EMAIL IS NOT NULL GROUP BY 1
),
recent_activity AS (          -- submissions (incl. evaluation versions), reviews, adjudications
  SELECT sv.AUTHOR_USER_ID AS UID, s.PROJECT_ID
  FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION sv
  JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s ON s.SUBMISSION_ID = sv.SUBMISSION_ID
  WHERE sv.CREATED_AT >= DATEADD(day, -30, CURRENT_DATE())
    AND NOT COALESCE(sv._FIVETRAN_DELETED, FALSE)
  UNION ALL
  SELECT r.REVIEWER_USER_ID, r.PROJECT_ID FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.REVIEW) r
  WHERE r.CREATED_AT >= DATEADD(day, -30, CURRENT_DATE())
    AND NOT COALESCE(r._FIVETRAN_DELETED, FALSE)
  UNION ALL
  SELECT ad.ADJUDICATOR_USER_ID, ad.PROJECT_ID FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ADJUDICATION) ad
  WHERE ad.CREATED_AT >= DATEADD(day, -30, CURRENT_DATE())
    AND NOT COALESCE(ad._FIVETRAN_DELETED, FALSE)
),
alloc_people AS (
  SELECT DISTINCT PLAN_DOMAIN, LOWER(EC_EMAIL) AS EMAIL
  FROM MS_ALLOC_RESOLVED WHERE CODENAME = 'Asimov' AND PLAN_DOMAIN IS NOT NULL AND EC_EMAIL IS NOT NULL
),
cohort AS (
  SELECT ap.PLAN_DOMAIN,
         COUNT(*)                                                        AS ECS_WITH_EMAIL,
         SUM(IFF(u.USER_ID IS NULL, 1, 0))                               AS ECS_NO_ACCOUNT,
         SUM(IFF(u.CREATED_AT >= DATEADD(day, -30, CURRENT_DATE()), 1, 0)) AS ECS_NEW_30D,
         SUM(IFF(EXISTS (SELECT 1 FROM recent_activity ra
                         WHERE ra.UID = u.USER_ID
                           AND ra.PROJECT_ID NOT IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK
                                                     WHERE CODENAME = 'Asimov')), 1, 0))
                                                                         AS ECS_ACTIVE_ELSEWHERE_30D,
         -- ⭐ 2026-09-09, Matt renamed the column "Active elsewhere, NOT Asimov". The inclusive
         -- version above counted 92 people who were ALSO working Asimov, which read as "working
         -- somewhere else instead" when it meant "has touched another project". This is the
         -- exclusive one and it is what the tab shows: active off-Asimov and NOT on Asimov in the
         -- same 30 days. 298 inclusive -> 206 exclusive.
         -- ⚠ Measured both ways on 2026-09-09 (excluding 30-day Asimov activity vs excluding
         -- EVER having worked Asimov) and they are identical, per domain and in total: nobody who
         -- ever worked Asimov is active elsewhere without also being active on Asimov now.
         SUM(IFF(EXISTS (SELECT 1 FROM recent_activity ra
                         WHERE ra.UID = u.USER_ID
                           AND ra.PROJECT_ID NOT IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK
                                                     WHERE CODENAME = 'Asimov'))
                 AND NOT EXISTS (SELECT 1 FROM recent_activity ra2
                                 WHERE ra2.UID = u.USER_ID
                                   AND ra2.PROJECT_ID IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK
                                                          WHERE CODENAME = 'Asimov')), 1, 0))
                                                                         AS ECS_ELSEWHERE_NOT_ASIMOV_30D
  FROM alloc_people ap LEFT JOIN u ON u.EMAIL = ap.EMAIL
  GROUP BY 1
),
accepted AS (                -- (c) accepted datapoints to date, on the tracker's REVIEW basis:
  SELECT p.PLAN_DOMAIN, COUNT(DISTINCT r.SUBMISSION_ID) AS DP_ACCEPTED_TO_DATE
  FROM proj p
  JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.REVIEW) r ON r.PROJECT_ID = p.PROJECT_ID
       AND r.REVIEW_RESULT_ENUM = 'ACCEPT'
       AND NOT COALESCE(r._FIVETRAN_DELETED, FALSE)
  -- an ACCEPT that a later REJECT / NEEDS_REVISION overturned is not an accepted datapoint.
  WHERE NOT EXISTS (
    SELECT 1 FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.REVIEW) r2
    WHERE r2.SUBMISSION_ID = r.SUBMISSION_ID AND r2.CREATED_AT > r.CREATED_AT
      AND r2.REVIEW_RESULT_ENUM IN ('REJECT', 'NEEDS_REVISION')
      AND NOT COALESCE(r2._FIVETRAN_DELETED, FALSE))
  GROUP BY 1
)
SELECT
    d.PLAN_DOMAIN,
    COALESCE(a.ECS_ALLOCATED, 0)              AS ECS_ALLOCATED,
    COALESCE(co.ECS_NEW_30D, 0)               AS ECS_NEW_30D,
    COALESCE(co.ECS_ACTIVE_ELSEWHERE_30D, 0)      AS ECS_ACTIVE_ELSEWHERE_30D,
    COALESCE(co.ECS_ELSEWHERE_NOT_ASIMOV_30D, 0)  AS ECS_ELSEWHERE_NOT_ASIMOV_30D,
    COALESCE(co.ECS_NO_ACCOUNT, 0)            AS ECS_NO_ACCOUNT,
    COALESCE(ac.ECS_ACTIVATED, 0)             AS ECS_ACTIVATED,
    COALESCE(acc.DP_ACCEPTED_TO_DATE, 0)      AS DP_ACCEPTED_TO_DATE,
    COALESCE(dp.DP_PLANNED_TOTAL, 0)          AS DP_PLANNED_TOTAL,
    COALESCE(h.PEAK_HC_ANY_WEEK, 0)           AS PEAK_HC_ANY_WEEK,
    COALESCE(dp.FIRST_WK, h.HC_FIRST_WK)::string      AS PLAN_FIRST_WK,
    COALESCE(dp.LAST_ACTIVE_WK, h.HC_LAST_WK)::string AS PLAN_LAST_ACTIVE_WK,
    ac.LAST_SUBMISSION::string                AS LAST_SUBMISSION,
    (SELECT COUNT(*) FROM proj q WHERE q.PLAN_DOMAIN = d.PLAN_DOMAIN) > 0 AS HAS_PIPELINE
FROM plan_domains d
LEFT JOIN alloc     a   ON a.PLAN_DOMAIN  = d.PLAN_DOMAIN
LEFT JOIN cohort    co  ON co.PLAN_DOMAIN = d.PLAN_DOMAIN
LEFT JOIN activated ac  ON ac.PLAN_DOMAIN = d.PLAN_DOMAIN
LEFT JOIN accepted  acc ON acc.PLAN_DOMAIN= d.PLAN_DOMAIN
LEFT JOIN dp_plan   dp  ON dp.PLAN_DOMAIN = d.PLAN_DOMAIN
LEFT JOIN hc_plan   h   ON h.PLAN_DOMAIN  = d.PLAN_DOMAIN;

-- =====================================================================================
-- Tracker refresh, step 5: accepted datapoints (MS_T7_DP*), rebuilt 2026-08-14.
--
-- Four ways to count an accepted datapoint. They are STAGES OF ONE PIPE, not competing
-- views: ACCEPTED -> PACKAGED -> DELIVERED. All four are built so the tab can show them
-- side by side, and they share ONE domain axis with the actives tab so the two reconcile.
--
--   1 Delivered (Cairo)     PACKAGED_DATA status DELIVERED. Only 6 of 24 projects ever
--                           flip a package to DELIVERED, so most projects read 0.
--   2 Packaged (variant)    same join, status PACKAGED / PACKAGED_WITH_ERRORS.
--   3 Accepted-state (Mru)  ASSIGNMENT.state_enum='ACCEPTED' on updated_at. ⚠ A SNAPSHOT,
--                           not an event: work leaves the state once packaged, and
--                           updated_at means "last touched by anything", so a packaging
--                           sweep drags stale rows into the window. Not reproducible.
--   4 Review log  <-- USED  REVIEW.review_result_enum='ACCEPT' on REVIEW.created_at. An
--                           immutable event. Filters on when the REVIEWER accepted, never
--                           on task age, so it measures review throughput -- say that when
--                           reporting it. ~38% of a week's accepts were submitted before
--                           the window.
--
-- Harborlight WAS the one exception (PACKAGED: only 9 of its 623 packaged tasks had a review row).
-- ⭐ 2026-09-23, Matt: back to REVIEW. Its workflows now have a review node -- 162 review-log accepts vs
-- 150 packaged in 09-16..09-22, 205 vs 89 the week before -- so every project is on REVIEW again.
-- ⭐ 2026-09-28, Matt: Hazy -> PACKAGED (the Cairo variant). Its workflows have no review node:
-- 242 packaged vs 0 review-log accepts in the current window, so REVIEW read it as zero.
-- ⭐ 2026-10-06, Matt: Shasta -> STATE (accepted-state). Ops accept its tasks by OPS_OVERRIDE, which writes
-- no REVIEW row: 5 accepted-state vs 0 review-log accepts in w/c 9/28. Matches the Shasta Omni dash
-- (11b03c89), which counts ASSIGNMENT ACCEPTED by updated_at (in PT; we stay on UTC windows).
-- ⭐ 2026-10-19, Matt: Otter -> WORKFLOW_A, to match how Hao Nguyen's Delivery team counts (DM 10/14,
-- Otter Omni dash 1dbb8d99 "Task Status Since Relaunch"). One datapoint = one accepted Workflow A task
-- (the build); the 2 accepted Workflow B attempts each one needs are a delivery condition, not extra
-- datapoints. The review log counted every A and B review accept: 229 in w/c 10/12 vs 26 on this basis.
-- Workflow A = a submission whose STATIC_ASSET has no source_submission_id (Workflow B assets point at
-- the A submission they attempt). Accepted = status ACCEPTED or DELIVERED in BASE.SUBMISSION_PIPELINE_STATUS
-- (COMPLETED is the dash's "Pending Adjudication", even after a review accept). Dated by the LAST accept
-- event, review or adjudication -- every A task goes through adjudication, and that is when it counts.
-- Reproduced the dash exactly on 10/19: 28 accepted since relaunch, both sides.
-- ⚠ BASE.* is due a rename by 10/30 (Clearwater migration) -- re-point this arm when it lands.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

CREATE OR REPLACE TABLE MS_T7_DPBASIS (CODENAME STRING, BASIS STRING)
  COMMENT = 'Which counting basis the DP tab trusts per project. REVIEW except Hazy = PACKAGED (2026-09-28, no review node), Shasta = STATE (2026-10-06, ops-override accepts) and Otter = WORKFLOW_A (2026-10-19, Delivery counts accepted Workflow A tasks).'
AS
SELECT CODENAME, CASE WHEN CODENAME = 'Hazy'   THEN 'PACKAGED'
                      WHEN CODENAME = 'Shasta' THEN 'STATE'
                      WHEN CODENAME = 'Otter'  THEN 'WORKFLOW_A'
                      ELSE 'REVIEW' END AS BASIS
FROM (SELECT DISTINCT CODENAME FROM MS_XW_F);

-- ---------------------------------------------------------------------------- step 5a
-- All four bases, per window, at submission grain.
CREATE OR REPLACE TABLE MS_T7_DPSUBS_W
  COMMENT = 'Accepted datapoints per window x basis, at submission grain. BASIS in (REVIEW, PACKAGED, DELIVERED, STATE, WORKFLOW_A). WORKFLOW_A is Otter only.'
AS
-- 4 -- review log. Guarded against human reversal: a later REJECT / NEEDS_REVISION on the
-- same submission voids the accept. Known gap: EVAL-driven reversals leave no REVIEW row,
-- so this overstates by ~16% on eval-heavy projects.
SELECT DISTINCT w.LABEL AS WIN, x.CODENAME, 'REVIEW' AS BASIS,
       r.SUBMISSION_ID, r.CREATED_AT AS ACCEPTED_AT
FROM MS_T7_WINDOW w
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.REVIEW) r
     ON r.CREATED_AT >= w.WIN_START AND r.CREATED_AT < w.WIN_END
    AND r.REVIEW_RESULT_ENUM = 'ACCEPT'
    AND NOT COALESCE(r._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = r.PROJECT_ID
    AND r.CREATED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND r.CREATED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)   -- cutoff, 03 step 3t
WHERE NOT EXISTS (
  SELECT 1 FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.REVIEW) r2
  WHERE r2.SUBMISSION_ID = r.SUBMISSION_ID
    AND r2.CREATED_AT > r.CREATED_AT
    AND r2.REVIEW_RESULT_ENUM IN ('REJECT', 'NEEDS_REVISION')
    AND NOT COALESCE(r2._FIVETRAN_DELETED, FALSE))

UNION ALL
-- 2 -- packaged
SELECT DISTINCT w.LABEL, x.CODENAME, 'PACKAGED', ps.SUBMISSION_ID, pd.PACKAGED_AT
FROM MS_T7_WINDOW w
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, DELIVERY_PROJECT_ID AS DELIVERY_ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PACKAGED_DATA) pd
     ON pd.PACKAGED_AT >= w.WIN_START AND pd.PACKAGED_AT < w.WIN_END
    AND pd.PACKAGING_STATUS_ENUM IN ('PACKAGED', 'PACKAGED_WITH_ERRORS')
    AND NOT COALESCE(pd._FIVETRAN_DELETED, FALSE)
JOIN SNORKEL_DB.RAW_PUBLIC_V.PACKAGED_SUBMISSION ps
     ON ps.PACKAGED_DATA_ID = pd.PACKAGED_DATA_ID
    AND NOT COALESCE(ps._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = pd.PROJECT_ID
    AND pd.PACKAGED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND pd.PACKAGED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)   -- cutoff, 03 step 3t

UNION ALL
-- 1 -- delivered
SELECT DISTINCT w.LABEL, x.CODENAME, 'DELIVERED', ps.SUBMISSION_ID, pd.PACKAGED_AT
FROM MS_T7_WINDOW w
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, DELIVERY_PROJECT_ID AS DELIVERY_ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PACKAGED_DATA) pd
     ON pd.PACKAGED_AT >= w.WIN_START AND pd.PACKAGED_AT < w.WIN_END
    AND pd.PACKAGING_STATUS_ENUM = 'DELIVERED'
    AND NOT COALESCE(pd._FIVETRAN_DELETED, FALSE)
JOIN SNORKEL_DB.RAW_PUBLIC_V.PACKAGED_SUBMISSION ps
     ON ps.PACKAGED_DATA_ID = pd.PACKAGED_DATA_ID
    AND NOT COALESCE(ps._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = pd.PROJECT_ID
    AND pd.PACKAGED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND pd.PACKAGED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)   -- cutoff, 03 step 3t

UNION ALL
-- 3 -- accepted-state snapshot. a.TASK_ID is the submission id on this join.
SELECT DISTINCT w.LABEL, x.CODENAME, 'STATE', a.TASK_ID, a.UPDATED_AT
FROM MS_T7_WINDOW w
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
     ON a.UPDATED_AT >= w.WIN_START AND a.UPDATED_AT < w.WIN_END
    AND a.STATE_ENUM = 'ACCEPTED'
    AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = a.PROJECT_ID
    AND a.UPDATED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND a.UPDATED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)   -- cutoff, 03 step 3t
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) sub
     ON sub.SUBMISSION_ID = a.TASK_ID
    AND NOT COALESCE(sub._FIVETRAN_DELETED, FALSE)

UNION ALL
-- 5 -- Workflow A accepted (Otter only). See the header: one accepted build task = one datapoint.
SELECT DISTINCT w.LABEL, x.CODENAME, 'WORKFLOW_A', acc.SUBMISSION_ID, acc.ACCEPTED_AT
FROM MS_T7_WINDOW w
JOIN (SELECT SUBMISSION_ID,
             MAX(GREATEST(COALESCE(IFF(REVIEW_RESULT = 'ACCEPT', REVIEW_CREATED_AT, NULL), '1900-01-01'),
                          COALESCE(IFF(ADJUDICATION_RESULT = 'ACCEPT', ADJUDICATION_CREATED_AT, NULL), '1900-01-01'))) AS ACCEPTED_AT
      FROM SNORKEL_DB.BASE.SUBMISSION_LIFECYCLE_LOG
      WHERE PIPELINE_ID IN (SELECT PROJECT_ID FROM MS_XW_F WHERE CODENAME = 'Otter')  -- 12/15: BASE renamed PROJECT_ID to PIPELINE_ID, chain A failed 12/11-12/15 on this line
      GROUP BY 1) acc
     ON acc.ACCEPTED_AT >= w.WIN_START AND acc.ACCEPTED_AT < w.WIN_END
JOIN SNORKEL_DB.BASE.SUBMISSION_PIPELINE_STATUS ps
     ON ps.SUBMISSION_ID = acc.SUBMISSION_ID
    AND ps.SUBMISSION_STATUS IN ('ACCEPTED', 'DELIVERED')
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s
     ON s.SUBMISSION_ID = acc.SUBMISSION_ID
    AND NOT COALESCE(s._FIVETRAN_DELETED, FALSE)
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.STATIC_ASSET) sa
     ON sa.STATIC_ASSET_ID = s.INPUT_TASK_ID
    AND sa.DATA:source_submission_id IS NULL                            -- Workflow A only
JOIN MS_XW_F x ON x.PROJECT_ID = s.PROJECT_ID
    AND x.CODENAME = 'Otter'
    AND acc.ACCEPTED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND acc.ACCEPTED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE);  -- cutoff, 03 step 3t

-- ---------------------------------------------------------------------------- step 5b
-- The shared domain axis, at submission grain, using each project's CHOSEN domain method.
-- Person-grain methods (allocation / skill tag / user tag) attach the person's domain to
-- each of their submissions; work-grain methods (task tag / form field / pipeline) read
-- the submission itself.
CREATE OR REPLACE TABLE MS_T7_DPLABELS_W
  COMMENT = 'Raw domain label per (window, codename, submission) using the chosen method. Same rules vocabulary as the actives chain.'
AS
WITH sub AS (
  SELECT DISTINCT d.WIN, d.CODENAME, d.SUBMISSION_ID,
         s.PROJECT_ID, s.INPUT_TASK_ID, s.SUBMITTER_USER_ID, x.NAME AS PROJECT_NAME
  FROM MS_T7_DPSUBS_W d
  JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s ON s.SUBMISSION_ID = d.SUBMISSION_ID
   AND NOT COALESCE(s._FIVETRAN_DELETED, FALSE)
  JOIN MS_XW_F x ON x.PROJECT_ID = s.PROJECT_ID
),
cm AS (
  SELECT CODENAME, IFF(METHOD = 'E_SKILLTAG', 'E_SKILL', METHOD) AS METHOD
  FROM MS_CHOSEN_METHOD
),
-- ⭐⭐ G_TASKCAT on the DP side. ONE CATEGORY PER TASK, FROM ITS LATEST VERSION -- Delivery's
-- own rule, from Noelle Alcorn's query (2026-09-15). This replaced a most-frequent-wins,
-- alphabetical-tie-break rule that I invented to resolve the 22% of accepted submissions
-- (57 of 257) carrying more than one category across their versions. That tie-break was
-- deterministic but arbitrary, and it moved those 57 DPs between domains on a rule nobody
-- outside this file had agreed to. "The latest version is the task's category" is the
-- project team's answer to the same question, so the ambiguity is settled by THEIR rule and
-- our DP split ties to theirs instead of merely resembling it.
--
-- No window filter on the label, and that is deliberate: the category belongs to the TASK,
-- not the week. On the review-log basis ~38% of a week's accepts were submitted before the
-- window, so windowing the label would blank exactly those.
-- One label per submission also keeps DPs mutually exclusive (Matt, 2026-09-15), so the
-- domain rows sum to the distinct project total.
tcat_pick AS (
  SELECT WIN, SUBMISSION_ID, RAW_LABEL
  FROM (
    SELECT s.WIN, s.SUBMISSION_ID,
           GET_PATH(v.DATA, 'task_category')::STRING AS RAW_LABEL
    FROM sub s
    JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'G_TASKCAT'
    JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
         ON v.SUBMISSION_ID = s.SUBMISSION_ID
        AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY s.WIN, s.SUBMISSION_ID
                               ORDER BY v.UPDATED_AT DESC) = 1
  )
  WHERE NULLIF(TRIM(RAW_LABEL), '') IS NOT NULL
)
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'B_TASKTAG' AS METHOD, t.TAG AS RAW_LABEL
FROM sub s JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'B_TASKTAG'
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.TASK_TAG) t ON t.TASK_ID = s.INPUT_TASK_ID
 AND t.TAG_TYPE_ENUM = 'REQUIRED' AND NOT COALESCE(t._FIVETRAN_DELETED, FALSE)
WHERE NULLIF(TRIM(t.TAG), '') IS NOT NULL

UNION
-- ⭐ 2026-11-17 (Matt): the 11/16 Mojave FIG language split (04 C_FORM) was never ported here, so every
-- FIG datapoint was unplaceable and the three language rows read 0 accepted. Same CASE as 04; 03 step 3y9
-- maps the three labels EXACT.
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'C_FORM',
       CASE WHEN s.CODENAME = 'Mojave'
             AND el.VALUE:"Topic":name::STRING ILIKE 'French%Italian%German%'
            THEN 'French, Italian, and German - ' ||
                 CASE WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE ANY ('French%', 'Francophone%') THEN 'French'
                      WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE 'German%'  THEN 'German'
                      WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE 'Italian%' THEN 'Italian'
                      ELSE COALESCE(el.VALUE:"Topic":"Subtopic":name::STRING, '(no subtopic)') END
       ELSE COALESCE(el.VALUE:"Field":name::STRING,  el.VALUE:"Topic":name::STRING,
                el.VALUE:"Domain":name::STRING, el.VALUE:name::STRING, el.VALUE::STRING) END
FROM sub s JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'C_FORM'
JOIN MS_T7_FORMKEYS k ON k.CODENAME = s.CODENAME
JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v ON v.SUBMISSION_ID = s.SUBMISSION_ID
 AND v.VERSION_SOURCE_ENUM = 'SUBMISSION' AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE),
     LATERAL FLATTEN(input => IFF(TYPEOF(GET(v.DATA, k.FKEY)) = 'ARRAY',
                                  GET(v.DATA, k.FKEY),
                                  ARRAY_CONSTRUCT(GET(v.DATA, k.FKEY)))) el
WHERE NULLIF(TRIM(COALESCE(el.VALUE:"Field":name::STRING,  el.VALUE:"Topic":name::STRING,
                           el.VALUE:"Domain":name::STRING, el.VALUE:name::STRING,
                           el.VALUE::STRING)), '') IS NOT NULL

UNION
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'D_PIPELINE', s.PROJECT_NAME
FROM sub s JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'D_PIPELINE'
WHERE NULLIF(TRIM(s.PROJECT_NAME), '') IS NOT NULL

UNION
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'F_USERTAG', ut.TAG
FROM sub s JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'F_USERTAG'
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.USER_TAG) ut ON ut.USER_ID = s.SUBMITTER_USER_ID
 AND ut.PROJECT_ID = s.PROJECT_ID AND NOT COALESCE(ut._FIVETRAN_DELETED, FALSE)
WHERE NULLIF(TRIM(ut.TAG), '') IS NOT NULL
  AND LOWER(TRIM(ut.TAG)) NOT IN ('submitter','reviewer','adjudicator','ec_admin',
                                  'coding','trusted_reviewer','peer_coach')

UNION
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'A_ALLOC', f.DOMAIN
FROM sub s JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'A_ALLOC'
JOIN SNORKEL_DB.STRATEGY.PLATFORM_USER_V u ON u.USER_ID = s.SUBMITTER_USER_ID
JOIN ALL_POST_ALLOCATION_FUNNEL f ON LOWER(f.EC_EMAIL) = LOWER(u.EMAIL)
 AND LOWER(f.PROJECT) = LOWER(s.CODENAME)
WHERE NULLIF(TRIM(f.DOMAIN), '') IS NOT NULL

UNION
-- G -- the picked task_category, one per submission. See the tcat_dp / tcat_pick CTEs.
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'G_TASKCAT', p.RAW_LABEL
FROM sub s
JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'G_TASKCAT'
JOIN tcat_pick p ON p.WIN = s.WIN AND p.SUBMISSION_ID = s.SUBMISSION_ID

UNION
-- G, blank arm -- an accepted DP with no task_category on any version still has to land
-- somewhere, and blank counts as Coding ('(no category)' is mapped by an EXACT rule in 03).
-- Without this arm those DPs would vanish from the tab rather than reading as Coding, and
-- the domain rows would stop summing to the distinct total.
SELECT DISTINCT s.WIN, s.CODENAME, s.SUBMISSION_ID, 'G_TASKCAT', '(no category)'
FROM sub s
JOIN cm ON cm.CODENAME = s.CODENAME AND cm.METHOD = 'G_TASKCAT'
LEFT JOIN tcat_pick p ON p.WIN = s.WIN AND p.SUBMISSION_ID = s.SUBMISSION_ID
WHERE p.SUBMISSION_ID IS NULL;

-- ---------------------------------------------------------------------------- step 5c
-- Resolve with the SAME label map the actives chain uses, so the two tabs cannot drift.
-- Labels the actives chain never saw are resolved here by the same precedence.
CREATE OR REPLACE TABLE MS_T7_DPRESOLVED_W
  COMMENT = 'Submission x plan domain per window. Expanded: a submission tagged with two domains counts in both.'
AS
WITH r AS (
  SELECT CODENAME, IFF(METHOD = 'E_SKILLTAG', 'E_SKILL', METHOD) AS METHOD,
         RULE_TYPE, PATTERN, PLAN_DOMAIN
  FROM MS_DOMAIN_RULES
),
lbl AS (SELECT DISTINCT CODENAME, METHOD, RAW_LABEL FROM MS_T7_DPLABELS_W),
cand AS (
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 1 AS PRIO
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.METHOD = l.METHOD
   AND r.RULE_TYPE = 'EXACT' AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL
  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 2
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.METHOD = l.METHOD AND r.RULE_TYPE = 'ALL'
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL
  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, p.PLAN_DOMAIN, 3
  FROM lbl l JOIN MS_PLAN_DOMAINS_T7 p ON p.CODENAME = l.CODENAME
  WHERE LOWER(l.RAW_LABEL) LIKE '%' || LOWER(p.PLAN_DOMAIN) || '%'
    AND NOT EXISTS (SELECT 1 FROM r n WHERE n.CODENAME = l.CODENAME
                      AND n.METHOD = l.METHOD AND n.RULE_TYPE = 'NOSCAN')
  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 4
  FROM lbl l JOIN r ON (r.CODENAME = l.CODENAME OR r.CODENAME = '*')
                   AND (r.METHOD = l.METHOD OR r.METHOD = '*')
   AND r.RULE_TYPE = 'SYN' AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL
),
map AS (
  SELECT DISTINCT CODENAME, METHOD, RAW_LABEL, PLAN_DOMAIN FROM cand
  QUALIFY PRIO = MIN(PRIO) OVER (PARTITION BY CODENAME, METHOD, RAW_LABEL)
)
SELECT DISTINCT l.WIN, l.CODENAME, l.SUBMISSION_ID, l.METHOD, m.PLAN_DOMAIN
FROM MS_T7_DPLABELS_W l
JOIN map m ON m.CODENAME = l.CODENAME AND m.METHOD = l.METHOD AND m.RAW_LABEL = l.RAW_LABEL;

-- ---------------------------------------------------------------------------- step 5d
-- Project x domain x basis counts -- what the DP tab's columns D through H read.
CREATE OR REPLACE TABLE MS_T7_DPSTAT
  COMMENT = 'Accepted DP by codename x plan domain x window x basis, plus IS_CHOSEN for the basis the tab trusts. Rebuilt 2026-08-14.'
AS
SELECT
    d.WIN,
    d.CODENAME,
    res.PLAN_DOMAIN,
    d.BASIS,
    (d.BASIS = b.BASIS)                     AS IS_CHOSEN,
    COUNT(DISTINCT d.SUBMISSION_ID)         AS DPS
FROM MS_T7_DPSUBS_W d
JOIN MS_T7_DPRESOLVED_W res
     ON res.WIN = d.WIN AND res.CODENAME = d.CODENAME
    AND res.SUBMISSION_ID = d.SUBMISSION_ID
LEFT JOIN MS_T7_DPBASIS b ON b.CODENAME = d.CODENAME
GROUP BY ALL;

-- Distinct memo, for the rows that are visibly excluded from the project total.
CREATE OR REPLACE TABLE MS_T7_DPMEMO
  COMMENT = 'Distinct accepted DP per codename x window x basis, ignoring domain. Memo row only -- PROJECT TOTAL is the SUM of the domain rows.'
AS
SELECT WIN, CODENAME, BASIS, COUNT(DISTINCT SUBMISSION_ID) AS DPS_DISTINCT
FROM MS_T7_DPSUBS_W
GROUP BY ALL;

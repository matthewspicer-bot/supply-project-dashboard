-- =====================================================================================
-- Tracker refresh, step 2: an INFERRED ramp for Honeybee.
--
-- Honeybee has never filed an intake form and has no Ramp_Plan_Long. Matt pointed at
-- the Anthropic staffing model instead:
--   https://docs.google.com/spreadsheets/d/12MGfhaSrb0CcLbegQE61ZeFypuNpoFSFE6kpDrXbs2k
--
-- WHAT THAT WORKBOOK ACTUALLY IS -- read this before trusting the number.
-- It is a SUPPLY-BUILD / COST model, not a client demand plan. Five tabs, three live
-- scenarios. Each projects active ECs from candidates-provided x assessment pass rate x
-- a flat 70% retention, by acquisition channel (W2 / tiber / terminal / mena), and then
-- prices the result out to a margin per datapoint.
--
--   scenario            peak active ECs   implied weekly output   channels assumed
--   Conservative                    128                897 dp    W2, tiber, terminal, mena
--   Optimistic                      264               (n/a)      + New BPO #1, New BPO #2
--   Most Optimistic                 230              3,014 dp    + New BPO #1, New BPO #2
--
-- CHOICE: Conservative. The two optimistic tabs both get there by adding two
-- unsourced "New BPO #1 / #2" channels -- supply we do not have and have not
-- identified -- so they describe an upside case, not a commitment. Conservative is
-- also the only tab whose channel list matches what is actually running today.
-- ⚠ The spread is 128 vs 264, better than 2x, so this single choice moves Honeybee's
-- gap at peak more than any measurement decision on the tab. Flagged for Matt.
--
-- NEED THIS WEEK IS DELIBERATELY NULL. The model's "# of Active ECs" row is populated
-- only from Week 1 (w/o 9/8) onward, plus a "Carryover from 1K" of 57 that is a count of
-- ECs we already have, not a target. Weeks -3/-2/-1 (8/17, 8/24, 9/1) are blank. So the
-- plan says nothing about the week commencing 2026-08-10 and the cell must read blank,
-- never 0 -- a 0 would print a fake full-headcount gap and drive a RED band off nothing.
--
-- Peak week is stored as the MONDAY (2026-09-07) to sit on the same grid as every other
-- project; the workbook labels that column "w/o 9/8". Its week labels are loose anyway --
-- it jumps 9/22 -> 9/28, a 6-day step.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- ---------------------------------------------------------------------------- step 2a
-- ⭐⭐ 2026-11-02, Matt: "For Galileo, let's make the supply tracker use the version the forecast uses. Same w/
-- honeybee." The inferred Conservative-case ramp above (peak 128 w/o 9/8) is RETIRED; Honeybee now reads the
-- demand forecast's own series, live, from the coverage model synced to Snowflake (DEMAND_COVERAGE_ROW_WEEKLY_V,
-- IS_LIVE, project 'Honeybee'). At 11/02 that is 84 / 127 / 120 / 137 ECs w/o 11/16-12/7 (Matt 11/02: pushed out
-- two weeks), 6.8 hrs per DP -- set by hand in ~/Documents/demand-forecast/02_ramp_layer.py (HONEYBEE). So the
-- tracker and the forecast cannot disagree: edit the forecast and the tracker follows on the next run.
-- Plan domain label kept as 'CCF Code-Adjacent Text' (the forecast calls it 'Coding'): the actives rule in 2b and
-- 07's off-platform GREY both key on it. Need this week / DPs this week stay NULL when the forecast has no figure
-- for $CMP_WK -- blank, never 0. Previous version: 02_honeybee_plan.sql.bak.1102b.
-- ⚠ If the live coverage file has no Honeybee row (forecast dropped it, or the laptop sync failed), this
-- yields NO peak row and Honeybee falls off the scored set -- the 06 reconciliation flags it.
CREATE OR REPLACE TEMPORARY TABLE MS_HB_FCST AS
SELECT WEEK_OF::DATE WK, SUM(ECS) EC, SUM(HOURS) / 6.8 DP
FROM SNORKEL_DB.STRATEGY.DEMAND_COVERAGE_ROW_WEEKLY_V
WHERE IS_LIVE AND KIND = 'ramp' AND PROJECT = 'Honeybee'
GROUP BY 1;

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Honeybee';
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'Honeybee', 'CCF Code-Adjacent Text',
       (SELECT NULLIF(ROUND(MAX(EC)), 0) FROM MS_HB_FCST WHERE WK = $CMP_WK), 1;

DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Honeybee';
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
SELECT 'Honeybee', 'CCF Code-Adjacent Text', WK, ROUND(EC), ROUND(EC)
FROM MS_HB_FCST
WHERE WK >= $PEAK_FLR AND EC > 0
QUALIFY ROW_NUMBER() OVER (ORDER BY EC DESC, WK ASC) = 1;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Honeybee';
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'Honeybee', 'CCF Code-Adjacent Text',
       (SELECT NULLIF(ROUND(MAX(DP)), 0) FROM MS_HB_FCST WHERE WK = $CMP_WK);

-- ---------------------------------------------------------------------------- step 2b
-- Honeybee resolves its actives by pipeline (MS_CHOSEN_METHOD = D_PIPELINE). Its three
-- existing rules rows point at the placeholder plan domain "(no ramp plan on file)",
-- which resolved every active EC to a domain the tracker cannot score. Repoint them.
-- ALL = every pipeline label for this codename maps to the single plan domain, which is
-- right here: Honeybee is a one-domain project.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Honeybee';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Honeybee', 'D_PIPELINE', 'ALL', NULL, 'CCF Code-Adjacent Text';

-- ---------------------------------------------------------------------------- step 2c
-- ⭐ RETIRED 2026-09-21 (Matt: "the latest ramp plan for black lodge has multiple domains").
-- Black Lodge's 09-20 workbook (sheet 1mcsQ26s...) carries ELEVEN practice-area rows -- Civil
-- Litigation, Corporate (Non-Litigation), Criminal Litigation, Employment, Family, Immigration,
-- Intellectual Property, Probate, Real Estate, Tax, Wils & Estates -- all zero through w/c 09-21
-- and starting w/c 09-28 (21 ECs, peak 39 at 10-12). So the standard path in 01 now expresses
-- the plan and the pseudo-domain synthesis that used to live here would have OVERRIDDEN it,
-- exactly as its own comment warned. Deleted, not disabled: the block is in
-- 02_honeybee_plan.sql.bak.0921 if the workbook ever reverts to project-level only.
-- ⚠ The actuals side cannot follow the split: Black Lodge's pipelines are named by WORK TYPE
-- (VCED / Research Datapoints and Grading) and every allocated EC is coded 'Law', so no active
-- can be placed against a practice area. 03 step 3h routes them to a non-plan label and 07
-- prints the understated-actives caveat (Housebeat pattern). That is a question for Delivery --
-- code ECs by practice area -- not something to map away.

-- ---------------------------------------------------------------------------- step 2e
-- ⭐⭐ RETIRED 2026-09-27 (Matt: "let's make the change for guardian"). The premise below -- "no task or
-- allocation signal that separates the specialties" -- was wrong: every HC_Guardian_Prod_V4 submission
-- carries a 'radio-domain' answer (Primary Care / Outpatient Care / Emergency Medicine), 100% filled. So
-- Guardian now takes the STANDARD plan path (the workbook's four specialty rows, 7 ECs each at the 9/24
-- plan) and is scored by C_FORM on that field (04 MS_T7_FORMKEYS, rules in 03 step 3q). Kept below as
-- history, disabled.
/*
-- ⭐ GUARDIAN, 2026-09-21. Same shape as the Black Lodge step above, for a different reason: the
-- workbook DOES carry four domain rows (primary care / outpatient care / emergency medicine /
-- oncology, 2-3 ECs each) but the work runs through ONE pipeline (HC_Guardian_Prod_V4_qnYAB)
-- with no task or allocation signal that separates the specialties, so a per-specialty actives
-- split would be invented. One pseudo-domain carrying the Project_Level series instead; the
-- standard path's four domain rows are deleted here so they cannot band a fake RED on zero
-- placeable actives. DERIVED FROM THE MIRROR, NOT TYPED (8 / 11 / 11 / 11 ECs, 40 / 58 DP a
-- week as of 09-21). The day the pipeline is split by specialty, DELETE this step and add
-- D_PIPELINE EXACT rules instead. Peak-week tie-break is 01's rule, as in the step above.
SET GD_DOM = '(project level - 4 MD specialties)';

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Guardian';
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'Guardian', $GD_DOM, MAX(v.QTY), 1
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Guardian'
JOIN (  -- the latest workbook only; the same latest-workbook rule as every other project
      SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Guardian'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

-- Peak floors on $PEAK_FLR like every other project, so weeks-to-peak stays on one basis.
DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Guardian';
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH pl AS (
  SELECT v.WEEK_START_DATE, SUM(v.QTY) QTY
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Guardian'
  JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
        JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Guardian'
        GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
    ON l.SHEET_ID = v.SHEET_ID
  WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
    AND v.WEEK_START_DATE >= $PEAK_FLR
  GROUP BY 1
)
SELECT 'Guardian', $GD_DOM, WEEK_START_DATE, QTY, QTY
FROM pl
QUALIFY ROW_NUMBER() OVER (ORDER BY QTY DESC NULLS LAST, WEEK_START_DATE ASC) = 1;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Guardian';
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'Guardian', $GD_DOM, MAX(v.QTY)
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Guardian'
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Guardian'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'Datapoints'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);
*/

-- ---------------------------------------------------------------------------- step 2f
-- ⭐ AORAKI, 2026-09-21 (pm). Apple GUI screenshot content understanding. The workbook's two domain
-- rows are the template placeholders 'Domain_1' / 'Domain_2', zero in every one of the 15 weeks
-- (09-07..12-14); all demand sits on Project_Level (15 ECs w/c 09-14, 60 w/c 09-21, rising). Same
-- pseudo-domain path as Black Lodge / Guardian: one row carrying the Project_Level series, and the
-- placeholder rows are deleted so they cannot band a fake RED on zero. The two platform pipelines
-- ('Aoraki - Screenshot Content Understanding', 'Aoraki - Placeholder') had ZERO submissions as of
-- 09-20, so expect 0 active vs plan until tasking starts -- that is the finding, not a mapping gap.
-- The day Delivery fills the domain rows in the workbook, DELETE this step.
SET AO_DOM = '(project level - domain rows unfilled)';

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Aoraki';
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'Aoraki', $AO_DOM, MAX(v.QTY), 1
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Aoraki'
JOIN (  -- the latest workbook only; the same latest-workbook rule as every other project
      SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Aoraki'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

-- Peak floors on $PEAK_FLR like every other project, so weeks-to-peak stays on one basis.
DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Aoraki';
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH pl AS (
  SELECT v.WEEK_START_DATE, SUM(v.QTY) QTY
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Aoraki'
  JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
        JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Aoraki'
        GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
    ON l.SHEET_ID = v.SHEET_ID
  WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
    AND v.WEEK_START_DATE >= $PEAK_FLR
  GROUP BY 1
)
SELECT 'Aoraki', $AO_DOM, WEEK_START_DATE, QTY, QTY
FROM pl
QUALIFY ROW_NUMBER() OVER (ORDER BY QTY DESC NULLS LAST, WEEK_START_DATE ASC) = 1;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Aoraki';
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'Aoraki', $AO_DOM, MAX(v.QTY)
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Aoraki'
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Aoraki'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'Datapoints'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

-- ---------------------------------------------------------------------------- step 2g
-- ⭐ NVIDIA MEDREASONING, 2026-10-22 (Matt). The 10/19 "500 plan" workbook (1sZFBOIv…, label 'Node' -> 01 manual
-- row) has NO domain rows: 113 ECs w/c 10/26 and 11/02, 57 w/c 11/09; 240/240/120 DPs. The old specialty plan
-- (1C-YEE…) is gone from MS_RAMP_PLANS_V, so without this step the project yields no plan rows. Aoraki's shape:
-- one pseudo-domain carrying the Project_Level series, one row always (NULL need before w/c 10/26).
-- The day Delivery files specialty rows again, DELETE this step and restore 03 step 3x's B_TASKTAG.
SET MR_DOM = '(project level - no specialty split)';

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'NVIDIA MedReasoning';
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'NVIDIA MedReasoning', $MR_DOM, MAX(v.QTY), 1
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'NVIDIA MedReasoning'
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'NVIDIA MedReasoning'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'NVIDIA MedReasoning';
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH pl AS (
  SELECT v.WEEK_START_DATE, SUM(v.QTY) QTY
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'NVIDIA MedReasoning'
  JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
        JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'NVIDIA MedReasoning'
        GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
    ON l.SHEET_ID = v.SHEET_ID
  WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
    AND v.WEEK_START_DATE >= $CMP_WK
  GROUP BY 1
  HAVING SUM(v.QTY) IS NOT NULL
),
-- 2026-11-17: same fallback as 01 step 1f -- a plan that ends in the comparison week takes
-- its last week as the peak instead of greying.
plf AS (
  SELECT * FROM pl
  QUALIFY WEEK_START_DATE >= $PEAK_FLR
       OR (MAX(WEEK_START_DATE) OVER () < $PEAK_FLR
           AND WEEK_START_DATE = MAX(WEEK_START_DATE) OVER ())
)
SELECT 'NVIDIA MedReasoning', $MR_DOM, WEEK_START_DATE, QTY, QTY
FROM plf
QUALIFY ROW_NUMBER() OVER (ORDER BY QTY DESC NULLS LAST, WEEK_START_DATE ASC) = 1;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'NVIDIA MedReasoning';
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'NVIDIA MedReasoning', $MR_DOM, MAX(v.QTY)
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'NVIDIA MedReasoning'
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'NVIDIA MedReasoning'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'Datapoints'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

-- ---------------------------------------------------------------------------- step 2h
-- ⭐ TERMINAL ENGINEERING (GOOGLE), 2026-11-02 (Matt). Workbook 12EN-3P9… (pinned in 01). Its Project_Level series
-- is the real plan: 12 ECs / 120 hrs / 12 DPs every week w/c 10/26-11/30, matching the intake ("10/15 ECs from the
-- Mechanical Eng domain"). Its one domain row, Mechanical Engineering, reads 100 ECs w/c 10/26 then 0 -- a typo
-- (asked Delivery to fix). So: the Aoraki / MedReasoning shape, but the pseudo-domain is NAMED 'Mechanical
-- Engineering' (the intake's only domain) and carries the Project_Level series; the typo row is replaced.
-- The day Delivery corrects the domain row to match, DELETE this step and let the normal path read it.
SET TE_CODE = 'Terminal Engineering (Google)';
SET TE_DOM  = 'Mechanical Engineering';

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = $TE_CODE;
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT $TE_CODE, $TE_DOM, MAX(v.QTY), 1
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = $TE_CODE
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = $TE_CODE
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = $TE_CODE;
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH pl AS (
  SELECT v.WEEK_START_DATE, SUM(v.QTY) QTY
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = $TE_CODE
  JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
        JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = $TE_CODE
        GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
    ON l.SHEET_ID = v.SHEET_ID
  WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'EC Headcount'
    AND v.WEEK_START_DATE >= $PEAK_FLR
  GROUP BY 1
)
SELECT $TE_CODE, $TE_DOM, WEEK_START_DATE, QTY, QTY
FROM pl
QUALIFY ROW_NUMBER() OVER (ORDER BY QTY DESC NULLS LAST, WEEK_START_DATE ASC) = 1;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = $TE_CODE;
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT $TE_CODE, $TE_DOM, MAX(v.QTY)
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = $TE_CODE
JOIN (SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = $TE_CODE
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level' AND v.DIMENSION = 'Datapoints'
  AND v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK);

-- ---------------------------------------------------------------------------- step 2i
-- ⭐⭐ GALILEO, 2026-11-02 (Matt: "make the supply tracker use the version the forecast uses"). Google O62 Medical
-- Side by Side Phase 4. The forecast uses the plan SYNCED FROM THE PLATFORM (no ramp-plan URL): Airtable intake
-- recrQ8fkAQ7LdbNzB, pushed 10/29 (Somya Vasudevan's plan), rows in RAMP_PLANS_RAW_V_2 -- w/o 10/19-11/16, peak
-- 55 ECs w/o 11/2 (Emergency & Critical Care 15 / General Medicine 25 / Primary Care 15). It supersedes the workbook
-- plan the standard path reads (intake rec8hpy, 1UxArR9t, 15/15/15 w/o 11/9-12/7). Read LIVE here -- latest
-- version of that intake -- so a re-push flows through. Same three domain names as the workbook, so 03's rules hold.
-- ⚠ If the intake has no latest-version rows, the DELETEs below would leave Galileo with no plan; the guard keeps
-- the standard-path rows instead (each DELETE only fires when the synced plan exists).
-- The day Delivery files a ramp-plan workbook that supersedes the synced plan, DELETE this step.
CREATE OR REPLACE TEMPORARY TABLE MS_GAL_SYNC AS
SELECT TRIM(LEVEL) PLAN_DOMAIN, WEEK_START_DATE WK, DIMENSION, MAX(QUANTITY) QTY
FROM SNORKEL_DB.AIRTABLE_SNORKEL_SUPPLY_APPHJOSJHFKQSLIXS.RAMP_PLANS_RAW_V_2
WHERE RAMP_PLAN_INTAKE::STRING ILIKE '%recrQ8fkAQ7LdbNzB%' AND IS_LATEST_VERSION
  AND LEVEL NOT ILIKE 'Project_Level' AND DIMENSION IN ('EC Headcount', 'Datapoints')
GROUP BY 1, 2, 3;
SET GAL_OK = (SELECT COUNT(*) > 0 FROM MS_GAL_SYNC WHERE DIMENSION = 'EC Headcount');

CREATE OR REPLACE TEMPORARY TABLE MS_GAL_SORT AS
SELECT PLAN_DOMAIN, SORT_ORD FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Galileo';

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Galileo' AND $GAL_OK;
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'Galileo', d.PLAN_DOMAIN, w.QTY,
       COALESCE(s.SORT_ORD, ROW_NUMBER() OVER (ORDER BY d.PLAN_DOMAIN))
FROM (SELECT DISTINCT PLAN_DOMAIN FROM MS_GAL_SYNC WHERE DIMENSION = 'EC Headcount') d
LEFT JOIN MS_GAL_SYNC w ON w.PLAN_DOMAIN = d.PLAN_DOMAIN AND w.DIMENSION = 'EC Headcount' AND w.WK = $CMP_WK
LEFT JOIN MS_GAL_SORT s ON s.PLAN_DOMAIN = d.PLAN_DOMAIN
WHERE $GAL_OK;

DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Galileo' AND $GAL_OK;
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH tot AS (SELECT WK, SUM(QTY) Q FROM MS_GAL_SYNC WHERE DIMENSION = 'EC Headcount' AND WK >= $PEAK_FLR GROUP BY 1),
pk AS (SELECT WK, Q FROM tot QUALIFY ROW_NUMBER() OVER (ORDER BY Q DESC, WK ASC) = 1)
SELECT 'Galileo', s.PLAN_DOMAIN, pk.WK, s.QTY, pk.Q
FROM pk JOIN MS_GAL_SYNC s ON s.WK = pk.WK AND s.DIMENSION = 'EC Headcount'
WHERE $GAL_OK;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Galileo' AND $GAL_OK;
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'Galileo', d.PLAN_DOMAIN, w.QTY
FROM (SELECT DISTINCT PLAN_DOMAIN FROM MS_GAL_SYNC WHERE DIMENSION = 'EC Headcount') d
LEFT JOIN MS_GAL_SYNC w ON w.PLAN_DOMAIN = d.PLAN_DOMAIN AND w.DIMENSION = 'Datapoints' AND w.WK = $CMP_WK
WHERE $GAL_OK;

-- ---------------------------------------------------------------------------- step 2i2
-- ⭐ NILE, 2026-11-18 (Matt: "treat it the way you treated the other platform plans" -- the Galileo shape, step 2i).
-- NVIDIA pre-sales (Reem Khattab, #daas-supply 11/17). Plan pushed from the platform 11/17, Airtable intake
-- reczSuKZGqKhnK56g, no workbook, so the standard path never sees it. Rows in RAMP_PLANS_RAW_V_2: 4 domains
-- (Astrophysics, Electrical Engineering, Molecular Biology, Radiology), 14 ECs each = 56, w/c 11/19 -> 01/11.
-- Unlike Galileo there are NO standard-path rows to keep, so nothing is deleted unless the synced plan exists.
-- The first plan date is a Thursday (11/19), so weeks are moved to their Monday (MAX within the week).
-- The day Delivery files a ramp-plan workbook for Nile, DELETE this step.
CREATE OR REPLACE TEMPORARY TABLE MS_NILE_SYNC AS
SELECT TRIM(LEVEL) PLAN_DOMAIN,
       DATEADD(day, -(DAYOFWEEKISO(WEEK_START_DATE)-1), WEEK_START_DATE) WK,
       DIMENSION, MAX(QUANTITY) QTY
FROM SNORKEL_DB.AIRTABLE_SNORKEL_SUPPLY_APPHJOSJHFKQSLIXS.RAMP_PLANS_RAW_V_2
WHERE RAMP_PLAN_INTAKE::STRING ILIKE '%reczSuKZGqKhnK56g%' AND IS_LATEST_VERSION
  AND LEVEL NOT ILIKE 'Project_Level' AND DIMENSION IN ('EC Headcount', 'Datapoints')
GROUP BY 1, 2, 3;
SET NILE_OK = (SELECT COUNT(*) > 0 FROM MS_NILE_SYNC WHERE DIMENSION = 'EC Headcount');

DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Nile' AND $NILE_OK;
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
SELECT 'Nile', d.PLAN_DOMAIN, w.QTY, ROW_NUMBER() OVER (ORDER BY d.PLAN_DOMAIN)
FROM (SELECT DISTINCT PLAN_DOMAIN FROM MS_NILE_SYNC WHERE DIMENSION = 'EC Headcount') d
LEFT JOIN MS_NILE_SYNC w ON w.PLAN_DOMAIN = d.PLAN_DOMAIN AND w.DIMENSION = 'EC Headcount' AND w.WK = $CMP_WK
WHERE $NILE_OK;

DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Nile' AND $NILE_OK;
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
WITH tot AS (SELECT WK, SUM(QTY) Q FROM MS_NILE_SYNC WHERE DIMENSION = 'EC Headcount' AND WK >= $PEAK_FLR GROUP BY 1),
pk AS (SELECT WK, Q FROM tot QUALIFY ROW_NUMBER() OVER (ORDER BY Q DESC, WK ASC) = 1)
SELECT 'Nile', s.PLAN_DOMAIN, pk.WK, s.QTY, pk.Q
FROM pk JOIN MS_NILE_SYNC s ON s.WK = pk.WK AND s.DIMENSION = 'EC Headcount'
WHERE $NILE_OK;

DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Nile' AND $NILE_OK;
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
SELECT 'Nile', d.PLAN_DOMAIN, w.QTY
FROM (SELECT DISTINCT PLAN_DOMAIN FROM MS_NILE_SYNC WHERE DIMENSION = 'EC Headcount') d
LEFT JOIN MS_NILE_SYNC w ON w.PLAN_DOMAIN = d.PLAN_DOMAIN AND w.DIMENSION = 'Datapoints' AND w.WK = $CMP_WK
WHERE $NILE_OK;

-- ---------------------------------------------------------------------------- step 2d
-- ⭐⭐ RUDDER, 2026-09-11. Matt asked why Rudder was missing and to put it back on. Same
-- shape as Black Lodge above -- a PROJECT-LEVEL-ONLY ramp synthesised into one pseudo-domain
-- -- with one extra wrinkle that needed its own rule: THE PLAN IS FORTNIGHTLY.
--
-- The workbook (19X_1YBP..., intake 09-10 19:12, 'Rudder' / 'Rudder Comparison Preference')
-- holds a single Project_Level series on a 14-day step: w/c 08-31, 09-14, 09-28, 10-12,
-- 10-26, 11-09. There are no domain rows of any kind, so MS_PLAN_LONG_T7 -- which excludes
-- Project_Level by design -- yields nothing and 06's CHK_LOST would abort the run as a lost
-- plan (see step 2c for the same trap on Black Lodge).
--
-- ⚠ WHY NEED-THIS-WEEK IS NOT AN EXACT WEEK MATCH HERE. Every other project is weekly, so
-- "the row whose WEEK_START_DATE falls in the comparison week" always exists. On a
-- fortnightly plan it exists only every other week: it is there for $CMP_WK = 08-31 and
-- absent for 09-07. An exact match would therefore blank Rudder's plan the moment the basis
-- rolls one week -- a live project reading no demand, from a plan that plainly states demand.
-- So need-this-week takes the LATEST Project_Level row at or before the comparison week, and
-- only while that row is still in force (< 14 days old). That is READING the plan, not
-- extending it: on a fortnightly cadence the 08-31 row IS the plan for 09-07. If Delivery
-- ever files a weekly plan the rule still returns the exact week, because the latest row at
-- or before it is that week.
-- ⚠ AND THE DP FIGURE IS A FORTNIGHT'S WORTH (550 at w/c 08-31, 1,650 from 09-14) while the
-- actuals window is 7 days. It is deliberately NOT pro-rated -- the plan number is the one
-- Delivery wrote -- so DP coverage on this project reads against a two-week target. Rudder
-- clears it either way today (2,408 accepted in 08-31..09-06), but the caveat has to travel
-- with the number, so 07 states it on the row.
-- ⚠ DERIVED FROM THE MIRROR, NOT TYPED, like Black Lodge. The day Delivery files real domain
-- rows, DELETE this step -- the normal path handles it and this block would silently override.
SET RD_DOM = '(project level - no domain split)';

CREATE OR REPLACE TEMPORARY TABLE MS_RUDDER_PL AS
SELECT v.DIMENSION, v.WEEK_START_DATE, v.QTY
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME) AND x.CODENAME = 'Rudder'
JOIN (  -- latest workbook only; the expired 'Preference Labeling' sheet is still in the mirror
      SELECT SHEET_ID FROM MS_RAMP_PLANS_V v2
      JOIN MS_RAMP_XW x2 ON x2.EXT = TRIM(v2.EXTERNAL_PROJECT_NAME) AND x2.CODENAME = 'Rudder'
      GROUP BY SHEET_ID ORDER BY MAX(v2.SHEET_MODIFIED_TIME) DESC LIMIT 1) l
  ON l.SHEET_ID = v.SHEET_ID
WHERE v.LEVEL ILIKE 'Project_Level'
  -- ⭐ 2026-10-09: the O29 workbook (replaced O05 -- same project and pipeline) writes its fortnightly
  -- plan with EXPLICIT 0 rows in the off-weeks (264, 0, 278, 0, 389, 0). O05 simply omitted them. A 0
  -- off-week is "no new batch point", not "no demand", so drop it; the in-force rule below then
  -- carries the last fortnightly figure exactly as it did for O05. Without this, Rudder read 0 need
  -- in w/c 10/05 while Delivery kicked off a batch on 10/08.
  AND COALESCE(v.QTY, 0) <> 0;

-- ⚠ ALWAYS ONE ROW, even when no plan point is in force -- then NEED_WK is NULL, never
-- absent and never 0. Inserting nothing was a time bomb: Rudder's plan ends w/c 11-23, so from
-- 12-07 the in-force test would match nothing, MS_PLAN_DOMAINS_T7 would have no Rudder row,
-- and 06's CHK_LOST is FATAL on a tracked project with no plan rows -- the refresh would abort
-- for a project whose plan had simply run out. (The normal expiry rescue, MS_PLAN_EXPIRED,
-- cannot catch it: that table only looks at NON-Project_Level rows, and Rudder has none.)
-- NULL is also the established reading for "no figure this week" -- a 0 prints a fake
-- full-headcount gap and can drive a RED off nothing.
DELETE FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Rudder';
INSERT INTO MS_PLAN_DOMAINS_T7 (CODENAME, PLAN_DOMAIN, NEED_WK, SORT_ORD)
WITH in_force AS (
  SELECT QTY
  FROM MS_RUDDER_PL
  WHERE DIMENSION = 'EC Headcount'
    AND WEEK_START_DATE <= DATEADD('day', 6, $CMP_WK)
    AND WEEK_START_DATE >  DATEADD('day', -14, DATEADD('day', 6, $CMP_WK))
  QUALIFY WEEK_START_DATE = MAX(WEEK_START_DATE) OVER ()
)
SELECT 'Rudder', $RD_DOM, (SELECT MAX(QTY) FROM in_force), 1;

-- Peak floors on $PEAK_FLR like every other project, so weeks-to-peak stays on one basis.
DELETE FROM MS_PLAN_PEAK_T7 WHERE CODENAME = 'Rudder';
INSERT INTO MS_PLAN_PEAK_T7 (CODENAME, PLAN_DOMAIN, PEAK_WK, NEED_PEAK, PROJ_NEED_PEAK)
-- ⚠ 2026-09-11: 01's EXACT peak rule. Both this block and step 2c used to say
-- MIN_BY(WEEK_START_DATE, -QTY), which breaks ties ARBITRARILY -- found here and fixed in
-- both. Rudder's plan is FLAT at 138 for five
-- consecutive fortnights, so every one of them is a tie for the peak, and MIN_BY returned
-- 11-09: eight weeks of phantom runway on a project whose peak demand actually starts
-- w/c 09-14. Weeks-to-peak is what the staffing plans and the roll-up are read off, so an
-- arbitrary tie-break there is not cosmetic. ROW_NUMBER with an explicit WEEK ASC tie-break
-- is deterministic, and NULLS LAST keeps a blank tail week (Rudder's plan ends with one)
-- from winning the peak -- the Asimov trap documented in 01.
SELECT 'Rudder', $RD_DOM, WEEK_START_DATE, QTY, QTY
FROM MS_RUDDER_PL
WHERE DIMENSION = 'EC Headcount' AND WEEK_START_DATE >= $PEAK_FLR
QUALIFY ROW_NUMBER() OVER (ORDER BY QTY DESC NULLS LAST, WEEK_START_DATE ASC) = 1;

-- Same shape as the headcount row above: one row always, NULL when nothing is in force.
DELETE FROM MS_PLAN_DP_T7 WHERE CODENAME = 'Rudder';
INSERT INTO MS_PLAN_DP_T7 (CODENAME, PLAN_DOMAIN, DP_WK)
WITH in_force AS (
  SELECT QTY
  FROM MS_RUDDER_PL
  WHERE DIMENSION = 'Datapoints'
    AND WEEK_START_DATE <= DATEADD('day', 6, $CMP_WK)
    AND WEEK_START_DATE >  DATEADD('day', -14, DATEADD('day', 6, $CMP_WK))
  QUALIFY WEEK_START_DATE = MAX(WEEK_START_DATE) OVER ()
)
SELECT 'Rudder', $RD_DOM, (SELECT MAX(QTY) FROM in_force);

-- ⭐ THE CADENCE IS PUBLISHED AS A FACT, not described in prose in 07. Same reasoning as
-- MS_T7_BASIS: the fortnightly caveat on this project's row has to be computed from the plan
-- the build actually read, or it becomes another hand-typed sentence that outlives its truth
-- (see the retired seed questions in 07). If Delivery re-files Rudder weekly, STEP_DAYS
-- becomes 7 and the sentence rewrites itself; if they add domain rows, step 2d is deleted and
-- the row disappears with it.
CREATE OR REPLACE TABLE MS_PLAN_CADENCE (
    CODENAME     STRING,
    PLAN_DOMAIN  STRING,
    STEP_DAYS    NUMBER,
    N_WEEKS      NUMBER,
    PLAN_WK_USED DATE,
    LAST_WK      DATE
)
  COMMENT = 'Week-step of a PROJECT-LEVEL-ONLY synthesised plan, and which plan week need-this-week was read from. Feeds the generated caveat in 07 so the fortnightly basis is never hand-typed.'
AS
WITH wk AS (
  SELECT DISTINCT WEEK_START_DATE W FROM MS_RUDDER_PL WHERE DIMENSION = 'EC Headcount'
),
st AS (
  SELECT MIN(DATEDIFF('day', W, NEXT_W)) STEP_DAYS, COUNT(*) + 1 N_WEEKS
  FROM (SELECT W, LEAD(W) OVER (ORDER BY W) NEXT_W FROM wk) WHERE NEXT_W IS NOT NULL
)
SELECT 'Rudder', $RD_DOM, st.STEP_DAYS, st.N_WEEKS,
       (SELECT MAX(W) FROM wk WHERE W <= DATEADD('day', 6, $CMP_WK)),
       (SELECT MAX(W) FROM wk)
FROM st;

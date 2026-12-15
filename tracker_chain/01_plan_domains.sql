-- =====================================================================================
-- Tracker refresh, step 1: plan demand from the LIVE ramp-plan mirror.
--
-- Basis for the 2026-09-08 build:
--   actuals window   = 2026-08-31 .. 2026-09-06  (the LAST COMPLETE reporting week)
--   comparison week  = w/c 2026-08-31  ($CMP_WK)   -- need this week, DP plan; the SAME
--                      days as the actuals window, so the two sides compare like for like
--   peak floor       = w/c 2026-09-07  ($PEAK_FLR) -- peak selection, weeks-to-peak, on
--                      the CURRENT Monday (runway is measured from today, not from the
--                      week being reported)
--                      (per-project alignment: Mon most, Fri Starfish/PaperBench/
--                       Library Design Bench, Wed Ares, Thu MedPair -- so "the plan
--                       week" is the week whose START DATE falls in 08-31..09-06)
--
-- ⭐ 2026-08-19, Matt: the two anchors are BACK TOGETHER on w/c 8/17, and the apples-to-
-- apples pinning of 8/18 is deliberately GONE. "Plans only exist at the weekly grain. The
-- goal for the rest of the week is a real-time view of how we're trending to THIS week's
-- plan, which is what gets reported next week." So the actuals window now ROLLS again --
-- trailing 7 days ending yesterday -- and is scored against the current, only-part-elapsed
-- plan week. He named the mismatch himself: "I realise it's not perfect."
-- ⚠ CONSEQUENCE, and it must travel with every number on this build: the actuals cover 7
-- days ending 8/20 while the plan covers 8/17..8/23, so the two sides are NOT the same days
-- and only ~4 of the plan week's days have actually happened. Coverage % on this build is a
-- trend indicator, not a settled result. Planned need also steps back UP from the 8/10 week,
-- so every gap widens versus the 8/18 build -- that is a restatement, not a deterioration.
--
-- Reads STRATEGY.RAMP_PLANS_LONG_V, which already applies the duplicate-week rule
-- (take the larger). This script applies the remaining judgement calls:
--   * trust DOMAIN rows over Project_Level  (Matt's rule; Sequoia/Mojave disagree)
--   * latest workbook per project only      (superseded plans carry nonsense --
--                                            the retired Mojave .xlsx claims 6,750)
--   * rename plan domains INTO the MS_DOMAIN_RULES vocabulary, and keep the plan's
--     own name alongside so hc_peak/dp_now can be read back out of the plan
--   * clamp negative headcount to 0 and FLAG it (Beech Coding is -25 at 08-10)
--
-- Saved to disk deliberately: the 8/06 and 8/12 builds were never saved and had to
-- be reverse-engineered from the tables they produced.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;
-- ⭐⭐ 2026-10-29, Matt: REPORTING DAYS ARE PACIFIC. The account default TIMEZONE is UTC, so every DATE bound
-- compared against a TIMESTAMP_TZ (the actives window, cutoffs, ::DATE casts) split days at 5 PM PT. Locus's three
-- ECs submitted the evening of 10/28 PT and landed in the NEXT window. This line runs inside the tasks' EXECUTE
-- IMMEDIATE and on the by-hand path alike; it must stay the first statement after USE in each staged file.
ALTER SESSION SET TIMEZONE = 'America/Los_Angeles';

-- ---------------------------------------------------------------------------- step 0a
-- ⭐ 2026-09-28, Matt: "Pin v7, flag v6". Copperhead had TWO live workbooks: v7 (sheet 1Hwk0oLc...,
-- intake recR0saT23r5dtT3s 09-28 17:55 UTC, 8 apps, peak 520 @ 11-09) and v6 (15UNca..., intake 09-23,
-- 5 apps, Fri-aligned, peak 260), and someone edited v6 at 19:43 UTC -- 23 min after v7's last edit.
-- Latest-per-codename is decided on SHEET_MODIFIED_TIME (five places below), so v6 won and was
-- published. Rather than change that rule portfolio-wide, a sheet listed here is dropped from every
-- tracker read of the ramp mirror via MS_RAMP_PLANS_V (01, 02, 06, 21, 23 all read it instead of
-- RAMP_PLANS_LONG_V). ⚠ Each exclusion LAPSES on its own: once a newer intake than PIN_INTAKE_AT
-- exists for the same external project name, the excluded sheet is readable again and the normal
-- rule decides. So a v8 is never blocked by a v7-era pin. Delivery was asked which plan is live.
CREATE OR REPLACE TABLE MS_RAMP_SHEET_EXCLUDE (SHEET_ID STRING, EXT STRING, PIN_INTAKE_AT TIMESTAMP_TZ,
                                               REASON STRING, SET_ON DATE)
  COMMENT = 'Ramp workbooks excluded from tracker reads (via MS_RAMP_PLANS_V) until a newer intake than PIN_INTAKE_AT lands for EXT. See 01 step 0a.'
AS SELECT * FROM VALUES
  ('15UNcaURYr4pAbCIMXn2OObhmAg7ROQsZOoH8bzF28ms', 'Copperhead', '2026-09-28 17:55:53 +00:00'::TIMESTAMP_TZ,
   'v6 superseded by v7 intake 09-28 (1Hwk0oLc...); v6 edited after v7 so won on modified time. Matt 09-28: pin v7.',
   '2026-09-28'::DATE);

-- ⭐⭐ 2026-10-09, Matt: POST-SWITCH PLANS WIN. Delivery moved intake to the new ♠️ Ramp Plan Intake
-- table on 10/01. ramp-plan-export now appends that table's post-switch submissions (not Declined;
-- Review / In Progress included) to RAMP_PLAN_INTAKE_LIVE tagged PULLED_BY = 'airtable-v2-postswitch'.
-- For any codename that has one, every OTHER workbook of that codename is dropped here, so a stale
-- pre-switch workbook edited later can never out-rank the new plan on SHEET_MODIFIED_TIME. Projects
-- with no post-switch plan keep the normal latest-workbook rule (Matt: "keep last plan").
-- Codename comes from MS_RAMP_XW on the mirror's label. MS_RAMP_XW is built later in this file; the
-- view is late-bound, so it reads this run's crosswalk by the time 1b9 and 1c query it.
-- First applied: Rudder O05 -> O29 (same project, same pipeline; Doug Cox in #daas-supply 10/08),
-- Black Lodge -> Clio VRED, Harborlight -> Abridge Hem/Onc V1, Suite Life -> Google O54 Sr SWE-bench.
-- ⭐⭐ 2026-10-22, Matt: "are there any other projects ... missing which actually have ramp plans submitted".
-- SHEET-LEVEL LABELS. The mirror labels a workbook with its intake's codename, taken from the Airtable Projects
-- link. Delivery re-linked every Abridge sub-project intake to the Airtable project 'Harborlight' (10/15), so
-- six workbooks all arrived labelled 'Harborlight': the Abridge rows (01 manual, 10/18) lost their plans, and
-- latest-per-codename handed Harborlight Beacon V18's 8-EC plan. A name can't separate them; the workbook can.
-- A sheet listed here is read under EXT instead of its mirror label, everywhere MS_RAMP_PLANS_V is read.
-- Harborlight keeps 1FOT-Kg0 (its Hem/Onc plan since 10/09). GP V34 gets its own (unscored) name so its
-- later-edited, ended plan cannot out-rank 1FOT on modified time.
CREATE OR REPLACE TABLE MS_RAMP_SHEET_LABEL (SHEET_ID STRING, EXT STRING, REASON STRING, SET_ON DATE)
  COMMENT = 'Per-workbook override of the ramp mirror label, applied in MS_RAMP_PLANS_V. For intakes whose Airtable project link no longer names their project (01 step 0a, 2026-10-22).'
AS SELECT s, e, 'Abridge intake re-linked to Airtable project Harborlight', '2026-10-22'::DATE FROM VALUES
  ('1bJw1WmodwjgGdYV3woyf1Woyuvb6Ium7IHvkRCA00B0', '[Abridge] Nursing CDS Clinical Quality'),
  ('1Pzy-G8qYM2QUXq6huNWr1YNbkrpng11Eht-l-m45Dgg', '[Abridge] Nursing CDS Clinical Quality'),
  ('1YXqnbYweIs-wxIU7ACjAKZfkrDu2blcPdVF3iYjwM8Y', '[Abridge] Beacon V17 CDS + Retrieval'),
  ('1A2DzBqVPP_1kwB_YSwb4ErsNZdkoauYo77067eSxNsk', '[Abridge] Beacon V18 Retrieval'),
  ('19UpxfNRYOtWXL_YOzLpq1_FMTlHe4RcnbTw1SI9cUKM', '[Abridge] Note Comparison - GP V36 - HPI'),
  ('130V6LvmHTbclzR10HsIrgSp7Ea2wE0C9tuTkA8Fkb8Q', '[Abridge] Note Comparison - GP V34 - PBAP & HPI')
  AS t(s, e)
-- ⭐⭐ 2026-10-29, Matt (Nina: "zencastr is missing ... copperhead submitted a new ramp"). Same disease, two more cases:
--   * ZENCASTR. Workbook 1jeFkRa9 was re-dated 10/28 (same 150 hrs, now w/c 10/26-11/02). The edit re-pulled its intake,
--     whose name had been relabelled 'Zipper' (the 10/22 codename relabel), so the manual MS_RAMP_XW row keyed on
--     '[Zencastr] - O01 ...' stopped matching and the plan was read as a new, unscored 'Zipper'. Pinned by sheet here.
--   * COPPERHEAD v10. Maria Mir filed the 6-week OSWorld 2.0 pilot (1XITHrYw, 10/27) as a NEW Airtable project
--     '[Meta] - O33 - SDS - OSWorld 2.0 (OBG) - Pilot', so the tracker kept v8 (195y1Q, 400 -> 520). v10 is read as
--     Copperhead; v8 gets its own unmapped name so a later edit to it can never out-rank v10 on modified time.
-- Keying on the workbook is the fix for the whole class: any 10/22-relabelled project (Hark/Arrakis, Node) that
-- edits its workbook will hit this. Add its sheet here the day it does.
UNION ALL
SELECT s, e, r, '2026-10-29'::DATE FROM VALUES
  ('1jeFkRa9fiDH_A9Pq0f-sAUmf0RcZlRq_t3cWf_Q15Dc', '[Zencastr] - O01 - BDD - Audio Transcription and Labeling',
   'intake renamed Zipper (10/22 relabel) when the workbook was edited 10/28'),
  ('1XITHrYw-D1a7Vm0TX-3waPwHQOI0bnaKwHOlQmjDdak', 'Copperhead',
   'v10 pilot filed as a new Airtable project [Meta] - O33 - SDS - OSWorld 2.0 (OBG) - Pilot'),
  ('195y1QKaC3eo50xg6mMKGDFpSxd2i4LuHQcO91QaKPDY', 'Copperhead v8 (superseded by v10 pilot 10/27)',
   'v8 superseded by v10; own name so it cannot out-rank v10'),
  -- 'Kiwifruit' is KORA Bench [OBG] (Airtable rec1z1pL…) under a new codename; same 12-Generalist plan. Kora had
  -- been reading 'No rows in this build -- carried forward' since the rename.
  ('1WJip2lzWKouh2JOr8GR-2a60lWG6O5kjHhwnDS5TujQ', '[(Internal) Snorkel DaaS] KORA Bench [OBG]',
   'intake renamed Kiwifruit (Airtable codename) -- it is Kora')
  AS t(s, e, r)
-- ⭐ 2026-11-02, Matt: "start incorporating it into the tracker under the name Terminal Engineering (Google)".
-- Intake rec0OrXMsmR2Czdu3 (10/29, Alejandro Sanchez / Aditya Jain) filed it as a NEW Airtable project
-- '[Snorkel AI] Terminal Bench' ("Terminus like task but for Google"), Inactive, Samples. It is NOT Terminus 3.0
-- (whose 1vA7P plan was zeroed from w/c 11/02 on 10/16). Pinned by workbook from day one -- 'Terminal Bench' is also
-- Terminus V2's internal name, so a name key is one Airtable edit away from the wrong project.
UNION ALL
SELECT s, e, r, '2026-11-02'::DATE FROM VALUES
  ('12EN-3P9PnMKYPLk7zmYlk2GZ_jVrE__2kw5hgeBQLNQ', 'Terminal Engineering (Google)',
   'new project filed 10/29 as [Snorkel AI] Terminal Bench; Matt named it Terminal Engineering (Google)')
  AS t(s, e, r)
-- ⭐ 2026-11-09, Matt ("why is TML not included"): TML's workbook 1FKfpj79 was rewritten 11/06 (scope cut to ~12K DPs;
-- 57 Generalist ECs / 268 project-level at peak, w/c 11/09-12/14) and re-pulled under a NEW intake labelled 'Telemanus'.
-- The manual MS_RAMP_XW row keys on '[TML] Video-MME-v2 (DaaS POV)', so the plan was read as an unscored auto row
-- 'Telemanus' and TML Video-MME-v2 lost its plan and its tracker row. Pinned by workbook (the Zencastr shape).
UNION ALL
SELECT s, e, r, '2026-11-09'::DATE FROM VALUES
  ('1FKfpj795gMbhE7ebgCplUOGFZ99Ohdxgm6yvu0jhhYI', '[TML] Video-MME-v2 (DaaS POV)',
   'TML plan rewritten 11/06 and re-pulled under intake Telemanus; tracker codename Telemanus (TML Video-MME-v2 until 11/18)')
  AS t(s, e, r)
-- ⭐ 2026-11-12, Matt ("yeah let's do that"): two more renamed intakes, same shape as TML.
--   * KORA Part B. Workbook 1ymcQP ("KORA Part B Ramp", intake rec1e7caVBIeAtV2A, 11/05) filed under codename
--     'Kiwifruit' and read as an unscored auto row, while Kora stayed on 1WJip2lz (ended w/c 11/02). Part B =
--     57 ECs w/c 11/09-11/30, one domain 'Clinicians, Psychologists, Pyschiatrists, Social Worker' (03 step 3y2).
--   * ASIMOV follow-on. Workbook 1vP4ywlx (intake recEX9YXk6sz3b7Br, 11/11, '[(Internal) Snorkel DaaS] Agents'' Last
--     Exam [OBG]', Airtable codename 'Atlantic'; the workbook's own overview says Codename = Asimov). 6 weeks
--     w/c 11/16-12/21; Project_Level peaks 35 but the three domain rows sum to 15 -- domain rows win (Delivery to confirm).
--     Old Asimov intake rec1yoKI (177FGaD2, ended w/c 10/26) was Declined 11/11.
UNION ALL
SELECT s, e, r, '2026-11-12'::DATE FROM VALUES
  ('1ymcQP_K9ZqcTUP7wo5UKrX25rWyqITVkaeaV-5t2AwM', '[(Internal) Snorkel DaaS] KORA Bench [OBG]',
   'KORA Part B filed under codename Kiwifruit 11/05; it is Kora')
  -- 2026-11-16, Matt: the Atlantic workbook 1vP4ywlx is UNPINNED from Asimov -- "treat Atlantic as its own project,
  -- essentially a new version of Asimov, consistent with Robert's approach" (Active Projects dash keys it 'Atlantic').
  -- It now carries its own intake label 'Atlantic' and maps through the manual MS_RAMP_XW row ('Atlantic','Atlantic').
  AS t(s, e, r);

-- ⭐⭐⭐ 2026-11-24 (Matt): "update the tracker logic to automatically also look at platform plans".
-- Since ~11/20 Delivery files ramp plans in the expert platform ("Save and Send to Supply"); the Google Sheets
-- method is retired. A platform plan has NO workbook: it exists only as rows in Airtable's Ramp Plans Raw V2
-- (Fivetran copy below, current). Before this, the tracker saw such a plan only through a hand-written step
-- (02 step 2i2 Nile, 2i Galileo), so Hue had no row at all and Shasta / Kora were scored on older workbooks.
--
-- MS_PLATFORM_PLANS shapes every platform-only plan like a RAMP_PLANS_LONG_V workbook, so MS_RAMP_PLANS_V can
-- UNION it in and every "latest plan per codename" rule downstream chooses between workbook and platform plan
-- by date with no other change. Rules:
--   * platform-only = the intake is NOT in RAMP_PLAN_INTAKE_LIVE (that pull holds only intakes with a workbook
--     URL; their Raw V2 rows are parses of workbooks the tracker already reads directly).
--   * IS_LATEST_VERSION rows, submitted on/after 2026-11-01 (older platform-only intakes are tests or long-dead
--     plans: Aoraki 9/02, Rudder Comparison 9/10, Copperhead 10/27 -- all superseded by workbooks).
--   * name = Raw V2 internal name / project group / external name, else the linked Airtable project's name.
--     'Google' is skipped: those are the Guardian/Galileo TEST intakes (Galileo's real one is read in 02 step 2i).
--   * one intake per name, the latest submitted. Weeks moved to their Monday; duplicate rows collapse (MAX).
--   * SHEET_ID = 'platform:<intake record id>'; SHEET_MODIFIED_TIME = submission date at 23:59:59 PT, because
--     Raw V2 carries a date only. A platform plan therefore wins a same-day tie with a workbook, on purpose:
--     the platform is the official intake path now.
-- New names get a crosswalk row automatically (MS_RAMP_XW, 'auto-platform'), so a new project appears with its
-- plan; its actives still need pipelines in 03 like any new project.
CREATE OR REPLACE TABLE MS_PLATFORM_PLANS
  COMMENT = 'Platform-only ramp plans (Airtable Ramp Plans Raw V2, no workbook), shaped like RAMP_PLANS_LONG_V and unioned into MS_RAMP_PLANS_V. 01 step 0a2, 2026-11-24.'
AS
WITH r AS (
  SELECT r.LEVEL, r.DIMENSION, r.WEEK_START_DATE, r.QUANTITY, r.SUBMISSION_DATE, r._FIVETRAN_SYNCED,
         GET(r.RAMP_PLAN_INTAKE, 0)::STRING AS IID,
         COALESCE(NULLIF(TRIM(r.INTERNAL_PROJECT_NAME), ''), NULLIF(TRIM(r.PROJECT_GROUP), ''),
                  NULLIF(TRIM(r.EXTERNAL_PROJECT_NAME), ''), NULLIF(TRIM(p.PROJECT_NAME), '')) AS NM
  FROM SNORKEL_DB.AIRTABLE_SNORKEL_SUPPLY_APPHJOSJHFKQSLIXS.RAMP_PLANS_RAW_V_2 r
  LEFT JOIN SNORKEL_DB.AIRTABLE_SNORKEL_SUPPLY_APPHJOSJHFKQSLIXS.PROJECTS p ON p.ID = GET(r.PROJECT, 0)::STRING
  LEFT JOIN RAMP_PLAN_INTAKE_LIVE i ON i.INTAKE_RECORD_ID = GET(r.RAMP_PLAN_INTAKE, 0)::STRING
  WHERE r.IS_LATEST_VERSION AND r.WEEK_START_DATE IS NOT NULL AND r.SUBMISSION_DATE >= '2026-11-01'
    AND i.INTAKE_RECORD_ID IS NULL
),
win AS (
  SELECT IID, NM, MAX(SUBMISSION_DATE) AS SUB, MAX(_FIVETRAN_SYNCED) AS SYNCED
  FROM r WHERE NM IS NOT NULL AND LOWER(NM) <> 'google'
  GROUP BY 1, 2
  QUALIFY ROW_NUMBER() OVER (PARTITION BY LOWER(NM) ORDER BY SUB DESC, SYNCED DESC, IID DESC) = 1
)
SELECT 'platform:' || w.IID                                        AS SHEET_ID,
       w.NM                                                        AS EXTERNAL_PROJECT_NAME,
       w.NM                                                        AS INTERNAL_PROJECT_PIPELINE_NAME,
       'platform'                                                  AS RAMP_TAB,
       TRIM(r.LEVEL)                                               AS LEVEL,
       TRIM(r.DIMENSION)                                           AS DIMENSION,
       DATEADD(day, 1 - DAYOFWEEKISO(r.WEEK_START_DATE), r.WEEK_START_DATE)::DATE AS WEEK_START_DATE,
       'Mon'                                                       AS WEEK_ALIGNMENT,
       MAX(r.QUANTITY)::FLOAT                                      AS QTY,
       COUNT(*)                                                    AS SOURCE_ROW_COUNT,
       NULL::STRING                                                AS WEEK_LABEL_MIN,
       NULL::STRING                                                AS WEEK_LABEL_MAX,
       MD5(w.IID)                                                  AS CONTENT_HASH,
       TO_TIMESTAMP_TZ(TO_CHAR(w.SUB) || ' 23:59:59')              AS SHEET_MODIFIED_TIME,
       w.SYNCED                                                    AS LOADED_AT
FROM win w
JOIN r ON r.IID = w.IID AND r.NM = w.NM
GROUP BY w.IID, w.NM, w.SUB, w.SYNCED, TRIM(r.LEVEL), TRIM(r.DIMENSION),
         DATEADD(day, 1 - DAYOFWEEKISO(r.WEEK_START_DATE), r.WEEK_START_DATE)::DATE;

CREATE OR REPLACE VIEW MS_RAMP_PLANS_V
  COMMENT = 'RAMP_PLANS_LONG_V relabelled by MS_RAMP_SHEET_LABEL, minus sheets in MS_RAMP_SHEET_EXCLUDE whose exclusion has not lapsed, minus pre-switch workbooks of any codename that has a post-10/01 intake workbook. Every tracker read of the ramp mirror goes through this (01 step 0a).'
AS
WITH lbl AS (
  SELECT v.* REPLACE (COALESCE(o.EXT, v.EXTERNAL_PROJECT_NAME) AS EXTERNAL_PROJECT_NAME)
  FROM (SELECT SHEET_ID, EXTERNAL_PROJECT_NAME, INTERNAL_PROJECT_PIPELINE_NAME, RAMP_TAB, LEVEL, DIMENSION,
               WEEK_START_DATE, WEEK_ALIGNMENT, QTY, SOURCE_ROW_COUNT, WEEK_LABEL_MIN, WEEK_LABEL_MAX,
               CONTENT_HASH, SHEET_MODIFIED_TIME, LOADED_AT FROM RAMP_PLANS_LONG_V
        UNION ALL                                  -- 2026-11-24: platform-only plans (step 0a2 above)
        SELECT SHEET_ID, EXTERNAL_PROJECT_NAME, INTERNAL_PROJECT_PIPELINE_NAME, RAMP_TAB, LEVEL, DIMENSION,
               WEEK_START_DATE, WEEK_ALIGNMENT, QTY, SOURCE_ROW_COUNT, WEEK_LABEL_MIN, WEEK_LABEL_MAX,
               CONTENT_HASH, SHEET_MODIFIED_TIME, LOADED_AT FROM MS_PLATFORM_PLANS) v
  LEFT JOIN MS_RAMP_SHEET_LABEL o ON o.SHEET_ID = v.SHEET_ID
),
post_sheets AS (
  SELECT DISTINCT REGEXP_SUBSTR(RAMP_PLAN_URL, '/spreadsheets/d/([A-Za-z0-9_-]+)', 1, 1, 'e', 1) AS SHEET_ID
  FROM RAMP_PLAN_INTAKE_LIVE
  WHERE PULLED_BY = 'airtable-v2-postswitch'
),
sheet_code AS (
  SELECT DISTINCT l.SHEET_ID, x.CODENAME
  FROM lbl l
  JOIN MS_RAMP_XW x ON LOWER(TRIM(x.EXT)) = LOWER(TRIM(l.EXTERNAL_PROJECT_NAME))
),
post_codes AS (
  SELECT DISTINCT sc.CODENAME FROM sheet_code sc JOIN post_sheets p ON p.SHEET_ID = sc.SHEET_ID
),
-- ⚠ Anti-JOIN, not NOT IN / correlated EXISTS: Snowflake refuses those inside a view at query time
-- ("Unsupported subquery type cannot be evaluated inside VIEW") -- the first 10/09 chain run died on it.
superseded AS (
  SELECT DISTINCT sc.SHEET_ID
  FROM sheet_code sc
  JOIN post_codes pc ON pc.CODENAME = sc.CODENAME
  LEFT JOIN post_sheets p ON p.SHEET_ID = sc.SHEET_ID
  WHERE p.SHEET_ID IS NULL
    AND sc.SHEET_ID NOT LIKE 'platform:%'   -- 2026-11-24: a platform plan is post-switch by definition
)
SELECT v.*
FROM lbl v
LEFT JOIN superseded s ON s.SHEET_ID = v.SHEET_ID
WHERE s.SHEET_ID IS NULL
  AND NOT EXISTS (
  SELECT 1 FROM MS_RAMP_SHEET_EXCLUDE e
  WHERE e.SHEET_ID = v.SHEET_ID
    AND NOT EXISTS (SELECT 1 FROM RAMP_PLAN_INTAKE_LIVE i
                    WHERE LOWER(TRIM(i.EXTERNAL_PROJECT_NAME)) = LOWER(TRIM(e.EXT))
                      AND i.INTAKE_CREATED_AT > e.PIN_INTAKE_AT));

-- =====================================================================================
-- ⭐⭐ THE TWO ANCHORS, REBASED 2026-09-08 (Matt) -- and they are DELIBERATELY DIFFERENT
-- WEEKS this build. Matt: "I want actuals for the last complete reporting week (8/31-9/6)
-- to be compared to the ramp plans for that same period."
--
--   CMP_WK   = 2026-08-31 -- the COMPARISON week, and it is now a FINISHED week. The actuals
--              window (8/31..9/06) covers exactly these days, so coverage % is a settled
--              result rather than an in-flight trend. This reverses the 8/19 choice, which
--              scored a part-elapsed week on purpose; 07 does not hard-code either reading,
--              it computes ALIGNED from this table and picks the sentence to match.
--   PEAK_FLR = 2026-09-07 -- the forward floor for PEAK selection and weeks-to-peak, on the
--              CURRENT Monday as always. Runway is measured from TODAY, not from the week
--              being reported: floor it on 08-31 and every weeks-to-peak reads one week
--              longer than the team actually has. Steps 09/10/12 compute WKS from the
--              current Monday, so this also keeps the peak table and the rate model on one
--              basis.
--
-- ⚠ CMP_WK < PEAK_FLR is FINE and is the point of having two names. MS_PLAN_LONG_T7 reads
--   from CMP_WK onward and MS_PLAN_PEAK_T7 filters that down to PEAK_FLR onward, so the long
--   table is a superset of what peak selection sees. Do not "tidy" them back together.
-- ⚠ ON THE NEXT REBASE, move all three together: CMP_WK and MS_T7_WINDOW to the newly
--   finished week, PEAK_FLR to the new current Monday.
-- ⚠ Per-project week alignment is honoured: "the comparison week" is the week whose START
--   DATE falls in CMP_WK .. CMP_WK+6 (Mon for most, Fri Starfish/PaperBench/Library Design
--   Bench, Wed Ares, Thu MedPair).
-- =====================================================================================
-- ⭐⭐ THE BASIS IS ONE NAMED DECISION, ROLLING ITSELF. Two modes, because Matt has now asked
-- for both and will ask again:
--
--   TRAILING        actuals = the trailing 7 days ending yesterday; plan = the CURRENT plan week.
--                   Coverage % is a live TREND -- only part of the plan week has elapsed.
--   FINISHED_WEEK   actuals = the last complete Mon-Sun week; plan = that SAME week.
--                   Coverage % is a settled RESULT; the two sides cover identical days.
--
-- ⭐ 2026-09-09, Matt: back to TRAILING -- "actuals = trailing 7 days and plan = this week
-- (week of 9/7). This will be the case until next Wednesday, when it will switch again."
--
-- ⚠ WHY THE PLAN WEEK TURNS OVER ON A WEDNESDAY, NOT A MONDAY. "This week" means the week that
-- has actually started producing: CMP_WK is the Monday of the week containing AS_OF - 2 days, so
-- a new plan week only becomes the comparison week once two of its days have elapsed. That is
-- what makes it read w/c 09-07 from Wed 09-09 through Tue 09-15, then w/c 09-14 from Wed 09-16 --
-- exactly the cadence Matt described. Change the 2 to change the switch day; nothing else moves.
--
-- ⚠ 07 DOES NOT NEED TELLING WHICH MODE THIS IS. It computes ALIGNED from the published basis
-- and picks its own header sentence, so the "trend, not a result" caveat comes back by itself
-- under TRAILING and disappears again under FINISHED_WEEK. Never hand-edit that text.
SET BASIS_MODE = 'TRAILING';                -- 'TRAILING' | 'FINISHED_WEEK'
SET PIN_AS_OF  = NULL;                      -- e.g. '2026-09-09'::DATE to build as at a past/future day
SET AS_OF      = COALESCE($PIN_AS_OF, CURRENT_DATE());

-- DAYOFWEEKISO, not DATE_TRUNC('WEEK'): DATE_TRUNC's week start follows the WEEK_START session
-- parameter, so the same script can land on a different week in two sessions with nothing to see.
SET THIS_MON = DATEADD(day, -(DAYOFWEEKISO($AS_OF)-1), $AS_OF);

SET CMP_WK = IFF($BASIS_MODE = 'TRAILING',
                 DATEADD(day, -(DAYOFWEEKISO(DATEADD(day,-2,$AS_OF))-1), DATEADD(day,-2,$AS_OF)),
                 DATEADD(day, -7, $THIS_MON));

-- The forward floor for peak selection and weeks-to-peak is the CURRENT Monday in both modes:
-- runway is measured from today, never from the week being reported.
SET PEAK_FLR = $THIS_MON;

-- ⚠ 01 OWNS THE WINDOW TOO, and 04 consumes these. chainA runs 01-05 in ONE session, so the
-- variables survive; keeping the window here is what stops the actuals and the plan week being
-- decided in two files that can disagree (which is exactly how 8/18 shipped a mislabelled build).
SET WIN_END   = IFF($BASIS_MODE = 'TRAILING', $AS_OF, DATEADD(day, 7, $CMP_WK));
SET WIN_START = DATEADD(day, -7, $WIN_END);

-- ⭐ 2026-08-19: the anchors are now PUBLISHED as a table so the workbook cannot mislabel
-- itself. 07_build_workbook.py used to carry WIN_LABEL / PLAN_WK / PEAK_BASIS_WK as
-- hand-typed constants, so the header could assert "actuals are 8/10 - 8/16" over data
-- built for a different window -- the exact class of silent bug this refresh keeps hitting.
-- 06_export_facts.py exports this table plus MS_T7_WINDOW as basis.csv, and 07 FAILS if it
-- is missing rather than falling back to a default. Matt is re-running daily this week, so
-- the window moves every day and only one place may own it.
CREATE OR REPLACE TABLE MS_T7_BASIS (CMP_WK DATE, PEAK_FLR DATE)
  COMMENT = 'The plan-week anchors this refresh was built on. CMP_WK = comparison week (need this week, DP plan); PEAK_FLR = floor for peak selection and weeks-to-peak.'
AS SELECT $CMP_WK, $PEAK_FLR;

-- ---------------------------------------------------------------------------- step 1a
-- external_project_name -> codename. The intake codename field is unreliable, so this
-- is keyed on the name the ramp WORKBOOK carries. Kept as a table so the next refresh
-- does not retype it.
-- ⭐⭐ 2026-08-19: EVERY JOIN ONTO THIS TABLE TRIMS THE MIRROR SIDE. Riga was re-filed
-- overnight (workbook modified 08-19 00:20) and its external_project_name came back as
-- 'Riga ' -- FOUR characters plus a trailing space, hex 5269676120. The equality join failed,
-- Riga produced no plan rows, and it dropped off the entire tracker: 96 mirror rows, a live
-- ramp to 09-14, and Erin Mason's open question about its new ramp plan, gone. Nothing failed
-- loudly, because CHK_LOST's exists() test used the SAME untrimmed join and therefore also
-- could not see it. One invisible space cost a whole project, one day after Rainier cost one
-- for a different reason. Trim both sides, always; never add the padded spelling to the
-- crosswalk, which fixes one day only.
-- ⭐⭐ 2026-09-15: THIS TABLE IS NO LONGER HAND-ONLY. The curated VALUES list below is still
-- authoritative -- every row in it wins -- but anything in the live intake table that is NOT in
-- it is now ADMITTED AUTOMATICALLY by the three tiers after the list. Matt asked for this after
-- Hazy: "can we not have some sort of rule that checks is there a new ramp plan here and if so,
-- adds to the crosswalk?"
--
-- The failure it closes. A workbook with no row here produces no plan rows, so the project simply
-- does not exist on the tracker and NOTHING ERRORS. Hazy filed on 09-11, its plan was parsed into
-- the mirror on 09-13, and it stayed invisible because nobody added a row. The CHK_LOST guard in
-- 06 cannot catch this: it compares against projects already in the crosswalk, so a project that
-- was never added is outside what it can see.
-- ⚠ WHY THIS WAS NOT AUTOMATED SOONER, i.e. the thing the tiers must not get wrong. Workbooks
-- keep arriving under names that are NOT the project -- 'GDPval +' is Geranium, 'Expert Math SDS'
-- is Rainier, 'Scientific Agents' is Sequoia, 'Preference Labeling' is Rudder, 'Arcee Biomedical
-- Reasoning and Arcee STEM Reasoning' is Autumn. Auto-adding those as NEW projects would create a
-- duplicate next to the real one and SPLIT ITS NUMBERS, which is worse than the gap being closed.
-- So tier 1 resolves aliases before tier 2 is allowed to mint a new codename, and an alias that
-- resolves ambiguously is refused rather than guessed.
CREATE OR REPLACE TABLE MS_RAMP_XW (EXT STRING, CODENAME STRING, IN_TRACKER BOOLEAN,
                                    SOURCE STRING)
  COMMENT = 'Ramp workbook external_project_name -> tracker codename. IN_TRACKER=false means the plan is read but the project is not scored. SOURCE: manual (curated below, always wins) / auto-alias / auto-new-production / auto-unscored.'
AS
WITH manual AS (
SELECT * FROM VALUES
  -- ⭐ 2026-08-18: three plans landed in the mirror overnight under NEW external names, and
  -- two of them belong to projects already on the tracker. Identified from
  -- RAMP_PLANS_LONG_V.INTERNAL_PROJECT_PIPELINE_NAME, not by guessing at the label:
  --   'Expert Math SDS' -> internal name 'Rainier'                  (submitted 8/17 17:56 EDT)
  --   'PaperBench+'     -> internal name 'CDG_PaperBench_Prod_ivYAH' (8/17 16:23 EDT)
  --   'Myrtle'          -> internal name 'samples-meta-website-preference' -- a SAMPLES
  --                        project, not on the tracker, so read but not scored.
  -- ⚠ Rainier's OLD 'Rainier' workbook is gone from the mirror entirely. Without this row it
  -- dropped off the tracker completely -- 140 active ECs and a live Math ramp to 10/02, with
  -- Matt's commentary attached to a project that no longer had a row. See the reconciliation
  -- check at the end of 06_export_facts.py, which now fails the run when that happens.
  -- ⭐ 2026-08-21: the SAME failure again, third time in four days. Autumn's ramp was re-filed
  -- 8/20 18:54 under 'Arcee Biomedical Reasoning and Arcee STEM Reasoning' and the OLD 'Autumn'
  -- workbook left the mirror completely, so Autumn produced no plan rows and 06's reconciliation
  -- aborted the run. Identified by INTERNAL_PROJECT_PIPELINE_NAME = 'Autumn', not by the label.
  -- Its five domain names are UNCHANGED (Clinical Medicine, Chemistry and Life Sciences, Physics
  -- and Engineering, Social Sciences, Computing and Mathematics), so no rename rows are needed.
  -- ⭐⭐ 2026-09-08, the two-week catch-up. Two TRACKED projects were re-filed under new
  -- external names while Matt was out, and both were verified against the Airtable intake
  -- record (the latest submission per project), not guessed at from the label:
  --   'GDPval +'    -> Geranium. Intake submitted 09-04 23:58, internal name
  --                    'Geranium - Production', workbook "GDPval + Ramp Plan 9/3/2026"
  --                    (created 09-04). The OLD 'Geranium' workbook ("GDPVal+ Ramp Plan",
  --                    owned by josephina.hu, intake 08-20) is superseded but still in the
  --                    mirror, so its row STAYS -- dropping it would report it as unmapped.
  --                    ⚠ Latest-per-codename separates these two by 15 HOURS of
  --                    SHEET_MODIFIED_TIME on the same day (09-04 19:20 vs 04:20). If anyone
  --                    touches the old workbook the wrong plan wins. Check which sheet_id
  --                    MS_PLAN_LONG_T7 actually picked before trusting Geranium's numbers.
  --                    This is a big restatement: need this week goes ~680 -> 139.
  --   'Harborlight' -> Harborlight. Intake submitted 09-03 21:31, internal name
  --                    'Harborlight'. Replaces the V8 workbook and CHANGES THE DOMAIN
  --                    VOCABULARY: Coding (CPT)/Endocrinology/Pediatrics are gone, and the
  --                    plan is now Medical Coders + Pulmonologists. See
  --                    MS_PLAN_DOMAIN_RENAME below and step 3c in 03_xwalk_and_rules.sql --
  --                    the rules had to move with the plan or Harborlight reads a fake RED.
  ('GDPval +',                           'Geranium',             TRUE),
  ('Harborlight',                        'Harborlight',          TRUE),
  -- ⭐⭐ 2026-09-14. TWO INTAKE RECORDS ON ONE SHEET, AND THE SECOND ONE HID THE PLAN.
  -- Matt: "Harborlight - we should be using this ramp plan ... submitted on September 12".
  -- Sheet 1TIu-RYN... is the SAME sheet the row above already maps -- it carries TWO intake
  -- records, and the mirror labels a sheet with its MOST RECENT one:
  --   recBUUKvJ0p7oU2IG  09-03 21:31  'Harborlight'                       <- mapped above
  --   recAhCyPwnCfKvcY4  09-13 00:39  'Abridge Hospitalist Actionable...' <- this row
  -- So on 09-13 the sheet stopped answering to 'Harborlight', the join dropped it, and
  -- Harborlight FELL BACK to the V8 workbook below (1okZ4jO..., last modified 08-26) --
  -- which still mapped, so the project kept a row and read 25 planned / 650 DP off a dead
  -- plan while the live one asked for 21 Medical Coders + 1 Pulmonologist + 15 NPs.
  -- ⚠ NOTHING FAILED. CHK_LOST only fires when a project yields NO plan rows, and this one
  -- yielded three; the unmapped-mirror-name warning did print and reads as noise next to the
  -- genuinely unmapped plans. A stale fallback mapping is what made the worse outcome quiet.
  -- ⚠ SAME BUG AS 'Terminus-3-Prod' FIVE COMMENTS DOWN, SAME DAY. There the old label
  -- vanished outright, so CHK_LOST caught it; here it did not. Curating string spellings by
  -- hand is the disease -- RAMP_PLAN_INTAKE_LIVE.PROJECT_LINK reads 'Harborlight' for BOTH
  -- records above and would have survived both renames. That is the fix worth making.
  ('Abridge Hospitalist Actionable Feedback Nurse Practitioner Task 1', 'Harborlight', TRUE),
  -- ⭐ 2026-09-08, READ BUT NOT SCORED. These four landed in the mirror over the two weeks
  -- and are mapped ONLY so 06's reconciliation does not report them as unmapped names.
  -- None of them earns a tracker row:
  --   Medical Coding V10 / Note Comparison Pulmonologists -- Calibration-type intakes whose
  --     numbers are EXACTLY the two component halves of the consolidated 'Harborlight'
  --     workbook above (Medical Coders 21/42/42/28 and Pulmonologists 1/13/13/12). Scoring
  --     them separately would double-count Harborlight's demand.
  --   Note Comparison - Pulmonologists -- the superseded hyphenated variant (Samples,
  --     intake 08-26/08-27, single week 09-07).
  --   Heartwood -- genuinely new, but its plan already ENDS at w/c 08-31 and it has no
  --     platform activity, so a row would be born expired.
  ('Medical Coding V10',                 'Medical Coding V10',   FALSE),
  ('Note Comparison Pulmonologists',     'Note Comparison Pulmonologists', FALSE),
  ('Note Comparison - Pulmonologists',   'Note Comparison - Pulmonologists', FALSE),
  ('Heartwood',                          'Heartwood',            FALSE),
  -- ⭐⭐ 2026-09-08, Matt: HOUSEBEAT AND BLACK LODGE GO ON THE TRACKER. Someone typed bare
  -- 'Housebeat?' and 'Blacklodge?' rows onto the published roll-up on 8/26 -- project name in
  -- column B, nothing else -- which is how the roster guard found them: they were on the
  -- published sheet and the build did not produce them. They were a question, and this is the
  -- answer. Both placeholder rows are listed in RETIRED in 07 so the guard lets them go.
  --   Housebeat   -- a real project and the more urgent of the two: a 14-domain legal plan,
  --                  53 ECs at w/c 08-31, and 18 people tasking across four live pipelines
  --                  that were mapped nowhere. ⚠ Its ramp ENDS at 08-31, so it has demand in
  --                  the comparison week and NONE at peak -- every row will band GREY on "no
  --                  demand at peak". That is the right answer and it is the useful question
  --                  to put in front of Delivery: is another ramp coming, or is this over?
  --   Black Lodge -- has forward demand (20 ECs at 08-31 rising to 29, out to 10-12) but its
  --                  plan is PROJECT_LEVEL ONLY: the workbook's two domain rows are literally
  --                  labelled 'Domain_1'/'Domain_2' and sit at zero every week. Left alone it
  --                  would produce only all-zero domain rows, get dropped, and trip the FATAL
  --                  plan-lost check. 02_honeybee_plan.sql synthesises it a single
  --                  project-level pseudo-domain instead -- see step 2c there.
  ('LGL_Housebeat_Task_Review_Small',    'Housebeat',            TRUE),
  ('Black Lodge',                        'Black Lodge',          TRUE),
  -- ⭐ 2026-09-21, GUARDIAN ([Google] Care Plan Rubrics, Healthcare pod) GOES ON THE TRACKER (Matt).
  -- Intake recz8jKSl0cYfJ9kz (09-16) is filed ACTIVE_INACTIVE='Inactive' with PROJECT_TYPE
  -- 'Production', so tier 2 below would have admitted it as auto-unscored. It is live: pipeline
  -- HC_Guardian_Prod_V4_qnYAB had 30 submitters in 09-14..09-20 against a plan of 8. The intake
  -- record itself only reached RAMP_PLAN_INTAKE_LIVE on the 09-21 13:03Z pull, which is why no
  -- manifest row, no mirror rows and no crosswalk row existed before today. Plan takes the
  -- Black Lodge pseudo-domain path (02 step 2e): one pipeline cannot split four MD specialties.
  ('Guardian',                           'Guardian',             TRUE),
  -- ⭐⭐ 2026-09-27, Matt. THE HARBORLIGHT 09-14 BUG AGAIN, ON GUARDIAN. Jon Kovar filed a second intake
  -- (recCtQkw09lWW8lqe, 09-24 15:29Z, 'Modify Existing Project', SO-306, filed Inactive) against the SAME
  -- workbook 1O-tX2j5..., with the pipeline name in the project field. The mirror labels a sheet with its
  -- MOST RECENT intake, so from the 09-25 nightly the sheet answered only to 'HC_Guardian_Prod_V4_qnYAB',
  -- tier 2 parked that as auto-unscored, and Guardian's 2e pseudo-domain row kept existing with NEED_WK
  -- NULL -- no fallback workbook, so nothing REGRESSED and CHK_LOST stayed quiet. Last good read: 09-24
  -- 09:15. The re-filed plan is 29 ECs at peak (7 per specialty), up from 11; DP unchanged at 57.5/wk.
  ('HC_Guardian_Prod_V4_qnYAB',          'Guardian',             TRUE),
  -- ⭐ 2026-09-21 (pm), AORAKI (Apple GUI screenshot content understanding) GOES ON THE TRACKER (Matt).
  -- The mirror labels its workbook (sheet 1scODvtp0t3RBZ...) with EXTERNAL_PROJECT_NAME 'TBD' -- the
  -- intake's project field was literally "TBD"; PROJECT_LINK and INTERNAL name both read
  -- 'Aoraki - Screenshot Content Understanding'. Intake recl3PcoxZtfuU9jZ (09-02) is Production but
  -- filed Inactive, so tier 2 parked it auto-unscored; hence a manual row. ⚠ 'TBD' is a fragile key:
  -- today it is the only mirror workbook carrying that label (the 08-26 Harborlight 'TBD' record was
  -- re-labelled by a later intake on the same sheet). If a second 'TBD' workbook ever lands, the
  -- reconciliation in 06 will show two sheets under Aoraki -- re-key on PROJECT_LINK then.
  -- ⚠ The Apple engagement also holds Althea / Agrimony / Angelica (clinical-review samples work) under
  -- the SAME platform engagement code 'Aoraki'. They are NOT this plan and are kept out of it (03 step 3l).
  ('TBD',                                'Aoraki',               TRUE),
  ('Arcee Biomedical Reasoning and Arcee STEM Reasoning', 'Autumn', TRUE),
  ('Expert Math SDS',                     'Rainier',              TRUE),
  ('PaperBench+',                         'PaperBench',           TRUE),
  ('Myrtle',                              'Myrtle',               FALSE),
  ('Ares',                               'Ares',                 TRUE),
  ('Asimov',                             'Asimov',               TRUE),
  ('Autumn',                             'Autumn',               TRUE),
  ('Beech',                              'Beech',                TRUE),
  ('Copperhead',                         'Copperhead',           TRUE),
  ('copperhead',                         'Copperhead',           TRUE),
  ('Geranium',                           'Geranium',             TRUE),
  ('Harborlight_Medical_Coding_V8_ZKYA3', 'Harborlight',         TRUE),
  ('Library Design Bench',               'Library Design Bench', TRUE),
  ('Mojave',                             'Mojave',               TRUE),
  -- ⭐ 2026-08-21, Matt: "Starfish and Olympus are now over and no longer have to be included
  -- in Project Status Roll-up or Project-Domain Detail." Their plans are still read (so the
  -- mirror reconciliation in 06 does not report them as unmapped) but they are NOT scored.
  -- They are also listed in RETIRED in 07_build_workbook.py, which is what lets the roster
  -- guard accept their rows disappearing instead of failing the build.
  -- ⭐⭐ 2026-09-08: STARFISH IS UN-RETIRED. The 8/21 call was wrong, or has been overtaken:
  -- it had 194 submitters in 08-31..09-06, its intake record still reads "Actively Tasking",
  -- and its ramp workbook was re-edited 09-04 with NEW demand -- 400 ECs at w/c 09-11 rising
  -- to 706 at project level by 09-25. Matt: bring it back, but GREY it pending Delivery
  -- confirming the re-filed ramp, so 194 real ECs are visible without a re-submitted plan
  -- driving a band. IN_TRACKER back to TRUE here; removed from RETIRED and added to
  -- GREY_KEEP in 07_build_workbook.py. Olympus stays retired (7 submitters, plan to 08-24).
  ('Olympus',                            'Olympus',              FALSE),
  ('Otter',                              'Otter',                TRUE),
  ('PaperBench',                         'PaperBench',           TRUE),
  ('Rainier',                            'Rainier',              TRUE),
  ('Riga',                               'Riga',                 TRUE),
  ('Scientific Agents',                  'Sequoia',              TRUE),
  ('Sentinel Ultra',                     'Sentinel Ultra',       TRUE),
  ('Terminal-Bench Science+',            'Starfish',             TRUE),   -- un-retired 9/08, see above
  ('Suite Life',                         'Suite Life',           TRUE),
  -- ⭐ 2026-09-23, Matt: Starfish and TBench Science "are the same thing". The TBench Science
  -- workbook (1zAsMC7F..., plan ended w/c 08-10) now maps onto the Starfish codename, so latest-
  -- per-codename picks the live Terminal-Bench Science+ workbook and the old plan stops showing as
  -- a second, expired project. Displayed as 'Starfish / TBench Science' (DISPLAY_NAME in 07).
  ('TBench Science',                     'Starfish',             TRUE),
  ('Terminus-3',                         'Terminus 3.0',         TRUE),
  -- ⭐⭐ 2026-09-14. SAME WORKBOOK, NEW LABEL. Intake record 09-09 re-filed sheet
  -- 1vA7P-2N... under external name 'Terminus-3-Prod' (internal 'Terminus'), and the mirror
  -- labels a sheet with its MOST RECENT record -- so 'Terminus-3' stopped appearing the
  -- moment the live-Airtable manifest surfaced that record, and CHK_LOST went FATAL on a
  -- project whose plan had not changed at all (150 rows, 07-27..09-28, modified 09-11).
  -- Keep BOTH spellings: the old one is still correct for any earlier-labelled read.
  -- ⚠ This is the standing "identify a plan by INTERNAL_PROJECT_PIPELINE_NAME, never the
  -- label" rule biting from a new direction -- the label changed without the plan changing.
  -- STRATEGY.RAMP_PLAN_INTAKE_LIVE.PROJECT_LINK now carries Airtable's own linked-project
  -- record ('Terminus 3.0'), which is a far better key than either name. Worth moving this
  -- whole table onto it rather than curating string spellings by hand.
  ('Terminus-3-Prod',                    'Terminus 3.0',         TRUE),
  -- ⭐ 2026-10-18, Matt: "let's make the terminus is mapped to Terminus V3". Same workbook (1vA7P-2N...) a
  -- THIRD label: the 10/16 ♠️ intake (rec8N3R4...) heads it as bare 'Terminus' (the post-switch EXT is the
  -- codename), so tier 2 minted a new GREY 'Terminus' project and Terminus 3.0 was carried forward blank.
  -- ⚠ Airtable also gives the Tbench Edition 2 record (Terminus V2) the codename 'Terminus'. Today it is
  -- labelled 'Terminus 2nd Edition', but a post-switch edit to it would land here -- check the sheet id.
  ('Terminus',                           'Terminus 3.0',         TRUE),
  ('MedPair',                            'MedPair',              FALSE),
  ('VEG',                                'VEG',                  FALSE),
  ('BrowseComp',                         'Roraima',              FALSE),
  -- ⭐⭐ 2026-09-11, RUDDER GOES ON THE TRACKER. Matt: "We need to refresh the Project status
  -- tracker to include Rudder ... can you confirm why Rudder is not showing up".
  -- It was not showing up for TWO independent reasons, and both had to be fixed:
  --   1. THE PLAN WAS SIX WEEKS DEAD. The only Rudder workbook the mirror had was
  --      'Rudder Ramp Plan 5-1' (sheet 1q4JP2_...), external name 'Preference Labeling',
  --      weeks 05-04..06-15. It expired on 06-15, which is why it was set IN_TRACKER=FALSE.
  --   2. THE NEW PLAN NEVER REACHED SNOWFLAKE. Delivery filed a fresh intake on 09-10 19:12
  --      (external name 'Rudder', internal 'Rudder Comparison Preference', workbook
  --      19X_1YBP..., Actively Tasking) -- but the Fivetran INTAKE_FORMS mirror stalled after
  --      09-05, so the nightly manifest never listed it and RAMP_PLANS_LONG_MIRROR had no
  --      rows for it. Fixed upstream with STRATEGY.RAMP_PLAN_MANIFEST_SEED; see
  --      ~/Documents/ramp-plan-export-job/snowflake_ramp_plans.sql.
  -- ⚠ THE NEW PLAN IS PROJECT-LEVEL ONLY and FORTNIGHTLY: one Project_Level series, no domain
  -- rows at all, on a 14-day step (w/c 08-31, 09-14, 09-28 ...). So it takes the Black Lodge
  -- path -- one synthesised pseudo-domain in 02 step 2d -- and there is deliberately NO plan
  -- row for w/c 09-07. 46 ECs / 550 DP at w/c 08-31, rising to 138 ECs / 1,650 DP from 09-14.
  -- BOTH external names stay mapped and BOTH stay IN_TRACKER, the Geranium precedent: the old
  -- workbook is superseded but still in the mirror, and dropping its row would make 06 report
  -- it as an unmapped name. Latest-per-codename is decided on SHEET_MODIFIED_TIME (09-10 for
  -- the new workbook vs 08-10 for the old), so the live plan wins on its own.
  -- ⭐ 2026-10-02, Matt: Galileo (Google Medical SxS Phase 4, O62) has NO Airtable intake -- it is
  -- ingested as an exception via MANUAL_INTAKE in ramp-plan-export-job/main.py. Curated here so
  -- CHK_LOST protects it; the exception lapses on its own once a real intake points at the sheet.
  ('Galileo',                            'Galileo',              TRUE),
  ('Rudder',                             'Rudder',               TRUE),
  ('Preference Labeling',                'Rudder',               TRUE),
  -- ⭐ 2026-10-09: Shasta was auto-admitted (tier 2) off its intake_forms record (Production + Active).
  -- Its post-switch ♠️ intake files it Calibration / Marketplace-Inactive and now heads the label, so
  -- tier 2 would have quietly unscored it. The new table reads Inactive for most live projects --
  -- any auto-admitted project that gets a post-switch intake needs a manual row like this one.
  ('Shasta',                             'Shasta',               TRUE),
  -- ⭐ 2026-10-12, Matt: Lupine's codename is now LULLABY. The extension plan (LXNX O07, "Ramp Plan - Lupine
  -- extension 1250", sheet 1iwWJbDq…, Legal 84 -> 334 ECs w/c 10/13..11/10) came through the ♠️ intake under
  -- the codename 'Lullaby', filed Inactive, so tier 3 parked it as its own unscored project while Lupine
  -- fell back to its 9/14 workbook (ended 9/21). Internal key stays 'Lupine' (pipelines, rules, scope and
  -- commentary key on it -- the Starfish precedent); 07 DISPLAY_NAME shows it as Lullaby. Both labels
  -- curated so CHK_LOST protects it; the post-switch rule in 0a then picks the 10/08 Lullaby workbook.
  -- ⭐⭐ 2026-10-20, Matt: REVERSED -- Lupine and Lullaby are TWO PROJECTS, not a rename. The platform has
  -- them as separate projects (Lupine = LXNX O08, qzYAD pipelines, last submission 10/10; Lullaby = LXNX
  -- O07, 4DYAT pipelines, live). Each keys on its own codename now; 03 step 3y moves the pipelines.
  -- Lupine's only workbook (1Wvyry5W…) ended w/c 9/21, so it scores EXPIRED (grey) until a new plan lands.
  ('Lupine',                             'Lupine',               TRUE),
  ('Lullaby',                            'Lullaby',              TRUE),
  -- ⭐ 2026-10-18, Matt: "separate them by project ... do this for other newly-ingested ramp plans too".
  -- Every intake below came through the ♠️ table 10/08..10/15, filed Marketplace-Inactive, so tier 3 parked
  -- it read-but-unscored and #daas-supply's week of new plans never reached the tracker. Each Abridge
  -- sub-project is its OWN row now, not Harborlight domains; pipelines move with them in 03 step 3x.
  -- '/' is illegal in a sheet title (staffing-plan tabs key on the codename), hence 'Abridge Hem-Onc'.
  -- Left unscored on purpose: Lydian (plan ended 10/12) and Salvia (ended 9/28) -- nothing to score.
  ('[Abridge] Nursing CDS Clinical Quality',     'Abridge Nursing CDS',  TRUE),
  ('[Abridge] Beacon V17 CDS + Retrieval',       'Abridge Beacon V17',   TRUE),
  ('[Abridge] Beacon V18 Retrieval',             'Abridge Beacon V18',   TRUE),
  ('[Abridge] Hema/Onc AI Generated Rules',      'Abridge Hem-Onc',      TRUE),
  ('[Abridge] Note Comparison - GP V36 - HPI',   'Abridge GP V36',       TRUE),
  ('[NVIDIA] MedicalReasoning Dataset (DaaS POV)', 'NVIDIA MedReasoning', TRUE),
  -- ⭐ 2026-10-22, Matt: "we need to include this project". On 10/19 Delivery swapped the intake's workbook for
  -- "NVIDIA MedReasoning Ramp Plan - 500 plan" (1sZFBOIv…) and the Airtable project link now gives the codename
  -- 'Node', so from 10/20 the mirror labels it 'Node', filed Inactive -> tier 2 parked it auto-unscored and the
  -- old label had no workbook left. Same intake record (recb3z7ym6eODuiur). The new plan is Project_Level only:
  -- 02 step 2g synthesises its one row.
  ('Node',                                       'NVIDIA MedReasoning',  TRUE),
  -- Same day, same disease (Matt: add every dashboard project with a submitted plan). Each intake's Airtable
  -- link now gives a different codename, so the mirror label moved and tier 2 parked it auto-unscored:
  --   Shasta    sheet 1-7E2A… now labelled 'SSI Research' (intake recKkOhW…), Machine Learning 12 -> 75 @ 11/02
  --   Hark VQA  sheet 1N89g9lO… now labelled 'Arrakis' (recUxqzu…), Generalist 40 -> 200 @ 11/09
  --   Kora      NEW: KORA Bench [OBG] (recliUgY…, 10/20), Generalist 12 w/c 10/19-11/02, no platform pipeline yet
  ('SSI Research',                               'Shasta',               TRUE),
  ('Arrakis',                                    'Hark VQA',             TRUE),
  ('[(Internal) Snorkel DaaS] KORA Bench [OBG]', 'Kora',                 TRUE),
  ('[Hark] - O04 - BDD - Video VQA',             'Hark VQA',             TRUE),
  ('[Zencastr] - O01 - BDD - Audio Transcription and Labeling', 'Zencastr Audio', TRUE),
  ('Rhea - Radiology Annotations',               'Rhea',                 TRUE),
  ('[(Internal) Snorkel DaaS] LOCUS [OBG]',      'Locus',                TRUE),
  -- ⭐ 2026-10-29, Matt: add every live plan that had no row. All filed Inactive in the ♠️ table, so tier 2
  -- parked them unscored. Viper's intake points at 1S7oxX (5 Veterinarians w/c 10/13-12/08; its 1j-G_ workbook
  -- left the mirror). TML Video-MME-v2 is the TML O05 plan -- its OWN plan, not a copy of Hark's (Matt 11/05); workbook pinned 11/09.
  ('Viper',                                      'Viper',                TRUE),
  ('HC SDS',                                     'HC SDS',               TRUE),
  ('[TML] Video-MME-v2 (DaaS POV)',              'Telemanus',            TRUE),
  -- 2026-11-02 (Matt): new Google mechanical-engineering samples project; workbook pinned in MS_RAMP_SHEET_LABEL.
  -- The intake's own name is mapped too so it is never parked as a second, auto-unscored project.
  ('Terminal Engineering (Google)',              'Terminal Engineering (Google)', TRUE),
  ('[Snorkel AI] Terminal Bench',                'Terminal Engineering (Google)', TRUE),
  -- 2026-11-16 (Matt, Robert Kapaku DM 11/13): the Airtable codenames these intakes now carry. The tracker already
  -- reads their workbooks via MS_RAMP_SHEET_LABEL pins, so no mirror sheet carries these labels and the rows are
  -- inert here. They exist so DAAS_RAMP_PLANS_AS_OF (Active Projects dash), which maps on the Airtable group name,
  -- lands each plan on the tracker project instead of an unscored duplicate.
  ('Zipper',                                     'Zencastr Audio',       TRUE),
  ('Telemanus',                                  'Telemanus',            TRUE),
  ('Kiwifruit',                                  'Kora',                 TRUE),
  -- 2026-11-16 (Matt): Atlantic = Agents' Last Exam [OBG] follow-on (workbook 1vP4ywlx, intake recEX9YXk6sz3b7Br).
  -- ⭐ 2026-11-18 pm (Matt, after talking with Robert): it is ASIMOV, not its own project. The Airtable label stays
  -- 'Atlantic', so this row now maps it to Asimov; the post-switch rule (step 0a) then drops Asimov's old 177FGaD2.
  ('Atlantic',                                   'Asimov',               TRUE),
  -- ⭐ 2026-11-18 (Matt, Robert Kapaku DM 11/18, DAP-446): platform-pushed plans arrive named by their LINKED Airtable
  -- project. All filed Inactive, so tier 2 had parked four of them auto-unscored. Codename rule (Matt): the intake's
  -- codename, else 'Project Codename' on the workbook's Project Overview tab, else the plan name.
  --   OSWorld 2.0 Pilot = Copperhead (workbook 1TSFHEm, Rebecca Hanson 11/18: extension through 1/17/2027).
  --   xAI O12 Memory = Stingray (workbook 1ZezZf69 Project Overview says so). Mistral Chip Design = Cheetah.
  --   Whole Company Simulations: no codename anywhere, so the plan name. Nile = NVIDIA pre-sales (Reem Khattab,
  --   #daas-supply 11/17); its plan was pushed from the platform with no workbook, so the row is inert here.
  ('[Meta] - O33 - SDS - OSWorld 2.0 (OBG) - Pilot', 'Copperhead',     TRUE),
  ('[SpaceXAI (xAI)] - O12 - DO01 - Memory',     'Stingray',             TRUE),
  ('[Mistral AI] SDS SRW Chip Design (DaaS POV)', 'Cheetah',             TRUE),
  -- Codename drops the '[(Internal) Snorkel DaaS]' prefix: '[' is illegal in an Excel tab name and 17 died on it 11/18.
  ('[(Internal) Snorkel DaaS] Whole Company Simulations', 'Whole Company Simulations', TRUE),
  ('Nile',                                       'Nile',                 TRUE),
  -- Inert here, for DAAS_RAMP_PLANS_AS_OF only: plans whose Ramp Plans Raw V2 rows point at the WRONG Airtable project.
  -- Telemanus intake recyrcFQ3 rows sit on the closed '[TML] - O05' record; NVIDIA intake recb3z7y rows sit on the old
  -- OpenAI Orbital record. Orbital here = Node = NVIDIA MedReasoning.
  -- ⭐ 2026-11-18 pm (Matt, after talking with Robert): TML's codename is now 'Telemanus' (was 'TML Video-MME-v2'),
  -- and Agents' Last Exam [OBG] is Asimov (was Atlantic).
  ('[TML] - O05 - BDD - Video Annotation',       'Telemanus',            TRUE),
  ('[(Internal) Snorkel DaaS] Agents'' Last Exam [OBG]', 'Asimov',       TRUE),
  ('[OpenAI] Short Form MedReasoning (DaaS POV)', 'NVIDIA MedReasoning', TRUE),
  ('Orbital',                                    'NVIDIA MedReasoning',  TRUE),
  ('HC_Orbital_Pilot',                           'NVIDIA MedReasoning',  TRUE),
  ('Eagle',                            'Eagle',                FALSE),
  ('Orbital/Organa',                     'Orbital/Organa',       FALSE),
  ('Helicon - Preference Labeling Spec', 'Helicon',              FALSE),
  ('Terminus 2nd Edition',               'Terminus V2',          FALSE)
  AS t(EXT, CODENAME, IN_TRACKER)
),
-- Latest intake record per external name, from the LIVE Airtable snapshot. Intake is used rather
-- than the parsed mirror on purpose: a workbook whose dates fail to parse has NO rows in
-- RAMP_PLANS_LONG_V (Hazy, 174 rows all with a NULL week), so deriving from the mirror would miss
-- exactly the projects most in need of being surfaced.
intake AS (
  SELECT TRIM(EXTERNAL_PROJECT_NAME)          AS EXT,
         TRIM(INTERNAL_PROJECT_PIPELINE_NAME) AS INT_NAME,
         TRIM(PROJECT_LINK)                   AS PROJ_LINK,
         UPPER(TRIM(COALESCE(PROJECT_TYPE, '')))    AS PTYPE,
         UPPER(TRIM(COALESCE(ACTIVE_INACTIVE, ''))) AS PSTATE
  FROM RAMP_PLAN_INTAKE_LIVE
  WHERE NULLIF(TRIM(EXTERNAL_PROJECT_NAME), '') IS NOT NULL
    AND NULLIF(TRIM(RAMP_PLAN_URL), '') IS NOT NULL
  QUALIFY ROW_NUMBER() OVER (PARTITION BY LOWER(TRIM(EXTERNAL_PROJECT_NAME))
                             ORDER BY INTAKE_CREATED_AT DESC) = 1
),
-- One row per codename we already know, with whether it is scored. An alias inherits this rather
-- than inventing a value: a new workbook for Geranium must be scored because Geranium is.
known AS (
  SELECT CODENAME, MAX(IN_TRACKER) AS IN_TRACKER FROM manual GROUP BY CODENAME
),
-- Pipeline name -> codename, for aliases whose internal name is a PLATFORM project rather than a
-- codename ('Geranium - Production', 'CDG_PaperBench_Prod_ivYAH'). Names mapping to more than one
-- codename are excluded by the n = 1 test below -- ambiguity is refused, never resolved by MIN().
px AS (
  SELECT LOWER(TRIM(NAME)) AS NM, MIN(CODENAME) AS CODENAME, COUNT(DISTINCT CODENAME) AS N
  FROM MS_PROJ_XWALK GROUP BY 1
),
cand AS (
  SELECT i.EXT, i.PTYPE, i.PSTATE,
         -- TIER 1, in precedence order. PROJECT_LINK first: it is Airtable's own linked-project
         -- record, so it is a real key rather than a string someone typed, and the Terminus-3 /
         -- Terminus-3-Prod relabelling is the standing argument for preferring it.
         -- ⚠ ke (EXT vs an existing codename) is LAST but load-bearing. Without it the first run
         -- of this produced a SECOND row for codename 'Terminus 3.0' -- external name
         -- 'Terminus 3.0', tier 3, IN_TRACKER=FALSE -- sitting next to the two scored manual rows
         -- for the same project. A workbook labelled with the codename itself would then have
         -- been read and NOT scored, and if latest-per-codename picked it, Terminus would have
         -- lost its plan. An external name that IS a known codename is an alias for it, and must
         -- inherit its IN_TRACKER, never mint a duplicate.
         COALESCE(kl.CODENAME, ki.CODENAME, IFF(px.N = 1, px.CODENAME, NULL), ke.CODENAME)
           AS ALIAS_CODENAME,
         COALESCE(kl.IN_TRACKER, ki.IN_TRACKER, IFF(px.N = 1, pxk.IN_TRACKER, NULL),
                  ke.IN_TRACKER) AS ALIAS_IN_TRACKER
  FROM intake i
  LEFT JOIN known kl ON LOWER(kl.CODENAME) = LOWER(i.PROJ_LINK)
  LEFT JOIN known ki ON LOWER(ki.CODENAME) = LOWER(i.INT_NAME)
  LEFT JOIN px       ON px.NM              = LOWER(i.INT_NAME)
  LEFT JOIN known pxk ON pxk.CODENAME      = px.CODENAME
  LEFT JOIN known ke ON LOWER(ke.CODENAME) = LOWER(i.EXT)
  WHERE NOT EXISTS (SELECT 1 FROM manual m WHERE LOWER(TRIM(m.EXT)) = LOWER(i.EXT))
)
SELECT EXT, CODENAME, IN_TRACKER, 'manual' AS SOURCE FROM manual
UNION ALL
SELECT
    c.EXT,
    COALESCE(c.ALIAS_CODENAME, c.EXT) AS CODENAME,
    CASE
      -- tier 1: an alias is scored exactly as the project it belongs to already is
      -- ⭐ 2026-09-27: ...but only when there IS a known setting to inherit. SHASTA: auto-admitted by
      -- tier 2 on 9/23 (no manual row). The moment 03 step 3p crosswalked its pipeline, px matched the
      -- intake's internal name 'EK_Shasta_Prod_WlYAL' -> alias 'Shasta', whose IN_TRACKER comes from
      -- `known` (MANUAL rows only) = NULL, and COALESCE(NULL, FALSE) UNSCORED it: the project vanished
      -- from the build and 07 carried last publish's row forward. So crosswalking ANY auto-admitted
      -- project silently de-scored it. An alias with nothing to inherit now falls through to tier 2.
      WHEN c.ALIAS_CODENAME IS NOT NULL AND c.ALIAS_IN_TRACKER IS NOT NULL THEN c.ALIAS_IN_TRACKER
      -- tier 2: a genuinely new project, filed as Production and Active, is scored. This is the
      -- Hazy case -- it sat as 'Samples' on 09-11 and 09-13 and flipped to 'Production' on 09-15,
      -- and PROJECT_TYPE is the field that tells us which, so the promotion is automatic.
      WHEN c.PTYPE = 'PRODUCTION' AND c.PSTATE = 'ACTIVE' THEN TRUE
      -- tier 3: samples / calibration / inactive. Read, mapped, deliberately NOT scored -- the
      -- same treatment the 13 hand-written IN_TRACKER=FALSE rows above get.
      ELSE FALSE
    END AS IN_TRACKER,
    CASE WHEN c.ALIAS_CODENAME IS NOT NULL AND c.ALIAS_IN_TRACKER IS NOT NULL THEN 'auto-alias'
         WHEN c.PTYPE = 'PRODUCTION' AND c.PSTATE = 'ACTIVE' THEN 'auto-new-production'
         ELSE 'auto-unscored' END AS SOURCE
FROM cand c;

-- ⭐ 2026-11-24: platform-only plans (MS_PLATFORM_PLANS) never pass through the intake pull above, so they get
-- their crosswalk row here. A name that is already an EXT keeps its row. A name that equals a known codename is an
-- alias for it. Anything else is a new project, scored, under its own name minus any '[...]' prefix ('[' is
-- illegal in an Excel tab name -- 17 died on it 11/18). MS_RAMP_XW_AUTO below reports it, like any auto-admission.
INSERT INTO MS_RAMP_XW (EXT, CODENAME, IN_TRACKER, SOURCE)
WITH pn AS (SELECT DISTINCT EXTERNAL_PROJECT_NAME AS EXT FROM MS_PLATFORM_PLANS),
codes AS (SELECT CODENAME, BOOLOR_AGG(IN_TRACKER) AS IN_TRACKER FROM MS_RAMP_XW GROUP BY 1)
SELECT pn.EXT,
       COALESCE(c.CODENAME, TRIM(REGEXP_REPLACE(pn.EXT, '^\\[[^\\]]*\\]\\s*', ''))),
       COALESCE(c.IN_TRACKER, TRUE),
       'auto-platform'
FROM pn
LEFT JOIN codes c ON LOWER(c.CODENAME) = LOWER(pn.EXT)
WHERE NOT EXISTS (SELECT 1 FROM MS_RAMP_XW x WHERE LOWER(TRIM(x.EXT)) = LOWER(TRIM(pn.EXT)));

-- ⚠ A CROSSWALK ROW IS NOT ENOUGH TO SCORE A PROJECT. It gets the plan in; actives and DPs still
-- need MS_PROJ_XWALK pipelines and MS_DOMAIN_RULES entries. Without those an auto-admitted project
-- shows plan against zero actives and bands a fake RED, which is why the report below exists and
-- why a newly auto-admitted project should be GREY'd in 07 until someone classifies it.
CREATE OR REPLACE TABLE MS_RAMP_XW_AUTO
  COMMENT = 'Rows MS_RAMP_XW admitted automatically this run, with whether the project is also wired for actives/DP. Printed by 06 so an auto-admission is never silent.'
AS
SELECT x.EXT, x.CODENAME, x.IN_TRACKER, x.SOURCE,
       EXISTS (SELECT 1 FROM MS_PROJ_XWALK p WHERE p.CODENAME = x.CODENAME) AS HAS_PIPELINES,
       EXISTS (SELECT 1 FROM MS_DOMAIN_RULES r WHERE r.CODENAME = x.CODENAME) AS HAS_RULES
FROM MS_RAMP_XW x
WHERE x.SOURCE <> 'manual';

-- ⭐ THE OTHER HALF OF THE HAZY FAILURE. The export job reported "Hazy: OK tab=Ramp_Plan_Long
-- rows=174" and contributed ZERO usable rows, because the workbook writes its week as '14-Sep'
-- with no year and the parser cannot convert it -- so every row lands with a NULL WEEK_START_DATE
-- and RAMP_PLANS_LONG_V filters them out. "OK" plus nothing downstream is the worst shape a status
-- can have, so it is now a named check instead of something you find by hand.
CREATE OR REPLACE TABLE MS_RAMP_PARSE_HOLES
  COMMENT = 'Workbooks the export job read successfully whose rows are unusable -- loaded into RAMP_PLANS_LONG_MIRROR but dropped by the NULL-week filter in RAMP_PLANS_LONG_V.'
AS
SELECT EXTERNAL_PROJECT_NAME, INTERNAL_PROJECT_PIPELINE_NAME, RAMP_TAB,
       COUNT(*) AS ROWS_LOADED,
       COUNT(WEEK_START_DATE) AS ROWS_WITH_A_WEEK,
       MIN(WEEK_START_RAW) AS SAMPLE_RAW_WEEK,
       MAX(TO_CHAR(SHEET_MODIFIED_TIME)) AS SHEET_MODIFIED
FROM RAMP_PLANS_LONG_MIRROR
GROUP BY 1, 2, 3
HAVING COUNT(WEEK_START_DATE) = 0 AND COUNT(*) > 0;

-- ---------------------------------------------------------------------------- step 1b
-- Plan-domain name -> MS_DOMAIN_RULES vocabulary. Both directions matter: the rules
-- vocabulary is what the actives/DP chains resolve to, the plan name is what the ramp
-- workbook is keyed on. Getting this wrong silently zeroes "need at peak" and drops the
-- row to GREY -- shipped exactly that bug on 8/12 for Rainier and Harborlight.
CREATE OR REPLACE TABLE MS_PLAN_DOMAIN_RENAME (CODENAME STRING, PLAN_NAME STRING, RULES_NAME STRING)
  COMMENT = 'Plan-domain name as written in the ramp workbook -> the name MS_DOMAIN_RULES resolves to.'
AS
SELECT * FROM VALUES
  ('Rainier',     'Math',         'Mathematics'),
  ('Harborlight', 'Coding (CPT)', 'Medical Coding (CPT)'),
  -- ⭐ 2026-09-08: the re-filed Harborlight workbook renamed its coding row from
  -- 'Coding (CPT)' to 'Medical Coders'. Both spellings are kept -- the old one so a
  -- superseded workbook still resolves if it ever wins latest-per-codename, the new one
  -- because it is what the live plan says. Both land on the SAME rules vocabulary name,
  -- 'Medical Coding (CPT)', which is what the existing D_PIPELINE rules already emit.
  -- 'Pulmonologists' needs no rename row: it is a brand-new domain and the rules added in
  -- 03_xwalk_and_rules.sql step 3c emit that exact string.
  ('Harborlight', 'Medical Coders', 'Medical Coding (CPT)'),
  -- ⭐ 2026-09-14: the 09-12 intake added a THIRD Harborlight domain, and the workbook
  -- writes it as a 77-character sentence. Shortened for display; the rules added in
  -- 03_xwalk_and_rules.sql step 3h emit 'Nurse Practitioner' to meet it.
  -- ⚠ Match the spelling EXACTLY as the workbook writes it, including the lower-case
  -- 'with' and the '/' in 'Inpatient/discharge'. An unmatched PLAN_NAME does not error --
  -- it silently leaves the long label in place, which then matches no rule and greys the
  -- row on "no demand at peak". That is the 8/12 Rainier bug in the note above.
  ('Harborlight',
   'Nurse Practitioner (ideally Hospitalists with Inpatient/discharge experience)',
   'Nurse Practitioner')
  AS t(CODENAME, PLAN_NAME, RULES_NAME);

-- ---------------------------------------------------------------------------- step 1b9
-- ⭐⭐ WHICH WORKBOOK EACH PROJECT'S PLAN CAME FROM, AND WHETHER THAT CHANGED (2026-09-14).
--
-- THE FAILURE THIS EXISTS TO CATCH. On 2026-09-14 the 06:16 nightly build published
-- Harborlight correctly off sheet 1TIu-RYN... (modified 09-13). At 08:55 a live Airtable
-- intake pull surfaced a SECOND intake record filed against that same workbook on 09-13,
-- the mirror re-labelled the sheet to the new record's name, MS_RAMP_XW no longer matched
-- it, and the 09:43 by-hand run fell back to the AUGUST V8 workbook -- publishing 25 planned
-- / 650 DP off a plan that ended 09-14, over the top of the correct build.
--
-- ⚠ NOTHING COULD SEE IT. CHK_LOST only fires when a project yields NO plan rows and this one
-- yielded three; the unmapped-mirror-name warning printed the new label next to two genuinely
-- irrelevant plans; the actives cliff stayed quiet because the ECs never moved -- the PLAN
-- moved underneath them. A stale fallback mapping is what turns a fatal error into a silent
-- wrong answer, and every project with an old workbook still in MS_RAMP_XW has one.
--
-- The cheap, total test is not "is the name mapped" but "DID THE WINNING WORKBOOK CHANGE".
-- Harborlight moved from a 09-13 sheet to an 08-26 sheet. That direction -- winning a workbook
-- OLDER than the one used last run -- is essentially never a real re-file, and it is exactly
-- what both this and the Terminus-3-Prod break did.
--
-- ⚠ Derived from the mirror directly, NOT from MS_PLAN_LONG_T7: that view is forward DOMAIN
-- rows only, so it drops project-level-only (Rudder) and expired plans -- the 9/11 lesson --
-- and those are projects whose source we most want to watch.
CREATE OR REPLACE TABLE MS_PLAN_SOURCE
  COMMENT = 'The ramp workbook that WON latest-per-codename this run, for every tracked project. Compared against MS_PLAN_SOURCE_LOG to detect a project silently switching workbooks.'
AS
SELECT x.CODENAME                       AS CODENAME,
       TRIM(v.EXTERNAL_PROJECT_NAME)    AS EXT,
       v.SHEET_ID                       AS SHEET_ID,
       MAX(v.SHEET_MODIFIED_TIME)       AS SHEET_MODIFIED_TIME,
       COUNT(*)                         AS PLAN_ROWS
FROM MS_RAMP_PLANS_V v
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
WHERE x.IN_TRACKER
GROUP BY 1, 2, 3
-- Same deterministic rule as the peak-week selection: never leave a tie to be broken
-- arbitrarily, or this check reports a "change" every other run on a project with two
-- workbooks sharing a modified time.
QUALIFY ROW_NUMBER() OVER (PARTITION BY CODENAME
                           ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC, v.SHEET_ID ASC) = 1;

-- Append-only, and deliberately NOT rebuilt: this is the only memory of what the previous run
-- read. IF NOT EXISTS so neither path ever truncates it.
CREATE TABLE IF NOT EXISTS MS_PLAN_SOURCE_LOG (
  OBSERVED_AT          TIMESTAMP_NTZ,
  CODENAME             STRING,
  EXT                  STRING,
  SHEET_ID             STRING,
  SHEET_MODIFIED_TIME  TIMESTAMP_TZ,
  PLAN_ROWS            NUMBER
) COMMENT = 'One row per tracked project per refresh: which ramp workbook its plan came from. Written by both the by-hand refresh and the 05:15 DAG.';

-- ⚠ The diff MUST be computed BEFORE this run is inserted, or every run compares against
-- itself and the check can never fire.
--
-- ⚠⚠ EVERY TRACKED PROJECT GETS A ROW, INCLUDING THE UNCHANGED ONES, AND THAT IS NOT
-- COSMETIC. The first cut of this emitted only the CHANGED projects, which is the natural
-- shape -- and it would have aborted the 06:15 build on its first night. A Snowflake
-- `COPY INTO ... SINGLE = TRUE` over an empty result unloads **0 rows and 0 bytes and writes
-- NO FILE AT ALL** (verified: `plansrc.csv` was simply absent from the stage). `plansrc` is
-- listed in `main.py EXPECTED`, so a missing file is FATAL -- and "no project changed source"
-- is the NORMAL, HEALTHY state. An all-quiet guard that deletes its own output and kills the
-- build is worse than no guard.
-- ⚠ Any future fact added to EXPECTED must be able to emit at least one row, or it must not be
-- in EXPECTED. This is a property of the unload, not of the query that feeds it.
CREATE OR REPLACE TABLE MS_PLAN_SOURCE_STATUS
  COMMENT = 'Every tracked project, which ramp workbook its plan came from this run, and how that compares to the previous refresh. VERDICT: SAME | MOVED | REGRESSED | NEW. REGRESSED means the winner is OLDER than the previous run''s, which is almost always a broken mapping rather than a re-file. Always non-empty by design -- see the note in 01 step 1b9.'
AS
WITH prev AS (
  SELECT CODENAME, EXT, SHEET_ID, SHEET_MODIFIED_TIME, OBSERVED_AT
  FROM MS_PLAN_SOURCE_LOG
  QUALIFY ROW_NUMBER() OVER (PARTITION BY CODENAME ORDER BY OBSERVED_AT DESC) = 1
)
SELECT s.CODENAME,
       CASE WHEN p.CODENAME IS NULL              THEN 'NEW'
            WHEN s.SHEET_ID = p.SHEET_ID         THEN 'SAME'
            WHEN s.SHEET_MODIFIED_TIME < p.SHEET_MODIFIED_TIME THEN 'REGRESSED'
            ELSE 'MOVED' END   AS VERDICT,
       p.EXT                   AS PREV_EXT,
       s.EXT                   AS CUR_EXT,
       p.SHEET_ID              AS PREV_SHEET_ID,
       s.SHEET_ID              AS CUR_SHEET_ID,
       p.SHEET_MODIFIED_TIME   AS PREV_MOD,
       s.SHEET_MODIFIED_TIME   AS CUR_MOD,
       p.OBSERVED_AT           AS PREV_SEEN
FROM MS_PLAN_SOURCE s
LEFT JOIN prev p ON p.CODENAME = s.CODENAME;

INSERT INTO MS_PLAN_SOURCE_LOG (OBSERVED_AT, CODENAME, EXT, SHEET_ID, SHEET_MODIFIED_TIME, PLAN_ROWS)
SELECT CURRENT_TIMESTAMP()::TIMESTAMP_NTZ, CODENAME, EXT, SHEET_ID, SHEET_MODIFIED_TIME, PLAN_ROWS
FROM MS_PLAN_SOURCE;

-- ---------------------------------------------------------------------------- step 1c
-- Latest workbook per project, and that workbook's forward week series.
CREATE OR REPLACE TABLE MS_PLAN_LONG_T7
  COMMENT = 'Latest ramp workbook per tracker project, domain rows only, weeks from the comparison week $CMP_WK (w/c 2026-08-31) onward. Feeds need-this-week; need-at-peak floors on $PEAK_FLR.'
AS
WITH latest AS (
  SELECT v.EXTERNAL_PROJECT_NAME, v.SHEET_ID,
         ROW_NUMBER() OVER (PARTITION BY x.CODENAME
                            ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC) AS RN
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  GROUP BY v.EXTERNAL_PROJECT_NAME, v.SHEET_ID, x.CODENAME
),
cur AS (   -- each project's own comparison week ($CMP_WK), honouring its alignment
  SELECT x.CODENAME, MIN(v.WEEK_START_DATE) AS CUR_WK
  FROM MS_RAMP_PLANS_V v
  JOIN latest l ON l.SHEET_ID = v.SHEET_ID AND l.RN = 1
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  -- This window IS the comparison week. It was the one thing the 8/17 migration left
  -- behind when it was still written as bare CURRENT_DATE() arithmetic: Terminus read
  -- Hardware = 0 for the week when the plan called for 5, because the sheet has 0 at
  -- w/c 8/10 and 5 at w/c 8/17. Now it is a single named anchor, $CMP_WK.
  WHERE v.WEEK_START_DATE BETWEEN $CMP_WK AND DATEADD('day', 6, $CMP_WK)
  GROUP BY x.CODENAME
),
-- ⭐⭐ 2026-08-21: THE ROW-INCLUSION FLOOR AND "THE COMPARISON WEEK" ARE TWO DIFFERENT THINGS,
-- and conflating them deleted Beech and Copperhead today. Both ramps were re-filed 8/19-8/20
-- and their latest workbook contains NO WEEK BEFORE 08-24 -- not even a Project_Level row. So
-- `cur` found nothing, the INNER JOIN on it dropped every row, MS_PLAN_LONG_T7 was empty for
-- both, and with it their peak: they fell out of the tracker with their commentary. (Careful
-- reading the mirror by hand here -- 'Beech' names TWO sheet_ids, and the older one does span
-- 08-17, so a query grouped on the name alone says the week is present when it is not.)
--
-- The fix is NOT to make CUR_WK fall back to 08-24: MS_PLAN_DOMAINS_T7 and MS_PLAN_DP_T7 filter
-- WEEK_START_DATE = CUR_WK, so that would report NEXT week's need as this week's -- a real
-- number in the wrong column, which is worse than a blank. Instead:
--   * CUR_WK stays strictly the comparison week, and is NULL when the plan does not cover it.
--     `= NULL` is never true, so need-this-week and the DP plan correctly yield nothing, and
--     MS_PLAN_PENDING_DOMAINS supplies the NEED_WK = NULL rows that keep the project visible.
--   * FIRST_WK is the floor for which rows we READ, so the peak still sees the 08-24+ demand
--     and these projects are still scored at peak -- which they should be, the demand is real.
startwk AS (   -- earliest week the latest workbook covers at or after the comparison week
  SELECT x.CODENAME, MIN(v.WEEK_START_DATE) AS FIRST_WK
  FROM MS_RAMP_PLANS_V v
  JOIN latest l ON l.SHEET_ID = v.SHEET_ID AND l.RN = 1
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  WHERE v.WEEK_START_DATE >= $CMP_WK
  GROUP BY x.CODENAME
)
SELECT
    x.CODENAME,
    x.IN_TRACKER,
    v.SHEET_ID,
    v.SHEET_MODIFIED_TIME,
    v.LEVEL                                    AS PLAN_DOMAIN,
    COALESCE(r.RULES_NAME, v.LEVEL)            AS RULES_DOMAIN,
    v.DIMENSION,
    v.WEEK_START_DATE,
    v.WEEK_ALIGNMENT,
    c.CUR_WK,
    v.QTY                                      AS QTY_RAW,
    GREATEST(v.QTY, 0)                         AS QTY,          -- Beech Coding is -25
    (v.QTY < 0)                                AS NEGATIVE_FLAG,
    v.SOURCE_ROW_COUNT
FROM MS_RAMP_PLANS_V v
JOIN latest l    ON l.SHEET_ID = v.SHEET_ID AND l.RN = 1
JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
-- ⭐ LEFT, not INNER, as of 2026-08-21. An INNER JOIN here means "a plan that does not cover the
-- comparison week does not exist", which silently deleted two live projects. CUR_WK is allowed
-- to be NULL; `startwk` is what decides which rows we read.
LEFT JOIN cur c  ON c.CODENAME = x.CODENAME
JOIN startwk s   ON s.CODENAME = x.CODENAME
LEFT JOIN MS_PLAN_DOMAIN_RENAME r
       ON r.CODENAME = x.CODENAME AND r.PLAN_NAME = v.LEVEL
WHERE v.LEVEL NOT ILIKE 'Project_Level'
  AND v.WEEK_START_DATE >= COALESCE(c.CUR_WK, s.FIRST_WK);

-- ---------------------------------------------------------------------------- step 1c2
-- ⭐ EXPIRED PLANS, NEW 2026-08-19. Moving $CMP_WK forward to w/c 8/17 exposed three tracked
-- projects whose LATEST ramp workbook has no week at or after it -- the plan simply ran out:
--   Ares (last week 08-12), Library Design Bench (08-14), TBench Science (08-10).
-- MS_PLAN_LONG_T7 joins on the comparison week, so they would produce no rows, drop off the
-- tracker entirely, and take Matt's commentary with them -- and 06_export_facts.py's FATAL
-- reconciliation check would abort the whole refresh before anything published. That check is
-- right to exist (it caught Rainier on 8/18) but "the crosswalk broke" and "Delivery's plan
-- expired" are different facts and must not share a failure mode.
-- So: keep the project, keep its domain rows, and carry NEED_WK = NULL -- never 0. A 0 prints
-- a fake full-headcount gap and can drive a RED off nothing; NULL reads blank on the tab and
-- band_for() greys the row for want of peak demand. The expiry is published as a table so the
-- workbook can say WHY rather than showing an unexplained grey.
CREATE OR REPLACE TABLE MS_PLAN_EXPIRED (CODENAME STRING, LAST_WK DATE, N_DOMAINS NUMBER)
  COMMENT = 'Tracked projects whose latest ramp workbook ends BEFORE the comparison week $CMP_WK. Kept on the tracker with a blank plan rather than dropped. Rebuild this every time $CMP_WK moves.'
AS
WITH latest AS (
  SELECT v.SHEET_ID, x.CODENAME,
         ROW_NUMBER() OVER (PARTITION BY x.CODENAME ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC) RN
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  WHERE x.IN_TRACKER
  GROUP BY v.SHEET_ID, x.CODENAME
)
SELECT l.CODENAME, MAX(v.WEEK_START_DATE) AS LAST_WK,
       COUNT(DISTINCT v.LEVEL)            AS N_DOMAINS
FROM MS_RAMP_PLANS_V v
JOIN latest l ON l.SHEET_ID = v.SHEET_ID AND l.RN = 1
WHERE v.LEVEL NOT ILIKE 'Project_Level'
GROUP BY l.CODENAME
HAVING MAX(v.WEEK_START_DATE) < $CMP_WK;

-- The expired projects' domain rows, read from the LAST week their plan actually covers.
-- The week is used ONLY to enumerate which domains exist; no quantity is carried forward.
CREATE OR REPLACE TABLE MS_PLAN_EXPIRED_DOMAINS (CODENAME STRING, RULES_DOMAIN STRING)
  COMMENT = 'Domain rows for projects in MS_PLAN_EXPIRED, taken from the last week of their plan. Quantities are deliberately NOT carried forward -- these feed NEED_WK = NULL rows.'
AS
WITH latest AS (
  SELECT v.SHEET_ID, x.CODENAME,
         ROW_NUMBER() OVER (PARTITION BY x.CODENAME ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC) RN
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  WHERE x.IN_TRACKER
  GROUP BY v.SHEET_ID, x.CODENAME
)
SELECT DISTINCT e.CODENAME, COALESCE(r.RULES_NAME, v.LEVEL) AS RULES_DOMAIN
FROM MS_PLAN_EXPIRED e
JOIN latest l ON l.CODENAME = e.CODENAME AND l.RN = 1
JOIN MS_RAMP_PLANS_V v ON v.SHEET_ID = l.SHEET_ID
                        AND v.WEEK_START_DATE = e.LAST_WK
                        AND v.DIMENSION = 'EC Headcount'
                        AND v.LEVEL NOT ILIKE 'Project_Level'
LEFT JOIN MS_PLAN_DOMAIN_RENAME r ON r.CODENAME = e.CODENAME AND r.PLAN_NAME = v.LEVEL;

-- ---------------------------------------------------------------------------- step 1c3
-- ⭐⭐ PENDING PLANS, NEW 2026-08-21. THE MIRROR IMAGE OF EXPIRY, AND IT ABORTED TODAY'S RUN.
-- Beech and Copperhead both had a ramp re-filed on 8/19-8/20 whose DOMAIN rows start at
-- w/c 08-24 -- one week AFTER $CMP_WK. Their Project_Level rows do span the comparison week, so
-- `cur` resolves CUR_WK = 08-17 fine, but MS_PLAN_DOMAINS_T7 filters WEEK_START_DATE = CUR_WK
-- and there is no domain row there. Result: no rows, both projects drop off the tracker with
-- their commentary, and 06's FATAL check stops the refresh. Neither is EXPIRED -- their plans run
-- to 09-07 and 11-02 respectively -- so the expiry rescue could not catch them.
--
-- These are real, and they are a FINDING, not an absence: Delivery has told us demand at domain
-- grain starts next week. Nina's own notes say so independently ("Domain is Bioinfomatics" for
-- Beech; "Pawan to start allocations for Industrial engineering Control Systems" for Copperhead).
-- Both also change their domain SET: Beech Coding+Science -> Bioinformatics, Copperhead Coding ->
-- Coding + 4 engineering domains.
--
-- Treatment is identical to expiry: keep the project, keep its domain rows, carry NEED_WK = NULL
-- (never 0 -- a 0 prints a fake full-headcount gap and can drive a RED off nothing). The PEAK is
-- unaffected, because MS_PLAN_PEAK_T7 reads MS_PLAN_LONG_T7 from $PEAK_FLR onward and those
-- 08-24+ rows are in it -- so these projects still score at peak, they simply have no need this
-- week. Published as a table so the workbook can say WHY the cell is blank.
-- ⚠ Rebuild whenever $CMP_WK moves: on the 8/24 rebase both of these stop being pending.
CREATE OR REPLACE TABLE MS_PLAN_PENDING (CODENAME STRING, FIRST_DOMAIN_WK DATE, LAST_WK DATE, N_DOMAINS NUMBER)
  COMMENT = 'Tracked projects whose latest ramp workbook has DOMAIN rows only AFTER the comparison week $CMP_WK. Kept on the tracker with a blank plan for this week rather than dropped. Rebuild every time $CMP_WK moves.'
AS
WITH latest AS (
  SELECT v.SHEET_ID, x.CODENAME,
         ROW_NUMBER() OVER (PARTITION BY x.CODENAME ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC) RN
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  WHERE x.IN_TRACKER
  GROUP BY v.SHEET_ID, x.CODENAME
)
SELECT l.CODENAME, MIN(v.WEEK_START_DATE) AS FIRST_DOMAIN_WK,
       MAX(v.WEEK_START_DATE)             AS LAST_WK,
       COUNT(DISTINCT v.LEVEL)            AS N_DOMAINS
FROM MS_RAMP_PLANS_V v
JOIN latest l ON l.SHEET_ID = v.SHEET_ID AND l.RN = 1
WHERE v.LEVEL NOT ILIKE 'Project_Level'
GROUP BY l.CODENAME
-- The whole domain-level plan starts after the comparison week. The MAX test is what keeps this
-- disjoint from MS_PLAN_EXPIRED, so no project can ever land in both.
HAVING MIN(v.WEEK_START_DATE) > $CMP_WK
   AND MAX(v.WEEK_START_DATE) >= $CMP_WK;

-- The domains a pending project will need, read from the FIRST week its plan covers them.
-- The week enumerates the domains; the quantity is deliberately not carried back.
CREATE OR REPLACE TABLE MS_PLAN_PENDING_DOMAINS (CODENAME STRING, RULES_DOMAIN STRING)
  COMMENT = 'Domain rows for projects in MS_PLAN_PENDING, taken from the FIRST week of their plan. Quantities are deliberately NOT carried back -- these feed NEED_WK = NULL rows.'
AS
WITH latest AS (
  SELECT v.SHEET_ID, x.CODENAME,
         ROW_NUMBER() OVER (PARTITION BY x.CODENAME ORDER BY MAX(v.SHEET_MODIFIED_TIME) DESC) RN
  FROM MS_RAMP_PLANS_V v
  JOIN MS_RAMP_XW x ON x.EXT = TRIM(v.EXTERNAL_PROJECT_NAME)
  WHERE x.IN_TRACKER
  GROUP BY v.SHEET_ID, x.CODENAME
)
SELECT DISTINCT p.CODENAME, COALESCE(r.RULES_NAME, v.LEVEL) AS RULES_DOMAIN
FROM MS_PLAN_PENDING p
JOIN latest l ON l.CODENAME = p.CODENAME AND l.RN = 1
JOIN MS_RAMP_PLANS_V v ON v.SHEET_ID = l.SHEET_ID
                        AND v.WEEK_START_DATE = p.FIRST_DOMAIN_WK
                        AND v.DIMENSION = 'EC Headcount'
                        AND v.LEVEL NOT ILIKE 'Project_Level'
LEFT JOIN MS_PLAN_DOMAIN_RENAME r ON r.CODENAME = p.CODENAME AND r.PLAN_NAME = v.LEVEL;

-- ---------------------------------------------------------------------------- step 1d
-- Need this week, in the rules vocabulary. Replaces the 8/12 MS_PLAN_DOMAINS_T7.
-- ⭐⭐ 2026-09-15: SCORED PROJECTS WHOSE WORKBOOK READ FINE BUT PARSED TO NOTHING.
-- Matt: "can't we structure the rule so that we just bring in a grey placeholder for this one,
-- and note in the status that we have no way to score it because of the dates?"
-- Hazy is the case: 174 rows in the mirror, every WEEK_START_DATE null because the sheet writes
-- '14-Sep' with no year, so it produced no plan rows and did not exist on the tracker at all --
-- indistinguishable from never having filed a plan. A project with a real, filed, actively-tasking
-- ramp deserves a row saying WHY it cannot be scored, which is the same argument as MS_PLAN_EXPIRED.
-- ⚠ Scoped to IN_TRACKER projects, so an unscored samples workbook with the same defect
-- ('Note Comparison - Pulmonologists', one #N/A week cell) does NOT mint a placeholder.
CREATE OR REPLACE TABLE MS_PLAN_UNREADABLE
  COMMENT = 'Scored projects whose ramp workbook was read but yielded no usable week, so they have no plan rows. Get one grey placeholder row in MS_PLAN_DOMAINS_T7 and a reason in 07.'
AS
SELECT DISTINCT x.CODENAME, h.EXTERNAL_PROJECT_NAME AS EXT,
       h.SAMPLE_RAW_WEEK, h.ROWS_LOADED, h.RAMP_TAB
FROM MS_RAMP_PARSE_HOLES h
JOIN MS_RAMP_XW x ON LOWER(TRIM(x.EXT)) = LOWER(TRIM(h.EXTERNAL_PROJECT_NAME))
WHERE x.IN_TRACKER
  AND NOT EXISTS (SELECT 1 FROM MS_PLAN_LONG_T7 t
                  WHERE t.CODENAME = x.CODENAME AND t.IN_TRACKER);

CREATE OR REPLACE TABLE MS_PLAN_DOMAINS_T7
  COMMENT = 'EC headcount need for the COMPARISON week $CMP_WK (w/c 2026-08-31), by codename x plan domain, in the MS_DOMAIN_RULES vocabulary. Rebuilt 2026-09-08 from the live ramp mirror.'
AS
SELECT
    CODENAME,
    RULES_DOMAIN                                   AS PLAN_DOMAIN,
    ROUND(SUM(QTY))::NUMBER                        AS NEED_WK,
    ROW_NUMBER() OVER (PARTITION BY CODENAME ORDER BY SUM(QTY) DESC, RULES_DOMAIN) AS SORT_ORD
FROM MS_PLAN_LONG_T7
WHERE DIMENSION = 'EC Headcount'
  AND IN_TRACKER
  AND WEEK_START_DATE = CUR_WK
GROUP BY CODENAME, RULES_DOMAIN
UNION ALL
-- Expired plans: the domains exist, the need for this week does not. NULL, never 0.
SELECT x.CODENAME, x.RULES_DOMAIN, NULL::NUMBER AS NEED_WK,
       ROW_NUMBER() OVER (PARTITION BY x.CODENAME ORDER BY x.RULES_DOMAIN) AS SORT_ORD
FROM MS_PLAN_EXPIRED_DOMAINS x
UNION ALL
-- Pending plans: the domains are known, the need for THIS week does not exist yet. NULL, never 0.
-- Excludes any domain already produced by the first branch, so a project that is pending on some
-- domains and live on others cannot get a duplicate row.
SELECT p.CODENAME, p.RULES_DOMAIN, NULL::NUMBER AS NEED_WK,
       ROW_NUMBER() OVER (PARTITION BY p.CODENAME ORDER BY p.RULES_DOMAIN) AS SORT_ORD
FROM MS_PLAN_PENDING_DOMAINS p
WHERE NOT EXISTS (
  SELECT 1 FROM MS_PLAN_LONG_T7 t
  WHERE t.CODENAME = p.CODENAME AND t.RULES_DOMAIN = p.RULES_DOMAIN
    AND t.DIMENSION = 'EC Headcount' AND t.IN_TRACKER
    AND t.WEEK_START_DATE = t.CUR_WK)
UNION ALL
-- Unreadable plans: ONE placeholder row so the project exists on the tracker and can carry the
-- reason it cannot be scored. NEED_WK is NULL, never 0 -- a 0 would read as "Delivery asked for
-- nobody", and what is actually true is "we cannot read what they asked for". The pseudo-domain
-- name is deliberately not a real domain: nothing should ever resolve actives onto it.
SELECT u.CODENAME, '(plan unreadable -- see status)' AS PLAN_DOMAIN,
       NULL::NUMBER AS NEED_WK, 1 AS SORT_ORD
FROM MS_PLAN_UNREADABLE u;

-- ---------------------------------------------------------------------------- step 1e
-- Datapoint plan for the same week -- feeds "DP Delivered - Plan".
CREATE OR REPLACE TABLE MS_PLAN_DP_T7
  COMMENT = 'Datapoint plan for the COMPARISON week $CMP_WK (w/c 2026-08-31), by codename x plan domain (rules vocabulary).'
AS
SELECT
    CODENAME,
    RULES_DOMAIN            AS PLAN_DOMAIN,
    ROUND(SUM(QTY))::NUMBER AS DP_WK
FROM MS_PLAN_LONG_T7
WHERE DIMENSION = 'Datapoints'
  AND IN_TRACKER
  AND WEEK_START_DATE = CUR_WK
GROUP BY CODENAME, RULES_DOMAIN;

-- ---------------------------------------------------------------------------- step 1f
-- Peak week and need at peak. Peak = the forward week with the largest PROJECT total
-- EC headcount (sum of domain rows); need at peak is that week's per-domain value.
-- Ties take the EARLIEST week, so a flat plateau reports the near date, not the far one.
CREATE OR REPLACE TABLE MS_PLAN_PEAK_T7
  COMMENT = 'Peak week and per-domain need at peak, from $PEAK_FLR (w/c 2026-09-07) onward -- NOT from the comparison week. Peak chosen on the project total; ties take the earliest week.'
AS
-- ⚠ Snowflake's ORDER BY <x> DESC is NULLS FIRST. Asimov's plan runs out to 2026-10-19
-- with blank quantities in the tail, so the unqualified DESC picked an all-NULL week as
-- the peak and "need at peak" came back empty for the whole project. Both guards below
-- are load-bearing: drop the all-NULL weeks, and pin NULLS LAST anyway.
WITH wk AS (
  SELECT CODENAME, WEEK_START_DATE, SUM(QTY) AS PROJ_TOTAL
  FROM MS_PLAN_LONG_T7
  WHERE DIMENSION = 'EC Headcount' AND IN_TRACKER
    -- ⭐ 2026-08-18: the peak floor is $PEAK_FLR (the CURRENT Monday), NOT the comparison
    -- week. MS_PLAN_LONG_T7 reaches back to $CMP_WK so "need this week" can be read,
    -- and without this guard a plan that peaked in that already-elapsed week would be
    -- picked as its peak, reporting a peak in the past with weeks-to-peak clamped to 0.
    -- ⭐ 2026-11-17 (Matt, Mojave): a plan whose LAST week is the comparison week (before
    -- $PEAK_FLR) used to find no peak and grey the whole project, even though it is scored
    -- this period. Now such a plan falls back to its last week as the peak (wk_fwd below).
    -- Plans that reach $PEAK_FLR are unchanged.
    AND WEEK_START_DATE >= $CMP_WK
  GROUP BY CODENAME, WEEK_START_DATE
  HAVING SUM(QTY) IS NOT NULL
),
wk_fwd AS (
  SELECT * FROM wk
  QUALIFY WEEK_START_DATE >= $PEAK_FLR
       OR (MAX(WEEK_START_DATE) OVER (PARTITION BY CODENAME) < $PEAK_FLR
           AND WEEK_START_DATE = MAX(WEEK_START_DATE) OVER (PARTITION BY CODENAME))
),
pk AS (
  SELECT CODENAME, WEEK_START_DATE AS PEAK_WK, PROJ_TOTAL
  FROM wk_fwd
  QUALIFY ROW_NUMBER() OVER (PARTITION BY CODENAME
                             ORDER BY PROJ_TOTAL DESC NULLS LAST, WEEK_START_DATE ASC) = 1
)
SELECT
    p.CODENAME,
    l.RULES_DOMAIN                  AS PLAN_DOMAIN,
    p.PEAK_WK,
    ROUND(SUM(l.QTY))::NUMBER       AS NEED_PEAK,
    ROUND(ANY_VALUE(p.PROJ_TOTAL))::NUMBER AS PROJ_NEED_PEAK
FROM pk p
JOIN MS_PLAN_LONG_T7 l
  ON l.CODENAME = p.CODENAME
 AND l.WEEK_START_DATE = p.PEAK_WK
 AND l.DIMENSION = 'EC Headcount'
GROUP BY p.CODENAME, l.RULES_DOMAIN, p.PEAK_WK;

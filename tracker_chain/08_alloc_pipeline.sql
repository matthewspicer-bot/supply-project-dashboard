-- =====================================================================================
-- Tracker refresh, step 8: rebuild the ALLOCATION PIPELINE columns from source.
--
-- WHY THIS EXISTS. The 8/14 build carried Forecasted at Peak's 2a / 2b / 3a forward from
-- the 8/12 rebase, keyed on (project, domain). Two things were wrong with that:
--   1. Any domain row NEW to this build had nothing to inherit and silently got ZERO
--      pipeline -- all 11 Asimov rows, 15 of Mojave's 20, 10 of Copperhead's 11,
--      Harborlight Endocrinology + Pediatrics, Sequoia Physics, and both new projects.
--      Asimov's forecast was therefore actives x retention and nothing else.
--   2. ALL_POST_ALLOCATION_FUNNEL.PROJECT does not equal the tracker codename for four
--      projects, so their allocations never joined at all. Asimov is 'Agents Exam' and
--      took 316 allocations on 08-13 that were invisible to the forecast.
--
-- 2a is DISPLAY ONLY -- the forecast is S = 1a*1b + 2b*2c*2d + 3a*3b*3c, so column J
-- never enters it. 2b and 3a are the ones that move the number.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;
-- ⭐⭐ 2026-10-29, Matt: REPORTING DAYS ARE PACIFIC. The account default TIMEZONE is UTC, so every DATE bound
-- compared against a TIMESTAMP_TZ (the actives window, cutoffs, ::DATE casts) split days at 5 PM PT. Locus's three
-- ECs submitted the evening of 10/28 PT and landed in the NEXT window. This line runs inside the tasks' EXECUTE
-- IMMEDIATE and on the by-hand path alike; it must stay the first statement after USE in each staged file.
ALTER SESSION SET TIMEZONE = 'America/Los_Angeles';

-- ---------------------------------------------------------------------------- step 8a
-- Funnel project name -> tracker codename.
CREATE OR REPLACE TABLE MS_ALLOC_XW (FUNNEL_PROJECT STRING, CODENAME STRING, NOTE STRING)
  COMMENT = 'ALL_POST_ALLOCATION_FUNNEL.PROJECT -> tracker codename. Only the four non-identity mappings plus the deliberate exclusions are listed; everything else matches on lower(name).'
AS
SELECT * FROM VALUES
  ('Agents Exam',               'Asimov',               'renamed; 560 allocated, 316 on 08-13'),
  ('Sage',                      'Library Design Bench', 'renamed; 29 allocated, all 08-13'),
  ('collab-stanford-tb-scienc', 'Starfish',              'renamed; 254 allocated but all stale, latest 04-23'),
  ('Paperbench',                'PaperBench',            'case only')
  AS t(FUNNEL_PROJECT, CODENAME, NOTE);

-- ⚠ DELIBERATELY NOT MAPPED, each for a reason:
--   'Sequoia Screened' (3,782 rows, latest 08-13) is the CREDENTIAL-SCREENING pool, not
--     allocations. Every row is never-submitted and its DOMAIN column holds free-text
--     screening verdicts ("Biology (genuine wet-lab...)", "None - no STEM research
--     domain..."), not domain labels. Counting it would triple Sequoia's pipeline off
--     people who were screened, most of them rejected, and never allocated.
--   'Insurance Underwriting' (39 rows, latest 03-16, blank domains) predates Olympus's
--     current ramp and would only add noise.
--   'Otter' has NO rows in the funnel under any name. Its 159 active ECs are real and
--     measured; it simply has no allocation records, so its pipeline is genuinely 0 and
--     the forecast rests on retention of the active base. Worth asking Delivery why.

-- ---------------------------------------------------------------------------- step 8b
-- ⚠ Undo the A_ALLOC NOSCAN put on Asimov in step 3. That guard was written when Asimov
-- had no allocation data worth resolving; it now blocks the 316 rows from landing on a
-- plan domain. Safe to scan: the funnel's Asimov domains are the plan-domain names
-- verbatim, and the scan requires the PLAN name to sit inside the RAW label, so the
-- unmappable strays ('Accounting', 'Electrical Engineering', 'IT/Help Desk', 'Finance')
-- still resolve to nothing rather than being forced somewhere wrong.
DELETE FROM MS_DOMAIN_RULES
 WHERE CODENAME = 'Asimov' AND METHOD = 'A_ALLOC' AND RULE_TYPE = 'NOSCAN';

-- Same story for COPPERHEAD, and it is the bigger one: 311 allocated ECs were resolving to
-- nothing. Its A_ALLOC NOSCAN was written when Copperhead's plan held a single "Coding" row,
-- to stop NAICS sector labels scattering across a domain that could not hold them. The
-- 08-13 OSWorld ramp added those exact NAICS domains to the plan, so the guard is obsolete
-- and the labels now land where they belong: Coding 227, Professional/Scientific 12,
-- Health Care 12, Educational 10, Finance 9, Manufacturing 7, Construction 7, Arts 4,
-- Management 1, Retail 1. "Aerospace Engineering" (21) matches no plan row and stays
-- unmapped, which is correct.
DELETE FROM MS_DOMAIN_RULES
 WHERE CODENAME = 'Copperhead' AND METHOD = 'A_ALLOC' AND RULE_TYPE = 'NOSCAN';

-- ⭐ FIXED 2026-09-09: Beech allocates against "Bioinformatics"; its plan USED to call that
-- work Science, but was re-cut again and now has one domain literally named "Bioinformatics"
-- (see step 3e). The SYN target below is corrected to match -- it had been silently mapping
-- every Beech allocation to a "Science" plan row that no longer exists, so MS_ALLOC_PIPE read
-- zero allocation pipeline for Beech despite 188 real allocations in the trailing 30 days.
UPDATE MS_DOMAIN_RULES SET PLAN_DOMAIN = 'Bioinformatics'
 WHERE CODENAME='Beech' AND METHOD='A_ALLOC' AND RULE_TYPE='SYN' AND PATTERN='Bioinformatics';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Beech', 'A_ALLOC', 'SYN', 'Bioinformatics', 'Bioinformatics'
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES
  WHERE CODENAME='Beech' AND METHOD='A_ALLOC' AND RULE_TYPE='SYN' AND PATTERN='Bioinformatics');

-- Honeybee is a one-domain project; mirror its D_PIPELINE ALL rule on the allocation side.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Honeybee', 'A_ALLOC', 'ALL', '*', 'CCF Code-Adjacent Text'
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES
  WHERE CODENAME='Honeybee' AND METHOD='A_ALLOC' AND RULE_TYPE='ALL');

-- ⚠ ARES is left unmapped on purpose: it allocates against Psychology (13) and Biology (3)
-- while its plan domains are "Agentic Uplift" and "Health". Forcing those onto Health would
-- be inventing a mapping. Ares is a standing GREY with a 2-EC ramp, so the cost of leaving
-- it is nil and the cost of guessing is a wrong number in a WBR.

-- ⭐ HAZY ADDED 2026-09-16. Its ramp plan (MS_PLAN_DOMAINS_T7) is a 28-row O*NET occupation
-- taxonomy ("First Line Supervisors of Food Prep and Serving Workers (Food Preparation and
-- Serving)", etc); the Supply Allocations sheet's Hazy tab codes the same 60 people against
-- the coarser 7-value BLS-major-group vocabulary ("Food Preparation & Serving"). Only 4 of
-- the 7 single-value labels have exactly ONE plan row carrying that major group in its
-- parenthetical -- those are mapped EXACT below (34 of 60 ECs, 57%).
-- Left DELIBERATELY unmapped, same reasoning as Ares:
--   'Construction & Extraction' (12) and 'Farming, Fishing & Forestry' (5) -- the plan has
--     NO occupation under either major group at all. Nothing to map to; not a data gap here.
--   'Educational Instruction & Library' (7) -- the plan has TWO candidates ("Instructional
--     Coordinators" and "Librarians and Media Collections Specialists"), and the sheet does
--     not say which. Forcing either would silently move 7 people onto a specific occupation
--     nobody chose.
--   The 2 combined-label rows (1 each) name two major groups at once, same ambiguity.
-- 26 of 60 ECs (43%) therefore read as allocated-but-unresolved. Flag for Delivery rather
-- than guess; revisit if the sheet is ever cut at the occupation grain instead of the major
-- group grain.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES
    ('Hazy', 'A_ALLOC', 'EXACT', 'Installation, Maintenance & Repair',
       'First Line Supervisors of Mechanics, Installers, and Repairers (Installation, Maintenance, and Repair)'),
    ('Hazy', 'A_ALLOC', 'EXACT', 'Food Preparation & Serving',
       'First Line Supervisors of Food Prep and Serving Workers (Food Preparation and Serving)'),
    ('Hazy', 'A_ALLOC', 'EXACT', 'Transportation & Material Moving',
       'First Line Supervisors of Material Moving Operators (Transportation and Material Moving)'),
    ('Hazy', 'A_ALLOC', 'EXACT', 'Building & Grounds Cleaning & Maintenance',
       'First Line Supervisors of Housekeeping and Janitorial Workers (Building and Grounds Cleaning and Maintenance)')
    AS t(CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES WHERE CODENAME = 'Hazy' AND METHOD = 'A_ALLOC');
-- NOSCAN for the rest so tier-3 substring scan never invents a match for the ambiguous /
-- unmapped labels above (belt and braces -- none of the 28 plan strings are substrings of
-- the sheet's short major-group labels today, but the guard should not depend on that).
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Hazy', 'A_ALLOC', 'NOSCAN', '*', NULL
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES
  WHERE CODENAME = 'Hazy' AND METHOD = 'A_ALLOC' AND RULE_TYPE = 'NOSCAN');

-- ⭐ 2026-09-23: HAZY'S TAB WAS RE-CODED AT THE OCCUPATION GRAIN. The four rules above were written
-- for the 60-person, 7-major-group tab of 09-16. The tab now holds 247 ECs and most labels ARE plan
-- domains -- 'Legal', 'Healthcare Support', 'Paramedics (Healthcare Practitioners / Support)' -- or a
-- plan domain minus its parenthetical ('Chemists' -> 'Chemists (Life, Physical, and Social
-- Science)'). The NOSCAN above blocked all of them: 29 of 247 resolved, and the staffing plans read
-- "nothing allocated" on the Legal / Healthcare Support / Life-Physical-Social rows (64 ECs).
-- Same principle as 09-16 -- map only where the label names EXACTLY ONE plan row -- now GENERATED
-- from the plan, so a new occupation row maps itself. 224 of 247 resolve; the rest are the 09-16
-- ambiguous cases (Construction, Farming, Educational Instruction & Library, combined labels).
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
WITH p AS (
  SELECT DISTINCT PLAN_DOMAIN,
         TRIM(REGEXP_REPLACE(PLAN_DOMAIN, '\\s*\\(.*\\)\\s*$', '')) AS BASE
  FROM MS_PLAN_DOMAINS_T7 WHERE CODENAME = 'Hazy'),
lbl AS (
  SELECT DISTINCT TRIM(DOMAIN) AS LABEL FROM ALL_POST_ALLOCATION_FUNNEL
  WHERE PROJECT = 'Hazy' AND DOMAIN IS NOT NULL AND TRIM(DOMAIN) <> ''),
cand AS (
  SELECT l.LABEL, p.PLAN_DOMAIN FROM lbl l JOIN p
    ON LOWER(l.LABEL) = LOWER(p.PLAN_DOMAIN) OR LOWER(l.LABEL) = LOWER(p.BASE)),
uniq AS (
  SELECT LABEL, MIN(PLAN_DOMAIN) AS PLAN_DOMAIN FROM cand GROUP BY LABEL
  HAVING COUNT(DISTINCT PLAN_DOMAIN) = 1)
SELECT 'Hazy', 'A_ALLOC', 'EXACT', u.LABEL, u.PLAN_DOMAIN
FROM uniq u
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES r
                  WHERE r.CODENAME = 'Hazy' AND r.METHOD = 'A_ALLOC' AND r.RULE_TYPE = 'EXACT'
                    AND LOWER(TRIM(r.PATTERN)) = LOWER(u.LABEL));

-- ---------------------------------------------------------------------------- step 8c
-- Resolve every ALLOCATED EC to a plan domain, using the same rule precedence as the
-- actives chain so the two cannot drift. This covers the whole allocated population,
-- submitted or not -- MS_T7_LABELS_ALL only covers people who submitted in the window.
CREATE OR REPLACE TABLE MS_ALLOC_RESOLVED
  COMMENT = 'Allocated EC x plan domain for every tracker project, from ALL_POST_ALLOCATION_FUNNEL. Same EXACT->ALL->scan->SYN precedence as MS_T7_LABELMAP, method A_ALLOC.'
AS
WITH f AS (
  SELECT COALESCE(x.CODENAME, p.CODENAME) AS CODENAME,
         a.EC_EMAIL, a.DOMAIN AS RAW_LABEL, a.DATE_ALLOC, a.FIRST_SUBMITTED_AT
  FROM ALL_POST_ALLOCATION_FUNNEL a
  LEFT JOIN MS_ALLOC_XW x ON x.FUNNEL_PROJECT = a.PROJECT
  LEFT JOIN (SELECT DISTINCT CODENAME FROM MS_PLAN_DOMAINS_T7) p
         ON LOWER(p.CODENAME) = LOWER(a.PROJECT)
  WHERE COALESCE(x.CODENAME, p.CODENAME) IS NOT NULL
    AND NOT COALESCE(a.IS_DUPLICATE_EMAIL, FALSE)   -- Starfish 139, Rainier 184, Copperhead 110
),
r AS (
  SELECT CODENAME, RULE_TYPE, PATTERN, PLAN_DOMAIN
  FROM MS_DOMAIN_RULES WHERE METHOD = 'A_ALLOC'
),
lbl AS (SELECT DISTINCT CODENAME, RAW_LABEL FROM f WHERE NULLIF(TRIM(RAW_LABEL),'') IS NOT NULL),
cand AS (
  SELECT l.CODENAME, l.RAW_LABEL, r.PLAN_DOMAIN, 1 AS PRIO
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.RULE_TYPE = 'EXACT'
   AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN,'') IS NOT NULL
  UNION ALL
  SELECT l.CODENAME, l.RAW_LABEL, r.PLAN_DOMAIN, 2
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.RULE_TYPE = 'ALL'
  WHERE NULLIF(r.PLAN_DOMAIN,'') IS NOT NULL
  UNION ALL
  SELECT l.CODENAME, l.RAW_LABEL, p.PLAN_DOMAIN, 3
  FROM lbl l JOIN MS_PLAN_DOMAINS_T7 p ON p.CODENAME = l.CODENAME
  WHERE LOWER(l.RAW_LABEL) LIKE '%' || LOWER(p.PLAN_DOMAIN) || '%'
    AND NOT EXISTS (SELECT 1 FROM r n WHERE n.CODENAME = l.CODENAME AND n.RULE_TYPE = 'NOSCAN')
  UNION ALL
  SELECT l.CODENAME, l.RAW_LABEL, r.PLAN_DOMAIN, 4
  FROM lbl l JOIN r ON (r.CODENAME = l.CODENAME OR r.CODENAME = '*') AND r.RULE_TYPE = 'SYN'
   AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN,'') IS NOT NULL
),
map AS (
  SELECT DISTINCT CODENAME, RAW_LABEL, PLAN_DOMAIN FROM cand
  QUALIFY PRIO = MIN(PRIO) OVER (PARTITION BY CODENAME, RAW_LABEL)
)
SELECT DISTINCT f.CODENAME, m.PLAN_DOMAIN, f.EC_EMAIL, f.DATE_ALLOC, f.FIRST_SUBMITTED_AT
FROM f JOIN map m ON m.CODENAME = f.CODENAME AND m.RAW_LABEL = f.RAW_LABEL;

-- ---------------------------------------------------------------------------- step 8d
-- The pipeline counts, at two as-of dates so the definition can be VALIDATED against the
-- numbers the 8/12 tab published before it is trusted for 8/14.
--   2b  allocated, never submitted, allocated within the last 5 weeks -> could still activate
--   2a  allocated, never submitted, older than that                   -> display only
--   3a  recent allocation pace (last 14d / 2 = per week) x weeks to peak
-- The 5-week window matches the activation curve's own horizon (MS_PARAM_ACT2 is C1..C5,
-- and Forecasted at Peak's own note says the tab stops at "wk 5+").
--
-- ⭐ THIS REPLACES the carried 8/12 values rather than reproducing them, because they are
-- not reproducible from this table: the 8/12 tab published Otter 2b = 915 while Otter has
-- ZERO rows in ALL_POST_ALLOCATION_FUNNEL under any name. Wherever that model got its
-- pipeline, it was not here. Single-domain projects do land close on this definition
-- (Sentinel 3,672 vs 3,663 published; PaperBench 641 vs 636; Suite Life 402 vs 398;
-- Terminus 117 vs 112; Olympus 1 vs 1 -- deltas are two extra days of allocations), which
-- is what gives confidence in the window; the multi-domain projects diverge because the
-- old model split domains differently. So: one documented definition applied uniformly,
-- and expect 2b/3a to move on EVERY project, not only the ones with new allocations.
--
-- ⚠ DO NOT gate on IS_PROVISIONED / PROVISION_TAG_LIVE. Provisioning lags allocation by
-- days: Asimov's 560 allocated ECs read has_platform_account=560 but is_provisioned=0, as
-- do Suite Life (404), Library Design Bench (29), Ares (20) and Olympus (1). Gating on it
-- would zero the exact cohort this fix exists to capture. Provisioning is a stage the
-- activation rate (2c) already prices in, not an eligibility filter.
CREATE OR REPLACE TABLE MS_ALLOC_PIPE
  COMMENT = 'Forecast pipeline inputs 2a / 2b / weekly allocation pace, by codename x plan domain, at as-of dates 2026-08-12 (validation) and 2026-08-14 (live).'
AS
-- ⚠ the CTE is called `dts`, not `asof`: ASOF is a reserved word in Snowflake (ASOF JOIN)
-- and `FROM asof a` fails to parse with a bare "unexpected 'a'".
-- One as-of only. The second date existed to validate a rebuild against the previous
-- published build by hand; a scheduled job has nothing to compare against that way,
-- and step 10 overwrites this table with its own single-date version regardless.
WITH dts AS (SELECT CURRENT_DATE() AS D)
SELECT
    a.D                                             AS AS_OF,
    r.CODENAME,
    r.PLAN_DOMAIN,
    COUNT(DISTINCT IFF(r.NOT_SUB AND r.DATE_ALLOC >= DATEADD('week', -5, a.D), r.EC_EMAIL, NULL)) AS B2_ACTIVATION_EXPECTED,
    COUNT(DISTINCT IFF(r.NOT_SUB AND r.DATE_ALLOC <  DATEADD('week', -5, a.D), r.EC_EMAIL, NULL)) AS A2_NO_FURTHER,
    COUNT(DISTINCT IFF(r.DATE_ALLOC >= DATEADD('day', -14, a.D), r.EC_EMAIL, NULL)) / 2.0       AS PACE_PER_WEEK
FROM dts a
JOIN (SELECT *, (FIRST_SUBMITTED_AT IS NULL OR FIRST_SUBMITTED_AT >= CURRENT_DATE()) AS NOT_SUB
      FROM MS_ALLOC_RESOLVED) r
  ON r.DATE_ALLOC <= a.D
GROUP BY a.D, r.CODENAME, r.PLAN_DOMAIN;

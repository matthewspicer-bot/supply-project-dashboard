-- =====================================================================================
-- Tracker refresh, step 4: the actives chain (MS_T7_*), rebuilt 2026-08-14.
--
-- An EC is ACTIVE if they SUBMITTED a version in the window. Cohort is anchored on
-- SUBMISSION_VERSION.CREATED_AT filtered to VERSION_SOURCE_ENUM='SUBMISSION', and the
-- person is SUBMISSION.SUBMITTER_USER_ID. Both halves of that are load-bearing:
--   * anchoring on SUBMISSION.CREATED_AT instead asks "was the TASK opened this week"
--     and loses every EC who spent the week revising older work -- 74% of Geranium.
--   * counting every version source triple-counts, because the platform writes a
--     SUBMISSION_VERSION row per eval pass and attributes it to the submitter.
--
-- ⭐ TWO WINDOWS ARE BUILT ON PURPOSE.
--   CUR  = 2026-08-31 .. 2026-09-06  (this refresh -- the last COMPLETE reporting week)
--   PREV = 2026-08-24 .. 2026-08-30  (the reporting week before that, same length)
-- The 8/12 build SQL was never saved to disk, so this script is a reconstruction. Running
-- PREV through the same code and comparing to the numbers sitting in the workbook is the
-- only available proof that the reconstruction is faithful. Projects whose rules and
-- crosswalk were NOT touched in step 3 must reproduce exactly; the ones that were
-- (Asimov, Suite Life, Harborlight, Mojave, Beech) are expected to move.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

CREATE OR REPLACE TABLE MS_T7_WINDOW (LABEL STRING, WIN_START DATE, WIN_END DATE)
  COMMENT = 'The two trailing-7d windows this refresh builds. WIN_END is exclusive.'
AS
-- ⭐⭐ THE WINDOW IS DECIDED IN 01, NOT HERE. 01 sets $WIN_START/$WIN_END from the basis mode and
-- this consumes them, so the actuals window and the plan week cannot disagree -- they are two
-- outputs of one decision. Under TRAILING this is the trailing 7 days ending yesterday; under
-- FINISHED_WEEK it is the last complete Mon-Sun week.
-- ⚠ WIN_END IS EXCLUSIVE. The last day covered is WIN_END - 1. Every label in 07 derives from
--   this table, so an off-by-one here relabels the whole workbook and nothing looks wrong.
SELECT 'CUR'  AS LABEL, $WIN_START AS WIN_START, $WIN_END AS WIN_END
UNION ALL
SELECT 'PREV', DATEADD(day, -7, $WIN_START), $WIN_START;

-- ---------------------------------------------------------------------------- step 4a
-- Filtered crosswalk. Assessment / quiz / trial / test / proposal / deprecated pipelines
-- are gates, not delivery, and #daas-payments confirms they are unpaid.
-- ⚠ The two Suite Life pipelines are re-admitted BY NAME. "Senior_SWE_Test" is the
-- production pipeline -- the "test" in it is the SWE-bench artefact, not a gate -- and the
-- blanket %test% exclusion is why Suite Life has never had an actives number.
CREATE OR REPLACE TABLE MS_XW_F
  COMMENT = 'MS_PROJ_XWALK with gate pipelines excluded. Re-admitted by name: Suite Life, Asimov Clinical Trials. Rudder Agreement Calibration excluded by name.'
AS
-- ⭐ 2026-10-05: ACTIVE_FROM / ACTIVE_TO come from MS_XWALK_CUTOFF (03 step 3t), NULL = open. Every consumer
-- that dates activity must test them -- 4b here, 05 5a, 09 9a, recency in 21/06. A join on PROJECT_ID alone
-- silently ignores the cutoff.
SELECT x.CODENAME, x.PROJECT_ID, x.NAME, k.ACTIVE_FROM, k.ACTIVE_TO
FROM MS_PROJ_XWALK x
LEFT JOIN MS_XWALK_CUTOFF k ON k.PROJECT_ID = x.PROJECT_ID AND k.CODENAME = x.CODENAME
-- ⭐ 2026-09-09: '[Asimov - Clinical Trials] Workflows' joins the re-admitted list. The blanket
-- %trial% exclusion is aimed at trial/pilot GATES, but "Clinical Trials" is Asimov's actual
-- domain name -- the project is production work for the 'Clinical Operations & Trials' plan row.
-- It was silently invisible: 72 allocated ECs and a live pipeline, attributed nowhere. Exactly
-- the Suite Life failure ("Senior_SWE_Test" is a product name, not a gate) in a new costume.
-- ⭐⭐ 2026-09-27: Rudder Agreement Calibration was re-admitted here as a "special case" for about an hour
-- and then taken back OUT, together with '[Asimov - General] Workflows Assessment' (Matt, after reviewing
-- the Slack record: the pipeline's own description reads "the calibration test that is required to pass
-- in order to gain access to Rudder Comparison Preference Submissions"). Of the 481 ECs it produced in
-- 09-20..09-26, 152 did ONLY calibration, and it masked Comparison Preference going silent after 09-23.
-- Both are gates, on the tracker AND in scope (11e switches their scope rows off). Do not re-add either.
WHERE (x.NAME IN ('Senior_SWE_Test', 'Senior_SWE_Test_EC', 'Suite Life Production')
   OR x.NAME ILIKE '[Asimov - Clinical Trials]%'
   OR NOT (x.NAME ILIKE '%assess%' OR x.NAME ILIKE '%quiz%'  OR x.NAME ILIKE '%trial%'
        OR x.NAME ILIKE '%test%'   OR x.NAME ILIKE '%proposal%' OR x.NAME ILIKE '%deprecated%'))
-- ⭐⭐ 2026-09-11: 'Rudder Agreement Calibration' is EXCLUDED BY NAME. It is the mirror image
-- of the Suite Life re-admission above -- a pipeline the blanket filters do not catch that is
-- a GATE, not delivery -- and it is the difference between Rudder reading 323 active ECs and
-- 541. The evidence, because "calibration" alone is not proof either way:
--   * Delivery's own intake note (09-10): "ECs will need to pass the onboarding quiz AND the
--     calibration quiz in order to qualify to task for this project."
--   * Its pay is participation pay, not delivery pay. FACT_EC_PAYMENT carries 'Completion of
--     the set - $5', 'Completion of the 10 set - $50' and 'Onboarding Quiz Attempt - $5'
--     against it -- $5,940 all-time. Production ('Rudder Comparison Preference') is paid per
--     accepted submission and has taken $162K on 'Submission Review Passed' alone.
--   * Funnel shape: 1,617 all-time submitters on the gate vs 856 on production, and of the
--     541 ECs tasking in 08-31..09-06 only 41 appear on both. More people are gated than
--     produce, which is what a gate looks like.
-- ⚠ SCOPED TO THIS ONE NAME, NOT '%calibrat%'. Three other crosswalk pipelines carry the word
-- (Riga, Sentinel, and a deprecated Roraima one) and a blanket filter would silently restate
-- two live projects. Same reasoning as [[assessment-pipelines-are-not-delivery]].
-- (Briefly retired on 2026-09-27, then RESTORED the same day -- see the note above the WHERE.)
  AND x.NAME <> 'Rudder Agreement Calibration'
-- ⭐ 2026-10-18: the Abridge GP V36 calibration gate, same rule. 16 of its 19 submitters went on to the
-- production pipeline (HhYAL, created 10/15), every one AFTER their calibration work; 3 did calibration
-- only. Crosswalked (03 step 3x) so 11e (2) switches its scope row off as GATE_PER_TRACKER too.
  AND x.NAME <> 'HC_Harborlight_GPV36_HPI_Note_Comparison_Calibration_HhYAL';

-- ---------------------------------------------------------------------------- step 4b
CREATE OR REPLACE TABLE MS_T7_COHORT_W
  COMMENT = 'Submitters per window. One row per (window, submission). Anchored on SUBMISSION_VERSION.created_at, VERSION_SOURCE_ENUM=SUBMISSION.'
AS
SELECT DISTINCT
    w.LABEL                   AS WIN,
    x.CODENAME,
    x.NAME                    AS PROJECT_NAME,
    s.PROJECT_ID,
    s.SUBMITTER_USER_ID       AS USER_ID,
    LOWER(u.EMAIL)            AS EMAIL,
    s.SUBMISSION_ID,
    s.INPUT_TASK_ID
FROM MS_T7_WINDOW w
JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
     ON v.CREATED_AT >= w.WIN_START AND v.CREATED_AT < w.WIN_END
    AND v.VERSION_SOURCE_ENUM = 'SUBMISSION'
    AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE)
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s
     ON s.SUBMISSION_ID = v.SUBMISSION_ID
    AND NOT COALESCE(s._FIVETRAN_DELETED, FALSE)
JOIN MS_XW_F x ON x.PROJECT_ID = s.PROJECT_ID
    AND v.CREATED_AT >= COALESCE(x.ACTIVE_FROM, '1900-01-01'::DATE)
    AND v.CREATED_AT <  COALESCE(x.ACTIVE_TO,   '9999-12-31'::DATE)
LEFT JOIN SNORKEL_DB.STRATEGY.PLATFORM_USER_V u ON u.USER_ID = s.SUBMITTER_USER_ID;

-- ---------------------------------------------------------------------------- step 4c
-- The seven methods. Each answers a different question, which is why the tab shows all
-- seven and marks which one is trusted per project. G_TASKCAT (2026-09-15) is Terminus-only.
CREATE OR REPLACE TABLE MS_T7_FORMKEYS (CODENAME STRING, FKEY STRING)
  COMMENT = 'Which SUBMISSION_VERSION.data key holds the EC-picked domain, per project.'
AS SELECT * FROM VALUES
    ('Mojave',       'domain'),
    ('Sequoia',      'radio-domain'),
    ('Starfish',     'radio-domain'),
    ('Beech',        'radio-domain'),
    ('Riga',         'multidimensionradio-domain'),
    ('Rainier',      'multidimensionradio-domain'),
    ('Otter',        'multidimensionradio-domain'),
    ('Rainier',      'mulidimensionradio-domainn'),   -- real typo in the live schema
    ('Terminus 3.0', 'task_category'),
    ('Terminus 3.0', 'task_subcategories'),
    ('PaperBench',   'task_domain'),
    ('Roraima',      'radio-what_is_the_domain_of_your_question'),
    ('Geranium',     'multiselect-onet_occupation'),
    -- ⭐ 2026-09-27, Matt: Copperhead reads the app the EC answered for. Application Insights asks
    -- "which open source application are you answering for" on 100% of submissions; the v5 plan's five
    -- domains are named by app, so this is the only signal that can place a Copperhead active. Rules: 03 3o.
    ('Copperhead',   'radio-which_open_source_application_are_you_answering_for'),
    -- ⭐ 2026-09-27, Matt: Guardian scored per specialty from the EC's own 'domain' answer (02 step 2e retired).
    ('Guardian',     'radio-domain')
    AS t(CODENAME, FKEY);

CREATE OR REPLACE TABLE MS_T7_LABELS_ALL_W
  COMMENT = 'Raw domain labels per (window, codename, user, method), all seven methods, before rules are applied.'
AS
WITH tcat AS (
  -- ⭐⭐ G_TASKCAT's raw material. Terminus 3.0 only, key 'task_category' only.
  --
  -- ⭐ THIS IS DELIVERY'S OWN DEFINITION, COPIED DELIBERATELY. Noelle Alcorn posted the
  -- project team's query in #ext-... on 2026-09-15 and this matches it on both rules that
  -- matter, so Supply and Delivery reconcile by construction rather than by luck:
  --   1. ONE CATEGORY PER TASK, taken from the task's LATEST version (MAX(UPDATED_AT)).
  --   2. TOP-LEVEL GET_PATH, not a recursive flatten.
  -- My first cut broke both and was wrong on both:
  --   * reading EVERY version counted a task that was re-categorised during review in BOTH
  --     categories, inflating the specialty rows ~40% (Hardware 163 vs 115, Media 122 vs 69,
  --     Science 257 vs 185 on the CUR window).
  --   * the recursive flatten picked up a nested key of the same name carrying values that
  --     are not categories at all -- 'implementation' and 'REPLACE', 1 EC each.
  -- ⚠ And the comment that used to sit here claiming GET_PATH(v.DATA,'task_category')
  -- returns NULL was simply FALSE: 105,897 of Terminus's 181,884 versions carry it at top
  -- level. What is empty is SUBMISSION.DATA (0 rows) -- a different column. Do not "fix"
  -- this back to a flatten on the strength of that.
  --
  -- Still reads every version SOURCE (not just SUBMISSION-source) via the latest-version
  -- pick: the category is written mostly on EVALUATION rows, which is why C_FORM -- same key,
  -- but restricted to VERSION_SOURCE_ENUM='SUBMISSION' -- sees only 181 of 622 ECs.
  -- ⚠ Do NOT widen this to other projects or other keys; C_FORM's ten projects must not move.
  SELECT DISTINCT WIN, USER_ID, RAW_LABEL
  FROM (
    SELECT c.WIN, c.USER_ID,
           GET_PATH(v.DATA, 'task_category')::STRING AS RAW_LABEL
    FROM MS_T7_COHORT_W c
    JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
         ON v.SUBMISSION_ID = c.SUBMISSION_ID
        AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE)
    WHERE c.CODENAME = 'Terminus 3.0'
    -- WIN stays in the partition: a submission can appear in both CUR and PREV.
    QUALIFY ROW_NUMBER() OVER (PARTITION BY c.WIN, c.SUBMISSION_ID
                               ORDER BY v.UPDATED_AT DESC) = 1
  )
  WHERE NULLIF(TRIM(RAW_LABEL), '') IS NOT NULL
)
-- A -- the PERSON, frozen at allocation
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'A_ALLOC' AS METHOD, f.DOMAIN AS RAW_LABEL
FROM MS_T7_COHORT_W c
JOIN ALL_POST_ALLOCATION_FUNNEL f
     ON LOWER(f.EC_EMAIL) = c.EMAIL
    AND LOWER(f.PROJECT)  = LOWER(c.CODENAME)
WHERE NULLIF(TRIM(f.DOMAIN), '') IS NOT NULL

UNION
-- B -- the TASK, tagged by the project team. Column is TAG, not NAME.
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'B_TASKTAG', t.TAG
FROM MS_T7_COHORT_W c
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.TASK_TAG) t
     ON t.TASK_ID = c.INPUT_TASK_ID
    AND t.TAG_TYPE_ENUM = 'REQUIRED'
    AND NOT COALESCE(t._FIVETRAN_DELETED, FALSE)
WHERE NULLIF(TRIM(t.TAG), '') IS NOT NULL

UNION
-- C -- what the EC PICKED while working. Nested objects usually have no top-level
-- "name", so the coalesce chain is required; a bare val:name silently returns 0 rows.
-- ⭐ 2026-11-16 (Matt): Mojave FIG. The form's Topic is one combined "French, Italian, and German" while the
-- plan asks per language (French (Français) / German (Deutsch) / Italian (Italiano)), so every FIG submitter was
-- unplaceable and the three rows read 0. The language lives one level down in Topic.Subtopic ("German History",
-- "Germanic Linguistics", "Francophone Studies", "Italian Renaissance" ...). For Mojave FIG ONLY, emit
-- "French, Italian, and German - <language>"; 03 step 3y9 maps the three labels EXACT. Every other project and
-- every other Mojave topic keeps the Topic name unchanged. A subtopic with no language prefix (one "Yiddish
-- Studies" EC, May) passes through as-is and stays unplaced.
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'C_FORM',
       CASE WHEN c.CODENAME = 'Mojave'
             AND el.VALUE:"Topic":name::STRING ILIKE 'French%Italian%German%'
            THEN 'French, Italian, and German - ' ||
                 CASE WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE ANY ('French%', 'Francophone%') THEN 'French'
                      WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE 'German%'  THEN 'German'
                      WHEN el.VALUE:"Topic":"Subtopic":name::STRING ILIKE 'Italian%' THEN 'Italian'
                      ELSE COALESCE(el.VALUE:"Topic":"Subtopic":name::STRING, '(no subtopic)') END
       ELSE COALESCE(el.VALUE:"Field":name::STRING,  el.VALUE:"Topic":name::STRING,
                el.VALUE:"Domain":name::STRING, el.VALUE:name::STRING,
                el.VALUE::STRING) END
FROM MS_T7_COHORT_W c
JOIN MS_T7_FORMKEYS k ON k.CODENAME = c.CODENAME
JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
     ON v.SUBMISSION_ID = c.SUBMISSION_ID
    AND v.VERSION_SOURCE_ENUM = 'SUBMISSION'
    AND NOT COALESCE(v._FIVETRAN_DELETED, FALSE),
     LATERAL FLATTEN(input => IFF(TYPEOF(GET(v.DATA, k.FKEY)) = 'ARRAY',
                                  GET(v.DATA, k.FKEY),
                                  ARRAY_CONSTRUCT(GET(v.DATA, k.FKEY)))) el
WHERE NULLIF(TRIM(COALESCE(el.VALUE:"Field":name::STRING,  el.VALUE:"Topic":name::STRING,
                           el.VALUE:"Domain":name::STRING, el.VALUE:name::STRING,
                           el.VALUE::STRING)), '') IS NOT NULL

UNION
-- D -- which QUEUE they submitted into
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'D_PIPELINE', c.PROJECT_NAME
FROM MS_T7_COHORT_W c
WHERE NULLIF(TRIM(c.PROJECT_NAME), '') IS NOT NULL

UNION
-- E -- platform SKILL tags on the person. Displayed only; it is not the chosen method for
-- any project, so the person-grain join here cannot move a published number.
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'E_SKILL',
       COALESCE(NULLIF(TRIM(d.DOMAIN_LEVEL_1), ''), NULLIF(TRIM(d.DOMAIN_LEVEL_0), ''))
FROM MS_T7_COHORT_W c
JOIN DAAS_WORK_ITEM_DOMAIN_MAP_TMP d
     ON d.USER_ID = c.USER_ID AND d.PROJECT_ID = c.PROJECT_ID
WHERE COALESCE(NULLIF(TRIM(d.DOMAIN_LEVEL_1), ''), NULLIF(TRIM(d.DOMAIN_LEVEL_0), '')) IS NOT NULL

UNION
-- F -- a CREDENTIAL on the person, not the work. Role tags dropped. Expands hard: people
-- carry two, so Sequoia summed to 55 against 37 distinct.
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'F_USERTAG', ut.TAG
FROM MS_T7_COHORT_W c
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.USER_TAG) ut
     ON ut.USER_ID = c.USER_ID AND ut.PROJECT_ID = c.PROJECT_ID
    AND NOT COALESCE(ut._FIVETRAN_DELETED, FALSE)
WHERE NULLIF(TRIM(ut.TAG), '') IS NOT NULL
  AND LOWER(TRIM(ut.TAG)) NOT IN ('submitter','reviewer','adjudicator','ec_admin',
                                  'coding','trusted_reviewer','peer_coach')

UNION
-- G -- TERMINUS task_category, read across all version sources. See the tcat CTE above and
-- step 3j in 03 for why this is a separate method rather than a fix to C_FORM.
SELECT DISTINCT t.WIN, 'Terminus 3.0', t.USER_ID, 'G_TASKCAT', t.RAW_LABEL
FROM tcat t

UNION
-- G, blank arm -- an active EC with NO task_category anywhere in the window still has to
-- land somewhere, and Matt's rule is that blank counts as Coding. The rules engine only
-- ever sees ECs that produced a raw label, so the blank case needs a synthetic one;
-- '(no category)' is mapped to Coding by an EXACT rule in 03. LEFT JOIN rather than NOT
-- EXISTS: a correlated EXISTS over a LATERAL FLATTEN is an unsupported subquery in
-- Snowflake and fails to compile.
SELECT DISTINCT c.WIN, c.CODENAME, c.USER_ID, 'G_TASKCAT', '(no category)'
FROM MS_T7_COHORT_W c
LEFT JOIN tcat t ON t.WIN = c.WIN AND t.USER_ID = c.USER_ID
WHERE c.CODENAME = 'Terminus 3.0'
  AND t.USER_ID IS NULL;

-- ---------------------------------------------------------------------------- step 4d
-- Resolve raw labels to plan domains.
-- Precedence is EXACT -> ALL -> substring scan -> SYN, applied PER RAW LABEL: the first
-- tier that yields any match wins for that label, and within that tier every match is
-- kept. Keeping every match inside a tier is deliberate -- it is what lets a multi-valued
-- allocation string like "Mathematics, Physics, Engineering" count in all three.
CREATE OR REPLACE TABLE MS_T7_LABELMAP
  COMMENT = 'codename x method x raw_label -> plan_domain, with rule precedence resolved. Rebuilt 2026-08-14.'
AS
WITH lbl AS (
  SELECT DISTINCT CODENAME, METHOD, RAW_LABEL FROM MS_T7_LABELS_ALL_W
),
-- rules use E_SKILLTAG where the labels use E_SKILL; normalise so NOSCAN actually bites
r AS (
  SELECT CODENAME, IFF(METHOD = 'E_SKILLTAG', 'E_SKILL', METHOD) AS METHOD,
         RULE_TYPE, PATTERN, PLAN_DOMAIN
  FROM MS_DOMAIN_RULES
),
cand AS (
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 1 AS PRIO
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.METHOD = l.METHOD
   AND r.RULE_TYPE = 'EXACT'
   AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL

  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 2
  FROM lbl l JOIN r ON r.CODENAME = l.CODENAME AND r.METHOD = l.METHOD
   AND r.RULE_TYPE = 'ALL'
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL

  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, p.PLAN_DOMAIN, 3
  FROM lbl l
  JOIN MS_PLAN_DOMAINS_T7 p ON p.CODENAME = l.CODENAME
  WHERE LOWER(l.RAW_LABEL) LIKE '%' || LOWER(p.PLAN_DOMAIN) || '%'
    AND NOT EXISTS (SELECT 1 FROM r n
                    WHERE n.CODENAME = l.CODENAME AND n.METHOD = l.METHOD
                      AND n.RULE_TYPE = 'NOSCAN')

  UNION ALL
  SELECT l.CODENAME, l.METHOD, l.RAW_LABEL, r.PLAN_DOMAIN, 4
  FROM lbl l JOIN r ON (r.CODENAME = l.CODENAME OR r.CODENAME = '*')
                   AND (r.METHOD   = l.METHOD   OR r.METHOD   = '*')
   AND r.RULE_TYPE = 'SYN'
   AND LOWER(TRIM(r.PATTERN)) = LOWER(TRIM(l.RAW_LABEL))
  WHERE NULLIF(r.PLAN_DOMAIN, '') IS NOT NULL
)
SELECT DISTINCT CODENAME, METHOD, RAW_LABEL, PLAN_DOMAIN
FROM cand
QUALIFY PRIO = MIN(PRIO) OVER (PARTITION BY CODENAME, METHOD, RAW_LABEL);

CREATE OR REPLACE TABLE MS_T7_RESOLVED_ALL_W
  COMMENT = 'EC x plan domain per window and method, all seven methods. Expanded: an EC touching two domains counts in both.'
AS
SELECT DISTINCT l.WIN, l.CODENAME, l.USER_ID, l.METHOD, m.PLAN_DOMAIN
FROM MS_T7_LABELS_ALL_W l
JOIN MS_T7_LABELMAP m
  ON m.CODENAME = l.CODENAME AND m.METHOD = l.METHOD AND m.RAW_LABEL = l.RAW_LABEL;

-- ⚠ 2026-09-15: A "PRIMARY DOMAIN" TABLE (MS_T7_PRIMARY_W) BRIEFLY LIVED HERE AND WAS REMOVED.
-- It assigned each EC to one domain so the actives would sum to the distinct headcount (622
-- rather than Terminus's 1,069 expanded rows), on the theory that the ramp plan counts distinct
-- people. It does not. Matt, 2026-09-15: the plan's per-domain EC ask is how many people need to
-- be SUBMITTING IN THAT DOMAIN, so an EC submitting in Coding, Hardware and Science serves three
-- separate asks and belongs in all three rows. Expanded actives are the correct comparison and
-- MS_T7_RESOLVED_ALL_W already produces them. Do not reintroduce a de-duped actives number.

-- ---------------------------------------------------------------------------- step 4e
-- The chosen-method slice -- the column the tracker actually reads.
CREATE OR REPLACE TABLE MS_T7_RESOLVED_W
  COMMENT = 'MS_T7_RESOLVED_ALL_W narrowed to each project chosen method (MS_CHOSEN_METHOD).'
AS
SELECT r.*
FROM MS_T7_RESOLVED_ALL_W r
JOIN MS_CHOSEN_METHOD cm
  ON cm.CODENAME = r.CODENAME
 AND IFF(cm.METHOD = 'E_SKILLTAG', 'E_SKILL', cm.METHOD) = r.METHOD;

-- ---------------------------------------------------------------------------- step 4f
-- Keep the un-suffixed names pointing at the current window so anything downstream that
-- referenced MS_T7_COHORT / _LABELS_ALL / _RESOLVED_ALL / _RESOLVED still works.
CREATE OR REPLACE TABLE MS_T7_COHORT      AS SELECT * EXCLUDE WIN FROM MS_T7_COHORT_W      WHERE WIN = 'CUR';
CREATE OR REPLACE TABLE MS_T7_LABELS_ALL  AS SELECT * EXCLUDE WIN FROM MS_T7_LABELS_ALL_W  WHERE WIN = 'CUR';
CREATE OR REPLACE TABLE MS_T7_RESOLVED_ALL AS SELECT * EXCLUDE WIN FROM MS_T7_RESOLVED_ALL_W WHERE WIN = 'CUR';
CREATE OR REPLACE TABLE MS_T7_LABELS      AS
  SELECT l.* EXCLUDE WIN FROM MS_T7_LABELS_ALL_W l
  JOIN MS_CHOSEN_METHOD cm ON cm.CODENAME = l.CODENAME
   AND IFF(cm.METHOD='E_SKILLTAG','E_SKILL',cm.METHOD) = l.METHOD
  WHERE l.WIN = 'CUR';
CREATE OR REPLACE TABLE MS_T7_RESOLVED    AS SELECT * EXCLUDE WIN FROM MS_T7_RESOLVED_W   WHERE WIN = 'CUR';

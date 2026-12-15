-- =====================================================================================
-- Tracker refresh, step 11: FIX THE FUNNEL rather than work around it.
--
-- Matt's question: "when you say the funnel's first_submitted_at is unusable, what do you
-- mean? Can we include an update to the funnel as part of the build?"
--
-- The column is not conceptually broken. ALL_POST_ALLOCATION_FUNNEL derives it by joining
-- allocated ECs to platform activity THROUGH `STRATEGY.SUPPLY_PROJECT_SCOPE`, a
-- HAND-MAINTAINED tab -> platform-project map. Where a tab has no scope rows, every EC on
-- it reads as never-submitted -- not because they never worked, but because nothing is
-- mapped. STRATEGY.SUPPLY_SCOPE_COVERAGE_V says so directly:
--
--   Agents Exam (= Asimov)          560 alloc rows, 0 scope rows   NO_PLATFORM_PROJECT
--   Suite Life                      487 alloc rows, 0 scope rows   NEEDS_RULE (1 candidate)
--   Sage (= Library Design Bench)    29 alloc rows, 0 scope rows   NO_PLATFORM_PROJECT
--   Sequoia Screened              3,782 alloc rows, 0 scope rows   NO_PLATFORM_PROJECT
--
-- Asimov and Suite Life DO have platform projects with real assignments, so they are a
-- missing-map problem and are fixed here. Sage genuinely has no platform project. Sequoia
-- Screened is a screening pool and must stay unmapped.
--
-- ⚠ SUPPLY_PROJECT_SCOPE is deliberately never rebuilt by CTAS -- that would discard the
-- hand-set EXCLUDE_REASON / IS_GATE exceptions. Add rows by INSERT only.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- ---------------------------------------------------------------------------- step 11a
-- ASIMOV. Ten pipelines named "[Asimov - <domain>] Workflows / Documents / Database".
-- All are production surfaces of the same engagement; none is a gate.
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT
    'Agents Exam', p.NAME, p.PROJECT_ID, 'Agents Exam', 'TBC',
    COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID), NULL, FALSE, FALSE,
    NULL, NULL, TRUE
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME ILIKE '[Asimov%'
  AND NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID
                    AND s.TAB = 'Agents Exam')
GROUP BY p.NAME, p.PROJECT_ID;

-- ---------------------------------------------------------------------------- step 11b
-- SUITE LIFE. ⚠ The production pipeline is literally named "Senior_SWE_Test". The "test" is
-- the SWE-bench artefact being produced, NOT an assessment gate, so IS_GATE = FALSE and it
-- is IN_SCOPE. Any name-based %test% exclusion would drop the whole project -- which is
-- exactly what had been happening.
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT
    'Suite Life', p.NAME, p.PROJECT_ID, 'Senior SWE Bench', 'TBC',
    COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID), NULL, FALSE, FALSE,
    NULL, NULL, TRUE
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Senior_SWE_Test', 'Senior_SWE_Test_EC', 'Suite Life Production')
  AND NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID
                    AND s.TAB = 'Suite Life')
GROUP BY p.NAME, p.PROJECT_ID;

-- ---------------------------------------------------------------------------- step 11c
-- ⭐ 2026-09-23: HAZY, GUARDIAN, LUPINE had ZERO scope rows (SUPPLY_SCOPE_COVERAGE_V = NEEDS_RULE),
-- so the funnel read every allocated EC on those tabs as never-submitted. That made the measured
-- activation rate (2c) 0 and zeroed "From allocated (last 30d)" on their staffing plans -- Hazy
-- showed 29 allocated in the window but 0 expected from them. Same missing-map failure as Asimov
-- and Suite Life in 11a/11b. Pipelines are the same ones 03 maps for actives (steps 3i, 3k, 3m).
-- Lupine: PRODUCTION only (Matt, 2026-09-23) -- the calibration pipeline is a gate, not delivery.
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT
    v.TAB, p.NAME, p.PROJECT_ID, v.TAB, 'TBC',
    COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID), NULL, FALSE, FALSE,
    NULL, NULL, TRUE
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Hazy', 'Hazy_Task_Completion_Human+AI'), ('Hazy', 'Hazy_Task_Completion_Human_Only'),
        ('Hazy', 'Hazy_Task_Creation'),            ('Hazy', 'Hazy_Task_Hardening'),
        ('Guardian', 'HC_Guardian_Prod_V4_qnYAB'), ('Guardian', 'HC_Guardian_Prod_qnYAB'),
        ('Lupine', 'LGL_Lupine_Production_qzYAD')) v (TAB, NAME)
  ON p.NAME = v.NAME
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID
                    AND s.TAB = v.TAB)
GROUP BY v.TAB, p.NAME, p.PROJECT_ID;

-- ---------------------------------------------------------------------------- step 11d
-- ⭐ 2026-09-25: 31 production pipelines created since 8/1 that were never added to scope
-- (the table was a one-time snapshot around 8/06; new codeword projects never got picked up).
-- Source: Matt's "Projects meeting all 4" list -- production, staffed by non-staff ECs, ramp
-- plan on file, not paused. Sheet 1RrsMAedi9_t5M5_hA3_X4EYOvsvqzoXNlr_YAKAeZjI, Projects tab.
-- Housebeat, Heartwood and Shasta had NO scope rows before this. Explicit IDs, not a rule.
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT
    v.TAB, p.NAME, p.PROJECT_ID, COALESCE(c.ENGAGEMENT_CODEWORD, v.TAB), COALESCE(c.CUSTOMER_NAME, 'TBC'),
    COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID), NULL, FALSE, FALSE,
    NULL, NULL, TRUE
FROM (SELECT * FROM VALUES
    ('Black Lodge', 'b71af5f6-3952-480b-a96f-5be61176ddf6'),
    ('Copperhead',  'b070f423-f061-4eef-bb26-4eb3445fd318'),
    ('Copperhead',  'f1c5669a-96df-4889-b3bd-281c42aef9b8'),
    ('Copperhead',  'eddc9996-0ff3-47ab-a799-7c7638587b7b'),
    ('Harborlight', '0831f80e-fa96-46eb-a221-4ec2e5489704'),
    ('Harborlight', '358784e5-a72a-491b-943d-2cd945657a05'),
    ('Harborlight', '054f0f3e-81fd-4781-a1bc-4e8659e1dbbf'),
    ('Harborlight', 'cb0c4929-77c7-468f-bfd3-403207aa1198'),
    ('Harborlight', '987ace46-03cc-41dd-a9db-5c40d2f1b8d6'),
    ('Harborlight', 'd6b9b4ba-cfb1-4f8b-a5c3-9820856ef62c'),
    ('Harborlight', '879e2d90-ed02-4a75-8cc9-571c249a7696'),
    ('Harborlight', '1afdba76-24ba-44e0-b7c1-8f19ec335945'),
    ('Harborlight', '7bcc764d-67d8-4d2e-bcca-adc7fc435cf2'),
    ('Harborlight', 'b8131baa-893f-4860-a725-881e4ab55a14'),
    ('Harborlight', '9f2908ed-3ea5-4dc4-9ce8-67d3165b8f10'),
    ('Harborlight', '669297f7-ea8d-43df-912b-e3a748276db8'),
    ('Harborlight', 'bfad487f-30cf-4f39-b516-4b31eb213291'),
    ('Harborlight', '6da0fafb-7fdc-4677-ae00-edd411158895'),
    ('Harborlight', '7ea650db-13de-4137-b5ce-e111670974ff'),
    ('Harborlight', '200ea186-c043-4319-b0fa-2cc697b58aa4'),
    ('Harborlight', 'fb4e04e1-6b46-4fd2-9a81-7755bf500e46'),
    ('Harborlight', '000a519e-c1f0-43e7-b652-3929a844fc15'),
    ('Harborlight', '263d9a70-dc22-43a7-bcc7-af55248a71b9'),
    ('Harborlight', '488c1134-66cf-40af-bac8-c14fc7c55e10'),
    ('Harborlight', '3c399606-5dda-435c-b0db-fe2e60351fa3'),
    ('Heartwood',   'ab57b492-0abd-45b3-b683-eb89d6b8134a'),
    ('Housebeat',   '1f1c3296-0100-40ca-89ba-9653cb31bff3'),
    ('Housebeat',   '3ea85623-c1f5-457d-bf3c-53f29eeb8806'),
    ('Housebeat',   '9613c7bb-25cd-4c8f-bd46-92c821ceb75b'),
    ('Housebeat',   'c329ae80-4e86-4c39-9812-a7f7288822ec'),
    ('Shasta',      '71706c76-671c-4c4e-8b1a-5fa2f4e7622e')) v (TAB, PROJECT_ID)
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
  ON p.PROJECT_ID = v.PROJECT_ID AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
LEFT JOIN SNORKEL_DB.STRATEGY.PROJECT_ENGAGEMENT_CUSTOMER_V c ON c.PROJECT_ID = p.PROJECT_ID
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID
                    AND s.TAB = v.TAB)
GROUP BY v.TAB, p.NAME, p.PROJECT_ID, c.ENGAGEMENT_CODEWORD, c.CUSTOMER_NAME;

-- ---------------------------------------------------------------------------- step 11d2
-- ⭐ 2026-10-18, Matt: crosswalk AND scope for the week's new ramp plans (03 step 3x). MUST run before 11e:
-- 11e (1) would otherwise file each pipeline under TAB = its tracker codename, and the funnel matches scope
-- on the ALLOCATION label (ALL_POST_ALLOCATION_FUNNEL.PROJECT), which is not the codename for these:
--   * Abridge -- all 685 Airtable allocations sit under the Airtable project 'Harborlight', so the new Abridge
--     pipelines join the Harborlight tab (the moved Nursing CDS / Hem-Onc / GP V36-calibration rows are there).
--   * the rest have no Airtable codename, so the funnel labels them '[Airtable] <external name>' (Rhea alone
--     has one). ⚠ If Delivery gives one a codename in Airtable, its label changes and this row must follow.
-- The GP V36 calibration row is switched off by 11e (2) as GATE_PER_TRACKER (04 excludes it by name).
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT v.TAB, p.NAME, p.PROJECT_ID, COALESCE(c.ENGAGEMENT_CODEWORD, v.TAB),
       COALESCE(c.CUSTOMER_NAME, 'TBC'), COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID),
       NULL, FALSE, FALSE, NULL, NULL, TRUE
FROM (SELECT * FROM VALUES
        ('Harborlight', '8439ce04-f5e3-4573-b6bf-2f1f94b5d222'),   -- HC_Harborlight_GPV36_HPI_Note_Comparison_HhYAL
        ('Harborlight', '6476c9ce-05ad-4694-9335-af319c390b87'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR
        ('Harborlight', '9d2fc81a-b452-4004-bd31-ac95e8ecc7de'),   -- HC_Beacon_V18_Retrieval_r3YAB
        ('[Airtable] [NVIDIA] MedicalReasoning Dataset (DaaS POV)', '62933f95-716f-4643-be09-30f32db86286'),
        ('[Airtable] [Hark] - O04 - BDD - Video VQA',               '0c1e45d4-fbdc-4f46-91bd-92fbb75e500c'),
        ('[Airtable] [(Internal) Snorkel DaaS] LOCUS [OBG]',        'bfa6317b-9e7d-4f84-b9fd-bf799fb03a06'),
        ('[Airtable] [(Internal) Snorkel DaaS] LOCUS [OBG]',        '5c360641-b899-4284-af93-2500e43ddea1'),
        ('Rhea - Radiology Annotations',                            '0c95b8eb-341c-43d8-9002-41e2092e7df1')
     ) v (TAB, PROJECT_ID)
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
  ON p.PROJECT_ID = v.PROJECT_ID AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
LEFT JOIN SNORKEL_DB.STRATEGY.PROJECT_ENGAGEMENT_CUSTOMER_V c ON c.PROJECT_ID = p.PROJECT_ID
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID)
GROUP BY v.TAB, p.NAME, p.PROJECT_ID, c.ENGAGEMENT_CODEWORD, c.CUSTOMER_NAME;

-- Same stale-name trap as 03 step 3x: scope stored the GP V36 calibration pipeline under its pre-10/15 name, so
-- 11e (2)'s '%calibration%' gate test could never fire on it. Refresh the name; 11e (2) then switches it off.
UPDATE SUPPLY_PROJECT_SCOPE s SET PROJECT_NAME = p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.PROJECT_ID = s.PROJECT_ID AND s.PROJECT_ID = '4259ac9e-d4ac-4143-b829-4f839d331e7f' AND s.PROJECT_NAME <> p.NAME;

-- ---------------------------------------------------------------------------- step 11d3
-- ⭐ 2026-10-20, Matt: Lupine and Lullaby are two projects (03 step 3y). 11e (1) filed the five Lullaby
-- 4DYAT pipelines under TAB 'Lupine' on 10/12, and it never moves an existing row. The funnel has its own
-- 'Lullaby' allocation label (57 allocations vs 116 'Lupine'), so the pipelines go there; otherwise Lullaby's
-- allocated ECs read as never activated and Lupine's are credited with Lullaby work.
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Lullaby', ENGAGEMENT_CODEWORD = 'Lullaby'
WHERE TRIM(TAB) = 'Lupine'
  AND PROJECT_NAME IN ('LGL_Lullaby_Production_xsmall_4DYAT', 'LGL_Lullaby_Production_small_4DYAT',
                 'LGL_Lullaby_Production_medium_4DYAT', 'LGL_Lullaby_Production_large_4DYAT',
                 'LGL_Lullaby_Production_xlarge_4DYAT');

-- ---------------------------------------------------------------------------- step 11d4
-- ⭐ 2026-10-22, Matt: "make sure supply scope is synced up as such too". The Airtable project behind NVIDIA
-- MedReasoning now carries the codename 'Node', so the funnel labels its allocations 'Node' (924 rows on 10/22),
-- not '[Airtable] [NVIDIA] MedicalReasoning Dataset (DaaS POV)' (11d2's TAB). 11e never re-tabs, so move it here
-- or every MedReasoning allocation reads as never activated.
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Node', ENGAGEMENT_CODEWORD = 'Node'
WHERE PROJECT_ID = '62933f95-716f-4643-be09-30f32db86286'   -- HC-Node-Production-Medreasoning
  AND TAB <> 'Node';
-- Same for Hark VQA: its Airtable project is now 'Arrakis' and the funnel files its 447 allocations there.
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Arrakis', ENGAGEMENT_CODEWORD = 'Arrakis'
WHERE PROJECT_ID = '0c1e45d4-fbdc-4f46-91bd-92fbb75e500c'   -- Hark VQA Production
  AND TAB <> 'Arrakis';

-- ---------------------------------------------------------------------------- step 11d5
-- ⭐⭐ 2026-10-29, Matt (Nina DM): the pipelines 03 step 3y3 crosswalked, filed under the FUNNEL's allocation label
-- (11e (1) would file them under the codename, which is not the label for these):
--   arrakis_qa_production -> 'Arrakis' (Hark's Airtable codename), Beacon Stage_1b/_2 -> 'Harborlight' (11d2),
--   HC-Nodule-Int -> 'Node' (11d4). Guardian v2 and Viper take 11e's default (label = codename).
-- And four Airtable projects whose allocation label had drifted from the tracker codename. The funnel reads this
-- override when it builds (before the chain), so a change here lands in the NEXT funnel build:
--   [Meta] O33 OSWorld 2.0 Pilot (Copperhead v10, 683 allocations) -> 'Copperhead'. ⚠ Copperhead is A_ALLOC: its
--   actives are placed by the allocation's discipline, so without this every v10 EC is unplaceable.
--   [Zencastr] O01 (codename 'Zipper') -> 'Zencastr Audio'; KORA Bench (codename 'Kiwifruit') -> 'Kora';
--   [TML] O05 Video Annotation -> 'TML Video-MME-v2'.
MERGE INTO AIRTABLE_PROJECT_TAB_OVERRIDE o
USING (SELECT * FROM VALUES
  ('recK9STNjoixAoJ2s', '[Meta] - O33 - SDS - OSWorld 2.0 (OBG) - Pilot', 'Copperhead',
   '2026-10-29 Matt: Copperhead v10 pilot filed as a new Airtable project; tracker codename Copperhead'),
  ('reca47yVqMM2UraJ9', '[Zencastr] - O01 - BDD - Audio Transcription and Labeling', 'Zencastr Audio',
   '2026-10-29 Matt: Airtable codename Zipper; tracker codename Zencastr Audio'),
  ('rec1z1pL9fQ26m09v', '[(Internal) Snorkel DaaS] KORA Bench [OBG]', 'Kora',
   '2026-10-29 Matt: Airtable codename Kiwifruit; tracker codename Kora'),
  ('recFAIBtNppWWKWQ2', '[TML] - O05 - BDD - Video Annotation', 'Telemanus',   -- was 'TML Video-MME-v2' (11d10)
   '2026-10-29 Matt: TML plan [TML] Video-MME-v2 (DaaS POV); tracker codename TML Video-MME-v2')
  AS t(AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE)) v
ON o.AT_PROJECT_ID = v.AT_PROJECT_ID
WHEN NOT MATCHED THEN INSERT (AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE, ADDED_AT)
  VALUES (v.AT_PROJECT_ID, v.AT_PROJECT_NAME, v.TAB, v.NOTE, CURRENT_TIMESTAMP());

INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT v.TAB, p.NAME, p.PROJECT_ID, COALESCE(c.ENGAGEMENT_CODEWORD, v.TAB),
       COALESCE(c.CUSTOMER_NAME, 'TBC'), COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID),
       NULL, FALSE, FALSE, NULL, NULL, TRUE
FROM (SELECT * FROM VALUES
        ('Arrakis',     '67a6b7da-e1d0-4fb0-8689-f7da408c3bce'),   -- arrakis_qa_production
        ('Harborlight', '0eda784e-d8f0-4b0c-9415-77edddc6e7b3'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR_Stage_1b
        ('Harborlight', '0afa63d7-7103-4e05-972b-ef2e7f376e79'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR_Stage_2
        ('Harborlight', '2e007ffc-046d-4c02-bb22-5c9f053327a6'),   -- HC_Beacon_V18_Retrieval_r3YAB_Stage_1b
        ('Harborlight', '18af5e7b-445d-477e-8d1f-b46deab55d29'),   -- HC_Beacon_V18_Retrieval_r3YAB_Stage_2
        ('Node',        '8e0c0854-8d19-4513-b205-1752c72140d4')    -- HC-Nodule-Int
     ) v (TAB, PROJECT_ID)
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
  ON p.PROJECT_ID = v.PROJECT_ID AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
LEFT JOIN SNORKEL_DB.STRATEGY.PROJECT_ENGAGEMENT_CUSTOMER_V c ON c.PROJECT_ID = p.PROJECT_ID
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID)
GROUP BY v.TAB, p.NAME, p.PROJECT_ID, c.ENGAGEMENT_CODEWORD, c.CUSTOMER_NAME;

-- ---------------------------------------------------------------------------- step 11d6
-- ⭐ 2026-11-09, Matt: allocation labels that match no scope TAB, so assigned -> activated dropped their ECs:
--   [TML] Video-MME-v2 (DaaS POV) (Airtable codename 'Telemanus', 160 allocations 10/30) -> 'TML Video-MME-v2'
--     (the 10/29 override covered only the older O05 record recFAIBtNppWWKWQ2).
--   [Snorkel AI] Terminal Bench (no codename, resolved UNRESOLVED; 10 allocations, all tagged on its pipeline)
--     -> 'Terminal Engineering (Google)'.
-- Rhea: the funnel labels its 19 allocations 'Rhea' but its scope row sat under 'Rhea - Radiology Annotations';
-- re-tabbed to the label (the Arrakis / Node pattern) -- 11e never moves an existing row.
MERGE INTO AIRTABLE_PROJECT_TAB_OVERRIDE o
USING (SELECT * FROM VALUES
  ('recVh08bsdDmsQ1FE', '[TML] Video-MME-v2 (DaaS POV)', 'Telemanus',   -- was 'TML Video-MME-v2' (11d10)
   '2026-11-09 Matt: Airtable codename Telemanus, tracker codename TML Video-MME-v2'),
  ('reck8B5xlOSgIhc0F', '[Snorkel AI] Terminal Bench', 'Terminal Engineering (Google)',
   '2026-11-09 Matt: no Airtable codename, tracker codename Terminal Engineering (Google)')
  AS t(AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE)) v
ON o.AT_PROJECT_ID = v.AT_PROJECT_ID
WHEN NOT MATCHED THEN INSERT (AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE, ADDED_AT)
  VALUES (v.AT_PROJECT_ID, v.AT_PROJECT_NAME, v.TAB, v.NOTE, CURRENT_TIMESTAMP());

UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Rhea'
WHERE PROJECT_ID = '0c95b8eb-341c-43d8-9002-41e2092e7df1'   -- Project Rhea V1
  AND TAB <> 'Rhea';

-- ---------------------------------------------------------------------------- step 11d7
-- ⭐ 2026-11-16, Matt: '[Asimov - Business and Accounting] Workflow Creation' is ATLANTIC's pipeline (03 step 3y8).
-- 11e had added it under Asimov's tab 'Agents Exam'; the funnel labels Atlantic's 106 allocations 'Atlantic', so
-- re-tab it to the label (11e never moves an existing row).
-- ⭐ 2026-11-18 pm (Matt): Atlantic is folded into Asimov (03 step 3y8), so the tab is 'Asimov' -- the funnel label
-- the 106 allocations now carry via the 11d10 override.
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Asimov'
WHERE PROJECT_ID = '0fc2db15-2522-4302-9532-eddda4d39959'
  AND TAB <> 'Asimov';

-- ---------------------------------------------------------------------------- step 11d8
-- ⭐ 2026-11-16, Matt: Mojave FIG allocations made in Airtable (11/03+, RemoFirst French / German / Italian) sit on
-- '[Meta] - O15 - BDD - HEKA 2 Extension' (platform engagement Mojave), which the funnel labelled 'Knowledge
-- Project' -- not a scope TAB -- so Mojave showed no allocations after 9/11 and assigned -> activated missed them.
MERGE INTO AIRTABLE_PROJECT_TAB_OVERRIDE o
USING (SELECT * FROM VALUES
  ('receDLUOnoSGjfkdn', '[Meta] - O15 - BDD - HEKA 2 Extension', 'Mojave',
   '2026-11-16 Matt: funnel labelled it Knowledge Project; platform engagement Mojave, tracker codename Mojave')
  AS t(AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE)) v
ON o.AT_PROJECT_ID = v.AT_PROJECT_ID
WHEN NOT MATCHED THEN INSERT (AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE, ADDED_AT)
  VALUES (v.AT_PROJECT_ID, v.AT_PROJECT_NAME, v.TAB, v.NOTE, CURRENT_TIMESTAMP());

-- ---------------------------------------------------------------------------- step 11d9
-- ⭐ 2026-11-18, Matt: EK_Nile_KnowledgeExam moves from 'Other' to Nile (03 step 3y10). 11e had filed it under TAB
-- 'Other' and never moves an existing row, so re-tab it here.
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Nile'
WHERE PROJECT_ID = '35db4b4e-ccd4-4f2b-b7ef-07018a8759fa'
  AND TAB <> 'Nile';
-- Same day: Atlantic's '[Asimov - Business and Accounting] Workflow Review' (03 step 3y10) was filed by 11e under
-- Asimov's tab 'Agents Exam' (the 11d7 shape). Re-tab to the funnel label ('Asimov' since 11/18 pm; was 'Atlantic').
UPDATE SUPPLY_PROJECT_SCOPE
SET TAB = 'Asimov'
WHERE PROJECT_ID = '302328ba-08fc-4279-a70e-a4bedbee0d1c'
  AND TAB <> 'Asimov';

-- ---------------------------------------------------------------------------- step 11d10
-- ⭐⭐ 2026-11-18 pm, Matt (after talking with Robert): TML Video-MME-v2 -> Telemanus, Atlantic -> Asimov (03 3y11).
-- The funnel's allocation LABEL must equal the scope TAB and, for A_ALLOC (04), the tracker codename. So:
--   1. Airtable label overrides: both TML records (11d5, 11d6) now label 'Telemanus'; Agents' Last Exam [OBG]
--      (Airtable group 'Atlantic', 106 allocations on 11/12) labels 'Asimov'. MERGE above only INSERTS, hence UPDATE.
--   2. Scope rows filed under the old tabs move to the new ones (11e never moves an existing row).
-- The funnel reads the override when it builds, BEFORE the chain: run SP_REFRESH_ALL_POST_ALLOCATION_FUNNEL after.
UPDATE AIRTABLE_PROJECT_TAB_OVERRIDE
SET TAB = 'Telemanus', NOTE = NOTE || ' | 2026-11-18 pm Matt: codename TML Video-MME-v2 -> Telemanus'
WHERE AT_PROJECT_ID IN ('recFAIBtNppWWKWQ2', 'recVh08bsdDmsQ1FE') AND TAB <> 'Telemanus';
MERGE INTO AIRTABLE_PROJECT_TAB_OVERRIDE o
USING (SELECT * FROM VALUES
  ('recRiloBmGKmxwfhE', '[(Internal) Snorkel DaaS] Agents'' Last Exam [OBG]', 'Asimov',
   '2026-11-18 pm Matt: Airtable group Atlantic; Agents'' Last Exam [OBG] is Asimov')
  AS t(AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE)) v
ON o.AT_PROJECT_ID = v.AT_PROJECT_ID
WHEN MATCHED AND o.TAB <> v.TAB THEN UPDATE SET TAB = v.TAB, NOTE = v.NOTE
WHEN NOT MATCHED THEN INSERT (AT_PROJECT_ID, AT_PROJECT_NAME, TAB, NOTE, ADDED_AT)
  VALUES (v.AT_PROJECT_ID, v.AT_PROJECT_NAME, v.TAB, v.NOTE, CURRENT_TIMESTAMP());
UPDATE SUPPLY_PROJECT_SCOPE SET TAB = 'Telemanus', ENGAGEMENT_CODEWORD = 'Telemanus'
WHERE TRIM(TAB) = 'TML Video-MME-v2';
UPDATE SUPPLY_PROJECT_SCOPE SET TAB = 'Asimov'
WHERE TRIM(TAB) = 'Atlantic';

-- ---------------------------------------------------------------------------- step 11e
-- ⭐⭐ 2026-09-27, Matt: "I want us to remember to try to keep these in sync when we make changes ...
-- make sure the supply scope has the same pipelines as xwalk." Remembering is what failed: 11a-11d
-- and 03's 3a-3p were each hand lists, and on 9/27 the two maps disagreed on 21 tracker pipelines
-- missing from scope (Geranium-Refinement, 311 submitters in 30d, the big one) and on two GATES that
-- scope counted as activation (Rudder Agreement Calibration, 856 submitters in 30d; the Asimov
-- Workflows Assessment, 220) while the tracker excluded both. So this step makes MS_XW_F -- the
-- tracker's gate-filtered crosswalk, rebuilt in chain A, which runs before this chain -- the source
-- of truth for scope on every TRACKED codename, every night. Add a pipeline in 03; scope follows.
--
-- TAB = the codename. Every tracked codename that had a missing pipeline on 9/27 has a same-named
-- allocation tab, except Althea / Agrimony / Angelica / Aoraki, which have no allocation tab at all --
-- their rows keep the maps identical and are inert in the funnel (nothing to join on).

-- (1) ADD every crosswalked delivery pipeline scope does not know under ANY tab.
INSERT INTO SUPPLY_PROJECT_SCOPE
  (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME,
   ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE,
   PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
SELECT x.CODENAME, p.NAME, p.PROJECT_ID, COALESCE(c.ENGAGEMENT_CODEWORD, x.CODENAME),
       COALESCE(c.CUSTOMER_NAME, 'TBC'), COUNT(DISTINCT a.USER_ID), COUNT(a.ASSIGNMENT_ID),
       'SYNCED_FROM_XWALK', FALSE, FALSE, NULL, NULL, TRUE
FROM MS_XW_F x
JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
  ON p.PROJECT_ID = x.PROJECT_ID AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
LEFT JOIN SNORKEL_DB.STRATEGY.PROJECT_ENGAGEMENT_CUSTOMER_V c ON c.PROJECT_ID = p.PROJECT_ID
LEFT JOIN (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.ASSIGNMENT) a
       ON a.PROJECT_ID = p.PROJECT_ID AND NOT COALESCE(a._FIVETRAN_DELETED, FALSE)
WHERE NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = p.PROJECT_ID)
GROUP BY x.CODENAME, p.NAME, p.PROJECT_ID, c.ENGAGEMENT_CODEWORD, c.CUSTOMER_NAME;

-- (2) SWITCH OFF what the tracker has already ruled out. Only IN_SCOPE TRUE -> FALSE, with a reason,
-- so it is reversible and a human's exclusion is never touched. Two cases, both evidence-based:
--   GATE_PER_TRACKER  -- crosswalked, dropped by MS_XW_F, AND named like a gate (assess/quiz/calibration/
--                        trial/test/proposal; not deprecated, not clinical-trial). A gate is not
--                        delivery -- the Rudder rule. ⚠ This is the
--                        change that MOVES NUMBERS: passing Rudder's calibration or Asimov's workflows
--                        assessment stops counting as "activated" in the funnel.
--   NEVER_SUBMITTED   -- sits under a tracked codename's tab, is not crosswalked, and has never had a
--                        saved submission (test shells, "Discard project", archived copies). Inert
--                        either way; switched off so the two maps read the same.
-- ⚠ Deliberately NOT switched off: scope rows with REAL submission history that the crosswalk lacks
-- (HC_Beacon_*, pending Delivery's call on whether Beacon is Harborlight work; HC_Gale_WF2 on MedSim;
-- Rudder's Reflection Pairwise/Pointwise; Sentinel's Sr_SWE_Bench_Task_Reviews; Otter's
-- google_mle_archived). Dropping them would erase historical activation. Decide each by adding it to
-- 03 (it then stays in scope) or excluding it here by name -- never by leaving it to drift.
UPDATE SUPPLY_PROJECT_SCOPE s
SET IN_SCOPE = FALSE,
    EXCLUDE_REASON = CASE WHEN s.PROJECT_ID IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK)
                          THEN 'GATE_PER_TRACKER' ELSE 'NEVER_SUBMITTED' END
WHERE s.IN_SCOPE
  AND s.PROJECT_ID NOT IN (SELECT PROJECT_ID FROM MS_XW_F)
  AND (
        -- A GATE, not merely something MS_XW_F drops. MS_XW_F also drops '%deprecated%' -- harmless for a
        -- 7-day actives window, wrong for a funnel that reads ALL history (Harborlight Medical Coding V1,
        -- the old MedSim runs would lose their cohorts' activation). And '%trial%' catches
        -- 'Clinical-Trial-Match' (Harborlight GP-V32), the Asimov Clinical Trials false positive again.
        (s.PROJECT_ID IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK)
         AND s.PROJECT_NAME ILIKE ANY ('%assess%', '%quiz%', '%calibration%', '%trial%', '%test%', '%proposal%')
         AND NOT s.PROJECT_NAME ILIKE ANY ('%deprecated%', '%clinical%trial%', '%clinical-trial%'))
     OR (TRIM(s.TAB) IN (SELECT CODENAME FROM MS_PROJ_XWALK)
         AND s.PROJECT_ID NOT IN (SELECT PROJECT_ID FROM MS_PROJ_XWALK)
         AND NOT EXISTS (SELECT 1 FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) sb
                         JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v ON v.SUBMISSION_ID = sb.SUBMISSION_ID
                         WHERE sb.PROJECT_ID = s.PROJECT_ID AND v.VERSION_SOURCE_ENUM = 'SUBMISSION'))
      );

-- (2b) RE-ENABLE anything (2) switched off that the tracker has since re-admitted, so a decision made in
-- 03/04 flows back into scope instead of sticking. Only rows (2) itself switched off -- never a human's.
-- (Used once on 2026-09-27 for Rudder Agreement Calibration, which was then made a gate again the same
-- day; (2) switches it back off. Kept because re-admitting a pipeline in 03/04 must flow to scope.)
UPDATE SUPPLY_PROJECT_SCOPE s
SET IN_SCOPE = TRUE, EXCLUDE_REASON = 'READMITTED_BY_TRACKER'
WHERE NOT s.IN_SCOPE
  AND s.EXCLUDE_REASON IN ('GATE_PER_TRACKER', 'NEVER_SUBMITTED')
  AND s.PROJECT_ID IN (SELECT PROJECT_ID FROM MS_XW_F);

-- (3) THE CHECK. Published as a view so the digest and anyone else can read the residual drift. Empty
-- except for the held rows above is the healthy state; a NEW row here is a map someone changed on one
-- side only.
CREATE OR REPLACE VIEW SUPPLY_SCOPE_XWALK_DRIFT_V
  COMMENT = 'Tracked pipelines where MS_XW_F and SUPPLY_PROJECT_SCOPE disagree after 11e. Expected residue: scope rows with submission history the crosswalk lacks (held for a decision).'
AS
SELECT 'XWALK_NOT_IN_SCOPE' AS SIDE, x.CODENAME, x.NAME AS PROJECT_NAME, x.PROJECT_ID
FROM MS_XW_F x
-- no row at all; a row a human set IN_SCOPE=FALSE with a reason (the '-to-delete' / '(Copy)' shells) is a
-- decision, not drift
WHERE NOT EXISTS (SELECT 1 FROM SUPPLY_PROJECT_SCOPE s WHERE s.PROJECT_ID = x.PROJECT_ID)
UNION ALL
SELECT 'SCOPE_NOT_IN_XWALK', TRIM(s.TAB), s.PROJECT_NAME, s.PROJECT_ID
FROM SUPPLY_PROJECT_SCOPE s
WHERE s.IN_SCOPE
  AND TRIM(s.TAB) IN (SELECT CODENAME FROM MS_PROJ_XWALK)
  AND s.PROJECT_ID NOT IN (SELECT PROJECT_ID FROM MS_XW_F)
  -- only LIVE disagreement: a deprecated pipeline with 2025 history is a settled decision, not drift
  AND EXISTS (SELECT 1 FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) sb
              JOIN SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v ON v.SUBMISSION_ID = sb.SUBMISSION_ID
              WHERE sb.PROJECT_ID = s.PROJECT_ID AND v.VERSION_SOURCE_ENUM = 'SUBMISSION'
                AND v.CREATED_AT >= DATEADD(day, -30, CURRENT_DATE()));

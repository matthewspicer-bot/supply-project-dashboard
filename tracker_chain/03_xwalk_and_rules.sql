-- =====================================================================================
-- Tracker refresh, step 3: crosswalk + domain-rule maintenance.
--
-- The plans moved this week, so the RULES have to move with them. A plan domain that no
-- longer exists in MS_PLAN_DOMAINS_T7 does not error -- the actives silently resolve to a
-- domain with no plan row, the row reads 0, and the project falls to GREY or a fake RED.
-- Everything below is a response to a specific plan change found on 2026-08-14.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

-- ---------------------------------------------------------------------------- step 3a
-- ASIMOV joins the measured set. Its plan went from a single placeholder row
-- "(Agent's Last Exam)" = 24 to a real 41-domain breakdown (workbook edited 08-14 05:45),
-- and it has been tasking since at least 08-07 -- 6 pipelines live, 4 with submitters in
-- the window. It was a standing GREY because there was nothing to score it against;
-- there is now.
--
-- Its pipeline names carry the domain in a bracketed prefix, e.g.
-- "[Asimov - Clinical Imaging] Workflows", so D_PIPELINE is the natural method. The
-- Workflows / Documents / Database suffixes are three surfaces of the same domain.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Asimov', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME ILIKE '[Asimov%'
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Asimov', 'D_PIPELINE'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Asimov');

-- One EXACT rule per pipeline. Written as a join off PROJECT so a new
-- "[Asimov - X] Workflows" pipeline needs only a row in the seg->domain map below.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Asimov';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
WITH seg AS (
  SELECT * FROM VALUES
    -- ⭐ 2026-09-09: EXTENDED FROM 6 SEGMENTS TO ALL 17 THAT EXIST ON THE PLATFORM. Asimov runs
    -- one platform project per domain and carries the domain in the bracketed prefix, so every
    -- live segment can be mapped -- but only six were, which is why Asimov attributed 19 ECs
    -- against 43 submitters. Each target was checked against MS_PLAN_DOMAINS_T7 before adding;
    -- all 17 land on a real plan domain. '[Asimov - General] Workflows Assessment' has no segment
    -- row: it is a gate (04's '%assess%' filter drops it) -- Matt, 2026-09-27: "it's an assessment
    -- pipeline so those aren't production submissions".
    ('AI Eng + Research',        'AI Engineering & Research'),
    ('Accounting',               'Accounting & Enterprise Planning'),
    ('Analytics',                'Data & Analytics Engineering'),
    ('Cell + Bio Imaging',       'Cell & Biological Imaging'),
    ('Chemistry',                'Chemistry & Materials Computation'),
    ('Civil + Architecture',     'Civil, Architectural & Urban Design'),
    ('Clinical Imaging',         'Clinical Imaging & Oncology'),
    ('Clinical Trials',          'Clinical Operations & Trials'),
    ('Cybersecurity',            'Cybersecurity & Digital Forensics'),
    ('EdTech',                   'Learning & Educational Technology'),
    ('Electrical',               'Data Center Electrical & Cooling Systems Engineering'),
    ('Genomics + Bioinformatics','Genomics & Microbial Bioinformatics'),
    ('Mathematics',              'Mathematics & Operations Research'),
    ('Operations',               'Workforce, Project & Supply-Chain Operations'),
    ('Public Health',            'Public Health & Epidemiology'),
    ('Social Research',          'Quantitative & Qualitative Social Research'),
    ('Software',                 'Software & Cloud Engineering')
    AS t(SEG, PLAN_DOMAIN)
)
SELECT DISTINCT 'Asimov', 'D_PIPELINE', 'EXACT', p.NAME, s.PLAN_DOMAIN
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN seg s ON p.NAME ILIKE '[Asimov - ' || s.SEG || ']%'
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE);

-- The plan's other 35 domains carry no pipeline. Block the substring scan so an EC is
-- never scattered across them by an accidental name collision -- e.g. the plan has both
-- "Computational Physics" and "Quantum Computing", and a scan on "Software & Cloud
-- Engineering" would hit nothing while a looser one could hit several.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Asimov', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'A_ALLOC' METHOD UNION ALL SELECT 'B_TASKTAG' UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3b
-- SUITE LIFE joins the measured set.
-- ⚠ Its production pipeline is literally named "Senior_SWE_Test", so the standard
-- assessment/quiz/trial/TEST exclusion filter drops the whole project. That is why Suite
-- Life has never had an actives number despite a 113-EC plan and 5 submitters in the
-- window. The exclusion is on the word "test"; here "test" is the product (SWE-bench
-- style tests), not a gate. Carried in the crosswalk explicitly and re-included by
-- PROJECT_ID in step 4 so the name filter cannot drop it again.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Suite Life', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND (p.NAME IN ('Senior_SWE_Test', 'Senior_SWE_Test_EC', 'Suite Life Production'))
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3c
-- HARBORLIGHT gained a Pediatrics plan row (workbook edited 08-12 19:51; plan is now
-- Coding (CPT) 10 / Pediatrics 0 / Endocrinology 0, peak 75). The Pediatrics PIPELINE
-- already exists and had 6 submitters, but there was no rule for it, so those ECs
-- resolved nowhere. Add it.
-- ⚠ Leaving the two unplaceable pipelines alone on purpose: "Harborlight ICD-10
-- Benchmark" (37 ECs) and "HC_Harborlight_Medical_Calculators_V2_w5YAF" (23 ECs) resolve
-- to domains the current plan does not contain. That is the known "half its actives
-- cannot be placed" gap and it is a question for Delivery, not something to map away.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Harborlight', 'D_PIPELINE', 'EXACT',
       'HC_Harborlight_Pediatrics_V1_Note_Comparison_SPYA3', 'Pediatrics'
WHERE NOT EXISTS (
  SELECT 1 FROM MS_DOMAIN_RULES
  WHERE CODENAME = 'Harborlight' AND METHOD = 'D_PIPELINE'
    AND PATTERN = 'HC_Harborlight_Pediatrics_V1_Note_Comparison_SPYA3');

-- ---------------------------------------------------------------------------- step 3d
-- MOJAVE: the new workbook replaced 5 broad domains with 20 granular ones, and its form
-- vocabulary already matches them almost 1:1 (Economics Micro, Anthropology, History,
-- Sociology, Structural Biology, Music, Pharmaceutical Sciences ... all now real plan
-- rows). Mojave has NO EXACT rules -- it resolves by substring scan against its own plan
-- domain names -- so the new domains become scoreable with no rule changes at all.
-- The one mismatch is singular/plural.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Mojave', '*', 'SYN', 'Sports Science', 'Sports Sciences'
WHERE NOT EXISTS (
  SELECT 1 FROM MS_DOMAIN_RULES
  WHERE CODENAME = 'Mojave' AND RULE_TYPE = 'SYN' AND PATTERN = 'Sports Science');

-- ---------------------------------------------------------------------------- step 3e
-- BEECH: its plan stopped being a single "(samples)" row and briefly carried
-- Media 12 / Hardware 12 / Science 12 / Coding -25. The old rule mapped every Beech
-- pipeline row to "(samples)", a domain that no longer exists -- so Beech would have read
-- 0 against a need of 36. At the time, Beech's work was mapped to that plan's "Science" row.
-- ⭐ FIXED 2026-09-09: the plan was re-cut AGAIN and now carries one domain, literally named
-- "Bioinformatics" (need 29/wk) -- "Science" no longer exists on the plan at all. The old
-- Science mapping survived the re-cut and silently zeroed Beech's forecast pipeline (188
-- real allocations in the last 30 days were reading as 0). Since the plan domain now matches
-- the raw label verbatim, this is just an identity mapping, not a judgement call.
UPDATE MS_DOMAIN_RULES
   SET PLAN_DOMAIN = 'Bioinformatics'
 WHERE CODENAME = 'Beech' AND METHOD = 'D_PIPELINE' AND RULE_TYPE = 'ALL';

-- ---------------------------------------------------------------------------- step 3f
-- ⭐⭐ HARBORLIGHT, 2026-09-08. THE PLAN MOVED AND THE PIPELINES MOVED WITH IT, and for two
-- weeks nothing followed them. Harborlight read THREE submitters in 08-31..09-06 against a
-- plan of 21 Medical Coders + 1 Pulmonologist -- a deep RED that was pure crosswalk rot.
--
-- What actually happened: the re-filed 09-03 workbook replaced Coding (CPT)/Endocrinology/
-- Pediatrics with two domains, Medical Coders and Pulmonologists, and Delivery stood up six
-- new pipelines. Only two Harborlight pipelines were in MS_PROJ_XWALK, and neither is where
-- the work is now. Of ~150 submitters since 08-21, 3 were being counted.
--
-- ⚠ MS_PROJ_XWALK IS NOT REBUILT BY THIS REFRESH -- it is a persistent table that only ever
-- gets appended to, here and in step 3a. Every new pipeline for an existing project is
-- therefore invisible until someone adds it. That is the structural reason this went wrong;
-- it will go wrong again on the next project that re-tools, so check the unmapped-pipeline
-- list whenever a tracked project's actives fall off a cliff.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Harborlight', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('HC_Medical_Coding_V10_UTYA3',
                 'Harborlight_Medical_Coding_v8_Extended',
                 'HC_Harborlight_Medical_Coding_V11 Model Rationale Annotation',
                 'HC_Harborlight-GPV35-PBAP_HPI_NoteComparison_UfYAP',
                 'HC_Harborlight_Hospitalist_MD_1_Actionable_Feedback_abYAB',
                 'HC_Harborlight_Hospitalist_MD_2_Actionable_Feedback_abYAB',
                 'HC_Harborlight_Hospitalist_MD_3_Actionable_Feedback_abYAB',
                 'HC_Harborlight_Hospitalist_NP_1_Actionable_Feedback_77YAF',
                 'HC_Harborlight_Hospitalist_NP_2_Actionable_Feedback_77YAF',
                 'HC_Harborlight_Hospitalist_NP_3_Actionable_Feedback_77YAF',
                 'HC_Harborlight_Medical_Calculators_V3_uHYAX',
                 -- ⭐ 2026-09-14: the V10 coding pipeline has an _Extended twin that was
                 -- never mapped. Only 1 submitter in 09-07..09-13, which is exactly why it
                 -- was missed -- CHK_NEW_PIPELINES has a >=3 floor, so a pipeline can sit
                 -- below the alarm indefinitely. Same coding surface as its parent.
                 'HC_Medical_Coding_V10_UTYA3_Extended')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- The three coding surfaces all land on the plan's coding row. 'Medical Coders' is renamed
-- to 'Medical Coding (CPT)' in MS_PLAN_DOMAIN_RENAME (01), which is the rules-vocabulary
-- name the existing V8 rule already emits -- so plan side and actuals side meet on one
-- string rather than two that merely look alike.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Harborlight', 'D_PIPELINE', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
        ('HC_Medical_Coding_V10_UTYA3',                                  'Medical Coding (CPT)'),
        ('HC_Medical_Coding_V10_UTYA3_Extended',                         'Medical Coding (CPT)'),
        ('Harborlight_Medical_Coding_v8_Extended',                       'Medical Coding (CPT)'),
        ('HC_Harborlight_Medical_Coding_V11 Model Rationale Annotation', 'Medical Coding (CPT)'),
        -- The pulmonology note-comparison line. Named for the intake record that filed it
        -- ("Note Comparison Pulmonologists", 09-02), whose headcount is exactly the
        -- Pulmonologists row of the consolidated Harborlight plan.
        ('HC_Harborlight-GPV35-PBAP_HPI_NoteComparison_UfYAP',           'Pulmonologists')
      AS t(PATTERN, PLAN_DOMAIN)) v
WHERE NOT EXISTS (
  SELECT 1 FROM MS_DOMAIN_RULES r
  WHERE r.CODENAME = 'Harborlight' AND r.METHOD = 'D_PIPELINE' AND r.PATTERN = v.PATTERN);

-- ⚠ DELIBERATELY LEFT UNPLACEABLE, and this is the honest answer rather than a mapping
-- convenience. These pipelines are in the crosswalk (so their people count towards the
-- project) but resolve to no plan domain, because the live plan has no row for them:
--   Hospitalist MD 1/2/3 Actionable Feedback             -- no MD row in the plan, and no
--     submitters in the current window either. A hospitalist is not a pulmonologist;
--     folding them into Pulmonologists would invent coverage against a 1-EC plan row.
--     ⚠ The NP half of this group MOVED to step 3h below on 09-14 -- the plan grew a row
--     for them. Do not re-add them here.
--   HC_Harborlight_Medical_Calculators_V3_uHYAX          -- 10 submitters, no plan row.
--   Harborlight ICD-10 Benchmark / Corpus Benchmark      -- already mapped, but to
--     'ICD-10 Coding', a domain the re-filed plan dropped.
-- This is the long-standing "half its actives cannot be placed" gap, now larger and with a
-- named cause. It belongs in the commentary, not in a rule.

-- ---------------------------------------------------------------------------- step 3h
-- ⭐⭐ HARBORLIGHT NURSE PRACTITIONERS, 2026-09-14, Matt's call. The 09-12 intake added a
-- third domain row to the plan -- 'Nurse Practitioner (ideally Hospitalists with
-- Inpatient/discharge experience)', blank at $CMP_WK and 15 ECs from w/c 09-14 -- so the
-- three Hospitalist NP pipelines finally have a row they legitimately belong to. They have
-- been in MS_PROJ_XWALK since step 3f and carry 9 distinct submitters in 09-07..09-13.
--
-- This REVERSES the 09-08 decision for the NP half only, and the reason it is safe to
-- reverse is that the reason changed: on 09-08 there was no NP row and mapping them would
-- have invented coverage against Pulmonologists. There is now a row that names them.
-- The MD pipelines stay unplaceable -- still no MD row, and zero submitters this window.
--
-- ⚠ The plan is blank for these at $CMP_WK, not zero. Need-this-week must read blank (07
-- prints no plan figure rather than 0) or the row shows a fake full-headcount gap.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Harborlight', 'D_PIPELINE', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
        ('HC_Harborlight_Hospitalist_NP_1_Actionable_Feedback_77YAF', 'Nurse Practitioner'),
        ('HC_Harborlight_Hospitalist_NP_2_Actionable_Feedback_77YAF', 'Nurse Practitioner'),
        ('HC_Harborlight_Hospitalist_NP_3_Actionable_Feedback_77YAF', 'Nurse Practitioner')
      AS t(PATTERN, PLAN_DOMAIN)) v
WHERE NOT EXISTS (
  SELECT 1 FROM MS_DOMAIN_RULES r
  WHERE r.CODENAME = 'Harborlight' AND r.METHOD = 'D_PIPELINE' AND r.PATTERN = v.PATTERN);

-- ---------------------------------------------------------------------------- step 3g
-- ⭐ GERANIUM, 2026-09-08. Same failure mode, smaller blast radius: two live pipelines were
-- never added to MS_PROJ_XWALK. Geranium-Refinement alone had 86 submitters in the window
-- and none of them were being counted. Geranium resolves by B_TASKTAG, so no domain rules
-- are needed -- the tags already carry the NAICS vocabulary the plan uses.
-- Geranium-Reviewer-Assessment is left out on purpose: it is a gate, and step 4a's
-- assessment filter would drop it again anyway. Geranium-Refinement-Test1 likewise (%test%).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Geranium', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Geranium-Refinement', 'Geranium-Feedback')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3h
-- ⭐⭐ HOUSEBEAT AND BLACK LODGE JOIN THE MEASURED SET, 2026-09-08 (Matt).
-- Both were bare 'Housebeat?' / 'Blacklodge?' placeholder rows someone typed onto the
-- published roll-up on 8/26. See MS_RAMP_XW in 01 for the plan side; this is the actuals side.

-- ---- Black Lodge. One pseudo-domain (02 step 2c), so every pipeline maps to it. Six projects
-- carry the name across two work types (Research / VCED / VRED, Datapoints and Grading); some
-- were already in the crosswalk from an earlier pass, the Grading pair was not.
-- ⚠ ZERO submitters in 08-31..09-06 and nothing since 08-18, against a plan asking 20 ECs this
-- week and 29 at peak. That is a real RED, not a mapping gap -- these pipelines ARE mapped now,
-- so the number can be trusted. It is the first thing to raise on this project.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Black Lodge', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND (p.NAME ILIKE 'LGL-Black-Lodge%' OR p.NAME ILIKE 'Black Lodge %')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Black Lodge', 'D_PIPELINE'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Black Lodge');

DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Black Lodge';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
-- ⭐ 2026-09-21: the 09-20 plan is split into 11 practice areas (02 step 2c retired), but the
-- pipelines carry only work type, so every active lands on a label that matches NO plan row.
-- That is deliberate: 'coded but unplaceable' keeps the project scoreable (Rule 1) while the
-- roll-up caveat in 07 says the actives are understated. Do not map '*' onto one practice area.
SELECT 'Black Lodge', 'D_PIPELINE', 'ALL', '*', '(work type only - no practice-area signal)';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
-- ⭐ 2026-09-23: A_ALLOC is OUT of the NOSCAN list. On 9/21 every Black Lodge allocation read 'Law',
-- so scanning could only invent matches. The ' ECs - Black Lodge' tab (leading space -- the export
-- had been dropping it since 09-08) is now coded by practice area ("Civil Litigation; Employment"),
-- 81 ECs allocated in the last 30 days, so the substring scan places each EC on every practice area
-- its label names -- the standard multi-domain expansion. The pipeline side is unchanged.
SELECT 'Black Lodge', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---- Housebeat. Four live pipelines, named by TASK SIZE (Small / Medium / Large / XL), not by
-- domain -- so D_PIPELINE structurally cannot yield a plan domain here and picking it would
-- print a confident wrong answer. The only real domain signal is the ALLOCATION side, which
-- carries genuine legal domains, so A_ALLOC is the chosen method.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Housebeat', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME ILIKE 'LGL_Housebeat%'
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Housebeat', 'A_ALLOC'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Housebeat');

-- The allocation vocabulary and the plan vocabulary are close but not identical. Only the
-- unambiguous pairs are mapped; the rest are left to resolve nowhere ON PURPOSE.
-- ⚠ 'General Legal' (11 ECs, the single largest bucket) is NOT mapped to 'General Litigation'.
-- They are not the same thing -- one is a catch-all, the other is a named practice area -- and
-- folding the catch-all into the biggest planned domain would manufacture coverage exactly
-- where it is least checkable. Same reasoning as the Harborlight Hospitalist pipelines in 3f.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Housebeat';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Housebeat', 'A_ALLOC', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
        ('Privacy & Data Security', 'Privacy & Data Security'),
        ('Real Estate',             'Real Estate'),
        ('Taxation Law',            'Tax'),
        ('M&A',                     'M & A'),
        ('Corporate & M&A',         'M & A'),
        ('Litigation',              'General Litigation'),
        ('Litigation (General)',    'General Litigation'),
        ('Intellectual Property',   'Intellectual Property Litigation')
      AS t(PATTERN, PLAN_DOMAIN)) v;
-- Block the substring scan on every method: the plan's 14 domains share words freely
-- ('General Litigation' vs 'Intellectual Property Litigation', 'Capital Markets' vs 'Funds &
-- Asset Management'), so a loose scan would scatter one EC across several rows.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Housebeat', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'A_ALLOC' METHOD UNION ALL SELECT 'B_TASKTAG' UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'D_PIPELINE' UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3i
-- ⭐⭐ RUDDER JOINS THE MEASURED SET, 2026-09-11 (Matt). Plan side is 01 (MS_RAMP_XW) plus
-- 02 step 2d (the project-level pseudo-domain); this is the actuals side.
--
-- The crosswalk already held all six Rudder platform projects from an earlier pass, so this
-- is a no-op insert kept for the next pipeline Delivery stands up. One pseudo-domain means
-- every pipeline maps to it, exactly like Black Lodge.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Rudder', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME ILIKE 'Rudder %'
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Rudder', 'D_PIPELINE'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Rudder');

-- ⚠ A_ALLOC gets the pseudo-domain too, unlike Black Lodge, and deliberately. Rudder's
-- allocation tab carries 8,731 ECs across 12 free-text domain labels, and with a
-- single-domain plan every one of them belongs to that row -- so 'ALL' is the honest mapping
-- and it is what lets 08's pipeline columns (2b / 3a) see the project at all. Blocking the
-- scan on the other four methods keeps them reading n/a rather than a confident wrong answer.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Rudder';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Rudder', m.METHOD, 'ALL', '*', '(project level - no domain split)'
FROM (SELECT 'D_PIPELINE' METHOD UNION ALL SELECT 'A_ALLOC') m;
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Rudder', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- =====================================================================================
-- ⭐⭐ COPPERHEAD RE-TOOLED, 2026-09-14. It is NOT paused -- its work moved pipelines.
-- Matt: "Copperhead appears to be paused so we should move it to grey status." The tracker
-- did read zero, but the cause was this table, not the project. Evidence:
--   * 'Copperhead Repair Refine' (crosswalked) ran its LAST day 08-21 with 4 submitters.
--   * 'Copperhead Golden Asset' (NOT crosswalked) ran its FIRST day 08-21 with 3 submitters
--     and has tasked on 13 of the 14 days since, through 09-14. 10 submitters / 38
--     submissions all-time, plus 7 reviewers / 29 reviews.
--   * 'Copperhead Reconstruction' (NOT crosswalked) started 09-01, 3 submitters.
-- A same-day handover is a re-tool, not a pause. Greying it would have frozen a live project
-- out of the tracker on the strength of a mapping gap -- the Rainier failure again, and the
-- third time this exact shape has bitten (Rainier, Asimov Clinical Trials, now Copperhead).
-- With these three added Copperhead reads 5 active ECs in the CUR window (6 in PREV).
--
-- ⚠ 'Copperhead Golden Asset - KiCad' has ZERO submissions ever. Added anyway so the next
-- re-tool does not have to be discovered a second time; an empty pipeline costs nothing.
-- ⚠ None of the three trips the MS_XW_F gate filters (%assess%/%quiz%/%trial%/%test%/
-- %proposal%/%deprecated%), so they are admitted as delivery automatically. That is correct
-- here -- they are the direct successors of a delivery pipeline -- but check it stays true.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Copperhead', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Copperhead Golden Asset',
                 'Copperhead Golden Asset - KiCad',
                 'Copperhead Reconstruction')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ⚠⚠ OPEN QUESTION, NOT RESOLVED HERE. Copperhead's chosen method is D_PIPELINE with a
-- single 'ALL * -> Coding' rule, so all five of those ECs land on the plan's Coding row while
-- Control Systems / Industrial engineering / Renewable Energy / aerospace engineering read 0
-- against 2 each. That rule was written when Coding was the whole plan; the 8/13 OSWorld
-- ramp replaced the domain set. Whether Golden Asset and Reconstruction are Coding work or
-- engineering work is Delivery's call, so the rule is LEFT ALONE and the question is raised
-- rather than being answered by a guess that would silently move five people.

-- ---------------------------------------------------------------------------- step 3j
-- ⭐ TERMINUS 3.0 MOVES ONTO A task_category METHOD (G_TASKCAT), 2026-09-15, Matt's call.
--
-- The problem being fixed: Terminus's chosen method was D_PIPELINE with 'ALL * -> Coding',
-- so all 622 active ECs landed on the Coding plan row and Hardware / Media / Science read 0
-- against a 45 plan each. The project's own Omni dashboard (dashboards/e09d2400, query
-- "Diversity: Category") splits the work by task_category, so the data to do this exists.
--
-- Why a NEW method and not a fix to C_FORM. C_FORM already reads 'task_category' for
-- Terminus (MS_T7_FORMKEYS) and already has 41 EXACT rules, but it is restricted to
-- VERSION_SOURCE_ENUM='SUBMISSION' and therefore sees only 181 of the 622 ECs (29%). The
-- category is overwhelmingly written on the EVALUATION version rows, not the submission
-- row -- 30,554 leaf hits on EVALUATION vs 9,007 on SUBMISSION in the CUR window. Relaxing
-- C_FORM's version filter would lift Terminus but would also restate Riga, Rainier, Otter,
-- Mojave, Sequoia, Starfish, Beech, PaperBench, Roraima and Geranium in the same commit,
-- so G_TASKCAT is scoped to task_category + Terminus and nothing else moves.
-- Coverage achieved: 619 of 622 ECs (99.5%).
--
-- The mapping is Matt's, 2026-09-15: Science/Hardware/Media map to themselves; every other
-- category (Software, Operations, Security, ML) AND the no-category case map to Coding. So
-- Hardware/Media/Science are a confirmed-positive FLOOR and Coding absorbs the unknown --
-- deliberately conservative, and the tab says so.
-- ⚠ Only 3 of 622 ECs have no category at all, so '(no category)' is a tiny arm here. If it
-- ever grows, Coding is silently absorbing it -- check it before trusting the Coding row.
-- ⭐ THREE EXACT RULES PLUS AN 'ALL' CATCH-ALL, NOT ONE EXACT RULE PER CATEGORY. Rule
-- precedence is EXACT -> ALL -> substring scan -> SYN, resolved per raw label, so the three
-- specialties pin themselves and 'ALL * -> Coding' absorbs everything else -- Software,
-- Operations, Security, ML and '(no category)' today.
-- ⚠ THIS IS WHY IT MATTERS: the first version listed every category as its own EXACT rule,
-- which silently made the mapping a CLOSED SET. A category the project adds later (they
-- already run seven and the taxonomy doc lists more) would match no rule, resolve to no plan
-- domain, and those ECs would VANISH from the tab rather than reading as Coding -- a silent
-- undercount with no error and nothing to notice. The catch-all makes Matt's actual
-- instruction ("anything else = Coding, including blank") true for categories that do not
-- exist yet.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Terminus 3.0' AND METHOD = 'G_TASKCAT';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES
    ('Terminus 3.0', 'G_TASKCAT', 'EXACT',  'Science',  'Science'),
    ('Terminus 3.0', 'G_TASKCAT', 'EXACT',  'Hardware', 'Hardware'),
    ('Terminus 3.0', 'G_TASKCAT', 'EXACT',  'Media',    'Media'),
    -- everything else, including '(no category)' and any category added in future
    ('Terminus 3.0', 'G_TASKCAT', 'ALL',    '*',        'Coding'),
    -- Belt and braces. With the ALL rule above the substring tier can never fire, but if the
    -- catch-all is ever removed this stops raw 'Science' ALSO LIKE-matching the Science plan
    -- row a second time via tier 3.
    ('Terminus 3.0', 'G_TASKCAT', 'NOSCAN', '*',        NULL)
    AS t(CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN);

-- Point the project at it. UPDATE first (the row already exists, carrying D_PIPELINE), then
-- a guarded INSERT so this block still works if the table is ever rebuilt from empty.
UPDATE MS_CHOSEN_METHOD SET METHOD = 'G_TASKCAT' WHERE CODENAME = 'Terminus 3.0';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Terminus 3.0', 'G_TASKCAT'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Terminus 3.0');

-- ---------------------------------------------------------------------------- step 3k
-- ⭐ HAZY ADDED 2026-09-16, Matt's call ("let's assume Hazy maps to those four"). New
-- project, 4 platform shells created 09-11..09-15, ZERO submissions/reviews/assignments
-- ever as of today. This block only wires the crosswalk so the actives chain can find
-- Hazy's platform projects the moment tasking starts -- it does not invent activity that
-- does not exist yet. The allocation-side (59 people already allocated per the Supply
-- Allocations sheet) is handled separately in 08_alloc_pipeline.sql, method A_ALLOC.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Hazy', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Hazy_Task_Completion_Human+AI',
                 'Hazy_Task_Completion_Human_Only',
                 'Hazy_Task_Creation',
                 'Hazy_Task_Hardening')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ⚠⚠ OPEN QUESTION, NOT RESOLVED HERE, same shape as Copperhead/Ares. Hazy's chosen
-- method (D_PIPELINE vs something else) and its actives-side domain rules cannot be set
-- yet -- there is no task-level data of any kind to inspect (zero submissions ever), so
-- picking a method now would be guessing blind. Revisit the moment the first submission
-- lands; until then MS_CHOSEN_METHOD has no Hazy row and actives correctly read 0/n-a
-- rather than a confident wrong split.
-- ⭐ RESOLVED 2026-09-21: the first submissions landed 09-19 (Hazy_Task_Completion_Human+AI,
-- then _Human_Only on 09-20; 17 ECs in 09-14..09-20, 27 submissions). Tasks carry no domain
-- tags and the four pipelines are split by task type, so the only occupation signal is the
-- allocation side -- the A_ALLOC rules in 08 already map four of the 28 O*NET rows. Chosen
-- method is therefore A_ALLOC; the other 24 rows stay unplaceable on purpose.
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Hazy', 'A_ALLOC'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Hazy');

-- ---------------------------------------------------------------------------- step 3l
-- ⭐ AORAKI ON THE TRACKER, 2026-09-21 (pm), Matt. Actuals side for the plan wired in 01 / 02 step 2f.
-- Only the two Aoraki-NAMED pipelines map to the Aoraki codename. ⚠ The platform ENGAGEMENT record
-- named 'Aoraki' (customer Apple) also holds Althea - Clinical Reasoning Review (67 submitters /
-- 274 submissions in 09-14..09-20), Agrimony - Clinical Safety Review (33 / 83) and Angelica - EHR
-- Vignette Review (0). Slack (#samples-apple-clinical-reasoning) shows those are Apple Health
-- clinical SAMPLES projects, delivered 09-18, with no ramp plan -- not GUI screenshot work. Folding
-- them into Aoraki would credit clinical-review actives against a GUI plan (and the supply master's
-- 34 'Aoraki' actives are exactly that error). They get their own codenames here so CHK_NEW_PIPELINES
-- stops listing them and nothing lumps them in later; they are read-but-unscored (no MS_RAMP_XW row).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Aoraki', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Aoraki - Screenshot Content Understanding', 'Aoraki - Placeholder')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT SPLIT_PART(p.NAME, ' - ', 1), p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Althea - Clinical Reasoning Review', 'Agrimony - Clinical Safety Review',
                 'Angelica - EHR Vignette Review')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- One pseudo-domain, so every Aoraki pipeline lands on it (the Rudder shape). A_ALLOC gets it too
-- so 08's allocation columns can see the project; the tag/form methods read n/a rather than guess.
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Aoraki', 'D_PIPELINE'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Aoraki');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Aoraki';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Aoraki', m.METHOD, 'ALL', '*', '(project level - domain rows unfilled)'
FROM (SELECT 'D_PIPELINE' METHOD UNION ALL SELECT 'A_ALLOC') m;
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Aoraki', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3m
-- ⭐ 2026-09-23, from the 9/23 digest's "10 pipelines tasked in the last 7 days and NOT in
-- MS_PROJ_XWALK". Each mapped only on evidence beyond its name:
--   * LUPINE had NO crosswalk rows at all, so it read 0 actives while ECs tasked. Matt: default to
--     PRODUCTION only (LGL_Lupine_Calibration_25YAF is the calibration gate -- the Rudder rule, a
--     gate is not delivery). The 9/21 intake re-filed a one-domain plan, 'Legal (1-6 years
--     experience)', peak 23 -- so every Lupine pipeline and allocation lands on that one domain.
--   * STEM_Beech_Samples (created 08-26) is a SECOND Beech samples pipeline beside the mapped
--     STEM_Beech_Samples-tB2AU: 7 of its 11 submitters since 09-09 are allocated to Beech. Beech is
--     GREY_PROJECT, so this moves no band; it just stops its actives reading short.
--   * 'Suite Life Prod' (created 08-14) sits beside the mapped 'Suite Life Production': 2 of its 4
--     submitters since 09-09 are allocated to Suite Life. ⚠ That also falsifies Suite Life's
--     MEASURED off-platform grey in 10 (an allocated EC submitting on a crosswalked pipeline), so
--     Suite Life can start scoring.
-- LEFT UNMAPPED ON PURPOSE: OBG_SciTBench_Prod_GzYAJ (only 3 of 18 submitters overlap Starfish, and
-- the OBG_ prefix is another business line's, like '[OBG] Philosophy Bench'); HC_Beacon_V15/V16,
-- EK_Shasta_Prod, Peitlerkofel (no tracked project); CDG_Sequoia_Pilot (1 EC, a pilot shell).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES ('Lupine', 'LGL_Lupine_Production_qzYAD'),
                           ('Beech', 'STEM_Beech_Samples'),
                           ('Suite Life', 'Suite Life Prod')) v (CODENAME, NAME)
  ON p.NAME = v.NAME
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT 'Lupine', 'D_PIPELINE'
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Lupine');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Lupine';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Lupine', m.METHOD, 'ALL', '*', 'Legal (1-6 years experience)'
FROM (SELECT 'D_PIPELINE' METHOD UNION ALL SELECT 'A_ALLOC') m;
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Lupine', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3n
-- ⭐ 2026-09-23: GUARDIAN ALLOCATIONS. The ' ECs - Guardian' tab (leading space) was never exported
-- until today; it holds 261 ECs allocated 09-16..09-22, coded by free-text MD specialty. Guardian's
-- plan is one project-level pseudo-domain (02 step 2e), so every allocation lands on it -- the Aoraki
-- shape. Without this, A_ALLOC had no Guardian rule and all 261 read as unresolved.
-- ⚠ SUPERSEDED 2026-09-27 by step 3q (Guardian is per-specialty now; the pseudo-domain is gone).
-- The rules are rewritten there in full; nothing is inserted here any more.

-- ---------------------------------------------------------------------------- step 3o
-- ⭐ 2026-09-27, Matt (via Ashley): "there were submissions in the past couple days". Right, and the
-- unmapped-pipeline trap for the FOURTH time on Copperhead's side. 'Copperhead Application Insights'
-- (created 09-18, same platform engagement b2ce88a1 as every crosswalked Copperhead pipeline) started
-- tasking 09-23 PT and had 16 submitters in the trailing 7 days to 09-27, while Golden Asset and
-- Reconstruction (crosswalked 09-14) went quiet ~09-18. Only 1 of its 17 authors ever worked an older
-- Copperhead pipeline -- a new cohort, not a rename. 'Copperhead Task Realism' (09-23, zero versions)
-- added pre-emptively, the KiCad reasoning. 'rhTesting_Copperhead Application Insights' left OUT: a
-- test shell, and the %test% gate in MS_XW_F would drop it anyway.
-- ⚠ Still unplaceable by domain: the D_PIPELINE ALL -> Coding rule predates the five app-named plan
-- domains (v5 ramp, 09-18), so these ECs count on the project memo row, not a plan row. Unchanged
-- deliberately; which app each task is, is Delivery's call (see the 09-21 caveat in 07).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Copperhead', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('Copperhead Application Insights', 'Copperhead Task Realism')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ⭐ 2026-09-27 (later), Matt: "add that to EC methods in the tracker and use it for copperhead". Copperhead
-- moves from D_PIPELINE ('ALL * -> Coding', which matched none of the five app domains, so every row read 0)
-- to C_FORM on the app field (04 MS_T7_FORMKEYS). In 09-20..09-26 that places 7 of 16: Scilab Xcos 5,
-- OpenModelica 2. Wireshark 7 / Nmap 3 / Octave 2 answered for apps the v5 plan does not list and stay on
-- no row -- that is a plan question for Delivery, not a mapping gap. GNU Radio / SUMO / QGIS rules are
-- written ahead of their first answer (spellings are the likely option labels; check LABELMAP when they land).
UPDATE MS_CHOSEN_METHOD SET METHOD = 'C_FORM' WHERE CODENAME = 'Copperhead';
-- ⭐ 2026-09-28, Matt: "new ramp plan from copperhead ... update the supply tracker". v7 (sheet 1Hwk0oLc...,
-- intake recR0saT23r5dtT3s, 09-28) replaces v5. Eight apps, 10 ECs each w/c 09-28 -> 65 each at 11-09
-- (project 80 -> 520; domain rows sum to Project_Level). QGIS and SUMO are gone; Wireshark, Nmap, Octave,
-- ParaView, GnuCash are new. v6 (15UNca..., 09-23) and v7 both headed their week columns "Period", which
-- the export rejected as NO_DATA until the 09-28 alias -- so v6 never reached the tracker at all.
-- PLAN_DOMAIN strings are copied from RAMP_PLANS_LONG_MIRROR verbatim ("Nmap(" has no space in the sheet).
-- Form answers seen through 09-28: Wireshark, Nmap, Scilab Xcos, OpenModelica, Octave -- all now placeable.
-- GNU Radio / ParaView / GnuCash rules are written ahead of their first answer; check LABELMAP when they land.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Copperhead' AND METHOD = 'C_FORM';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Copperhead', 'C_FORM', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
    ('Wireshark',            'Wireshark (Computer Science, Software/Electrical Engineering)'),
    ('Octave',               'Octave (Applied Math/Physics, Chemical Engineering)'),
    ('Scilab Xcos',          'Scilab / Xcos (Applied Math/Physics, Mechanical/Electrical/Chemical Engineering)'),
    ('Scilab',               'Scilab / Xcos (Applied Math/Physics, Mechanical/Electrical/Chemical Engineering)'),
    ('OpenModelica',         'OpenModelica (Mechanical/Electrical/Chemical Engineering)'),
    ('Nmap',                 'Nmap(Computer Science, Software/Electrical Engineering, Cybersecurity)'),
    ('GNU Radio Companion',  'GNU Radio Companion (Signal Processing)'),
    ('GNU Radio',            'GNU Radio Companion (Signal Processing)'),
    ('ParaView',             'ParaView (Computer Graphics)'),
    ('GnuCash',              'GnuCash (Finance)')) v (PATTERN, PLAN_DOMAIN);

-- ---------------------------------------------------------------------------- step 3p
-- ⭐ 2026-09-27, Matt: "add shasta and heartwood". Both were recommended to SUPPLY_PROJECT_SCOPE on
-- 9/25 (sheet 1RrsMAed..., 11d added them there) but never to this table -- the two maps drifted.
--   * SHASTA was auto-admitted by 01 tier 2 on 9/23 (intake 9/23, plan 9/21..11/02, one domain
--     'Machine Learning', peak 75) and printed GREY "not yet classified" because nothing here mapped
--     EK_Shasta_Prod_WlYAL, which had 2 submitters in the week to 9/27. 3m's "no tracked project"
--     note was true when written and stale the same day.
--   * HEARTWOOD is read-but-unscored in MS_RAMP_XW (plan 8/24..8/31, 'Legal', peak 21, expired).
--     Mapped so the day a new ramp lands it scores on arrival instead of reading 0.
-- One-domain plans, so the Lupine shape: D_PIPELINE ALL -> the domain; no-scan the tag methods.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
-- Plus HC_Harborlight_Medical_Coding_V9_CPT_to_ICD_zxYAD: CPT work (the 9/23 deep-dive's CPT scope is
-- V6-V11 incl. V9), in SUPPLY_PROJECT_SCOPE since 11d, never here. Last submission 08-19, so it moves no
-- current number; it closes a scope/xwalk gap. Harborlight's rules already cover its pipelines.
JOIN (SELECT * FROM VALUES ('Shasta',      '71706c76-671c-4c4e-8b1a-5fa2f4e7622e'),
                           ('Heartwood',   'ab57b492-0abd-45b3-b683-eb89d6b8134a'),
                           ('Harborlight', 'd6b9b4ba-cfb1-4f8b-a5c3-9820856ef62c')) v (CODENAME, PROJECT_ID)
  ON p.PROJECT_ID = v.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT c, 'D_PIPELINE' FROM (SELECT 'Shasta' c UNION ALL SELECT 'Heartwood') n
WHERE NOT EXISTS (SELECT 1 FROM MS_CHOSEN_METHOD m WHERE m.CODENAME = n.c);
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME IN ('Shasta', 'Heartwood');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES ('Shasta',    'D_PIPELINE', 'ALL', '*', 'Machine Learning'),
                     ('Heartwood', 'D_PIPELINE', 'ALL', '*', 'Legal');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT n.c, m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'Shasta' c UNION ALL SELECT 'Heartwood') n,
     (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3q
-- ⭐⭐ 2026-09-27, Matt: GUARDIAN SCORED PER SPECIALTY. 02 step 2e (one project-level pseudo-domain) is retired;
-- the plan now reads the workbook's four rows (primary care / outpatient care / emergency medicine / oncology).
-- Actives come from each submission's 'radio-domain' answer (C_FORM, key in 04). w/o 9/20: primary care 11,
-- outpatient care 10, emergency medicine 3, oncology 0 -- an EC answering for two specialties counts in both.
-- ⚠ THIS IS NOW GUARDIAN'S ONE COMPLETE DEFINITION. Its crosswalk rows, chosen method and D_PIPELINE/NOSCAN
-- rules were set live on 9/21 and never saved to this file (they survived only because the tables persist).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Guardian', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.NAME IN ('HC_Guardian_Prod_V4_qnYAB', 'HC_Guardian_Prod_qnYAB')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Guardian';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Guardian', 'C_FORM');

DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Guardian';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Guardian', 'C_FORM', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
    ('Primary Care',       'primary care'),
    ('Outpatient Care',    'outpatient care'),
    ('Emergency Medicine', 'emergency medicine'),
    ('Oncology',           'oncology')) v (PATTERN, PLAN_DOMAIN);
-- A_ALLOC: no rule, so the substring scan places each MD by the specialties named in their free-text
-- allocation notes ("Primary care; oncology" counts in both) -- the standard multi-domain expansion.
-- D_PIPELINE: no rule -- one pipeline cannot split four specialties; it reads n/a rather than a wrong answer.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Guardian', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG'
      UNION ALL SELECT 'D_PIPELINE') m;

-- 2026-09-27: Terminus V2 had NO rules, so under D_PIPELINE every submitter's label
-- ('Terminus-2nd-Edition') missed the one plan row ('Coding') and fell to '(unmapped)' -- w/o 7/27
-- read 0 of 27.9K requested hrs credited despite 1,435 submitters / 22.1K FullStory hrs.
-- Single-domain plan, so 'ALL * -> Coding' (same as Terminus 3.0 / Sentinel Ultra) cannot misplace work.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Terminus V2';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
VALUES ('Terminus V2', 'D_PIPELINE', 'ALL', '*', 'Coding');

-- ---------------------------------------------------------------------------- step 3r
-- ⭐ 2026-09-29, Matt: "add the new pipelines to xwalk and scope". Starfish / TBench Science stood up two
-- v3 CORRECTIONS pipelines (Nina's DM 9/28: Pablo announced Noncoding_v3 on 9/24; Cairo called Coding_V3
-- "the new coding corrections pipeline"). The EC reviews an existing task against ~12 quality checks, then
-- "does this task require any fixes?" / "describe the changes needed". w/o 9/28 (partial): Coding_V3 3 ECs /
-- 6 tasks / 0 reviews; Noncoding_v3 7 ECs / 15 tasks / 7 reviews. 10 of the 11 ECs also work v1.
--   * Noncoding_v3 carries 'radio-domain' with the plan's five labels, so C_FORM places it with no new rule.
--   * Coding_V3 has NO domain field -> its ECs count on the project but land on no plan domain (unplaceable).
--     ⚠ SUPERSEDED 10/05 (3t): true for C_FORM only; B_TASKTAG places 100% of Coding_V3, Starfish now uses it.
-- Left out: 'Noncoding_v3 [DEPRECATED]' (0e68a543...) and '[DEPRECATED2]' (7e61aecb...) -- never submitted,
-- and the %deprecated% gate in 04 would drop them anyway. Scope is synced from here by 11e.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Starfish', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND p.PROJECT_ID IN ('bf595aee-ae7d-471d-9047-5662498079bd',   -- CDG_Starfish_Pilot_uTYAV_Coding_V3
                       'ff0df451-0197-4247-96dd-99fca4b52600')   -- CDG_Starfish_Pilot_uTYAV_Noncoding_v3
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3s
-- ⭐ 2026-10-02, Matt: GALILEO added as an exception (ramp plan never filed in Airtable; ingested via
-- MANUAL_INTAKE in ramp-plan-export-job/main.py). Google Medical SxS Phase 4 (O62), Healthcare pod.
-- Plan 10/05..11/02, three equal domains (General Medicine / Emergency & Critical Care / Primary Care),
-- peak 63 ECs w/c 10/19. One pipeline, HC_Galileo_WF1_Prod_tVYAR (created 09-28, no tasking yet).
-- ⚠ DOMAIN SPLIT IS OPEN. One pipeline cannot split three specialties, so D_PIPELINE has NO rule (reads
-- unplaced, Guardian's convention) and actives count at project level only. Once submissions land,
-- check the form for a specialty field and switch to C_FORM the way 3q did for Guardian.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Galileo', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  -- ⭐ 2026-11-02 (Matt: "Galileo shouldn't be grey"): Delivery stood up HC_Galileo_WF1_Production_tVYAR on 10/07 and
  -- renamed the original to "... (old)". Neither has a submission yet (379 allocated, 0 submitted), but map the new one
  -- now so actives count the day tasking starts.
  AND p.PROJECT_ID IN ('51b852f7-56cd-4afa-927d-a9221bd2d412',   -- HC_Galileo_WF1_Prod_tVYAR (old)
                       '90585ecf-eb60-4905-a480-c66155368d3f')   -- HC_Galileo_WF1_Production_tVYAR
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Galileo';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Galileo', 'D_PIPELINE');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Galileo';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Galileo', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3t
-- ⭐ 2026-10-02, Matt: "copperhead is showing zero active ECs and the domain mapping appears off" -- then
-- "can we also do this for Black Lodge and Lupine". Three projects whose rules no longer met their plan:
--   * COPPERHEAD. v8 (sheet 195y1..., intake 09-30) re-cut the same 520 peak from 8 apps into 11
--     disciplines (Electrical Engineering, Computer Graphics, Signal Processing, Finance, ...). The 3o
--     C_FORM rules all target app-named domains that left the plan, AND the app question
--     (radio-which_open_source_application_are_you_answering_for) is gone from every submission in both
--     windows -- C_FORM returned zero labels while 45 ECs submitted. A_ALLOC labels already use v8's
--     discipline names, so the substring scan (LABELMAP prio 3) places them with no rules: 28 of 45 in
--     CUR. The other 17: 9 have no allocation row, 8 carry disciplines v8 does not list (Control &
--     Automation, Energy Engineering) -- left unplaced, Delivery's call. App rules and the two Coding
--     rules are dropped; Coding is not a v8 domain.
--   * BLACK LODGE. Chosen method was still D_PIPELINE -> the '(work type only)' placeholder, so no active
--     could land on a practice-area row. A_ALLOC was opened for exactly this on 09-23 (3h) but the
--     method never moved. ⚠ The plan spells it 'Wils & Estates'; the scan cannot match 'Wills & Estates',
--     so the label seen is mapped EXACT to all three of its areas (EXACT outranks the scan per label).
--     A new label containing Wills & Estates will need the same treatment -- check LABELMAP.
--   * LUPINE. The plan renamed its one domain 'Legal (1-6 years experience)' -> 'Law'; 3m's ALL rules
--     pointed at the old name, so all 19 actives sat on the memo row.
UPDATE MS_CHOSEN_METHOD SET METHOD = 'A_ALLOC' WHERE CODENAME IN ('Copperhead', 'Black Lodge');

DELETE FROM MS_DOMAIN_RULES
WHERE CODENAME = 'Copperhead'
  AND (METHOD = 'C_FORM' OR (METHOD = 'D_PIPELINE' AND RULE_TYPE = 'ALL')
       OR (METHOD = 'E_SKILLTAG' AND RULE_TYPE = 'EXACT'));

DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Black Lodge' AND METHOD = 'A_ALLOC' AND RULE_TYPE = 'EXACT';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Black Lodge', 'A_ALLOC', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
    ('Tax; Wills & Estates; Probate', 'Tax'),
    ('Tax; Wills & Estates; Probate', 'Wils & Estates'),
    ('Tax; Wills & Estates; Probate', 'Probate'),
    ('Wills & Estates',               'Wils & Estates')) v (PATTERN, PLAN_DOMAIN);

UPDATE MS_DOMAIN_RULES SET PLAN_DOMAIN = 'Law'
WHERE CODENAME = 'Lupine' AND RULE_TYPE = 'ALL' AND METHOD IN ('D_PIPELINE', 'A_ALLOC');

-- ---------------------------------------------------------------------------- step 3t
-- ⭐ 2026-10-05, Matt: "the old pipelines shouldn't count against the new Starfish / TBSci plan ... let's add a
-- date cutoff." The new plan (workbook 1d4fDK-LOdP..., 3,000 DPs, starts 9/28, ends 12/18) is served ONLY by the
-- two v3 corrections pipelines from 3r. The four v1-era pipelines stay crosswalked so pre-9/28 history still
-- counts for the old plan, but nothing on/after ACTIVE_TO counts for anyone.
--   Why this matters: on the CUR window 09-28..10-04 the tracker read 74 Starfish actives and only 42 were on v3.
--   v1 'Coding' alone added 34 ECs: 101 June-August submissions that got new SUBMISSION versions 09-28..09-30.
-- MS_XWALK_CUTOFF is PERSISTENT (like MS_PROJ_XWALK). ACTIVE_FROM inclusive, ACTIVE_TO EXCLUSIVE, NULL = open.
-- 04 folds it into MS_XW_F, and every consumer that dates activity tests it there: 04 4b, 05 5a, 09 9a, recency.
-- ⚠ SUPPLY_PROJECT_SCOPE (funnel) has no date grain, so activation still credits v1 work there; v1 went
-- silent after 09-30, so the gap only affects ECs allocated before then.
CREATE TABLE IF NOT EXISTS MS_XWALK_CUTOFF (
  CODENAME STRING, PROJECT_ID STRING, NAME STRING, ACTIVE_FROM DATE, ACTIVE_TO DATE, REASON STRING)
  COMMENT = 'Date window per crosswalk pipeline. ACTIVE_FROM inclusive, ACTIVE_TO exclusive, NULL = open. Applied in MS_XW_F (04).';
MERGE INTO MS_XWALK_CUTOFF t
USING (SELECT * FROM VALUES
    ('Starfish', '9c33f69c-545a-4f74-843f-0d1b11417c0c', 'CDG_Starfish_Pilot_uTYAV_Noncoding'),
    ('Starfish', 'cb869485-67bf-4aba-85aa-fc63a7d82e19', 'CDG_Starfish_Pilot_uTYAV_Coding'),
    ('Starfish', '6dc978d3-205d-4713-91f3-f1ad630aa78e', 'CDG_Starfish_Pilot_uTYAV_Coding_Reviews_Only_V2'),
    ('Starfish', '6aa731dc-c9ee-422b-b1af-ee4c00bb4c0b', '[DEPRECATED]CDG_Starfish_Pilot_uTYAV_Coding_Reviews_Only')
  ) s (CODENAME, PROJECT_ID, NAME)
  ON t.PROJECT_ID = s.PROJECT_ID
WHEN MATCHED THEN UPDATE SET ACTIVE_TO = '2026-09-28', REASON = 'v1 pipeline; new TBSci plan (9/28) counts v3 only'
WHEN NOT MATCHED THEN INSERT (CODENAME, PROJECT_ID, NAME, ACTIVE_FROM, ACTIVE_TO, REASON)
  VALUES (s.CODENAME, s.PROJECT_ID, s.NAME, NULL, '2026-09-28', 'v1 pipeline; new TBSci plan (9/28) counts v3 only');

-- ⭐ 2026-10-05, Matt: Coding_V3 submissions must still land on a domain. The 3r note ("Coding_V3 has NO domain
-- field -> unplaceable") was true only of C_FORM: 0 of 260 Coding_V3 submissions carry 'radio-domain'. But
-- B_TASKTAG (the REQUIRED task tag) covers 260/260 Coding_V3 and 76/76 Noncoding_v3 submissions, exactly one tag
-- per task, all five plan labels verbatim, and agrees with the EC's own form answer on 73 of 76 Noncoding_v3.
-- So Starfish switches C_FORM -> B_TASKTAG. Labels match plan domains by the substring scan; no new rule needed.
UPDATE MS_CHOSEN_METHOD SET METHOD = 'B_TASKTAG' WHERE CODENAME = 'Starfish';

-- ---------------------------------------------------------------------------- step 3u
-- ⭐ 2026-10-06, Matt: "add those new pipelines". On 10/01 Lupine production split by document size into four
-- docs_* pipelines (same qzYAD code as LGL_Lupine_Production_qzYAD, mapped in 3m). By 10/06 the original had
-- 15 submissions since 10/01 vs 115 on docs_*, and 5 of the 19 ECs active in the last 7 days were docs-only,
-- so Lupine read 14 actives instead of 19 and was heading for a false zero (the Rainier/Copperhead pattern).
-- Lupine's D_PIPELINE ALL rule ('Law', 3s) already covers any crosswalked Lupine pipeline -- no rule change.
-- Pilot / Pilot-v2 / Calibration_25YAF stay UNMAPPED on purpose (pre-production + the calibration gate).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Lupine', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.NAME IN ('LGL_Lupine_Production_docs_small_qzYAD', 'LGL_Lupine_Production_docs_medium_qzYAD',
                 'LGL_Lupine_Production_docs_large_qzYAD', 'LGL_Lupine_Production_docs_xlarge_qzYAD')
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3v
-- ⭐ 2026-10-12, Matt: Lupine is now LULLABY (displayed via 07 DISPLAY_NAME; internal codename stays 'Lupine').
-- The extension plan (sheet 1iwWJbDq…) names its one domain 'Legal' (was 'Law'), so 3t's ALL rules would put
-- every active on the memo row. Production moved to five LGL_Lullaby_Production_*_4DYAT pipelines (created
-- 10/07..10/09). LGL_Lullaby_Samples / _Testing stay UNMAPPED (pre-production, the Lupine precedent).
-- The qzYAD Lupine pipelines stay mapped -- same project, same ECs, and pre-extension history still counts.
-- ⚠ 2026-10-20: SUPERSEDED by step 3y (Lupine and Lullaby are two projects). The rule UPDATE below is retired
-- (it repointed LUPINE's rules at Lullaby's 'Legal' domain), and the insert now files the 4DYAT pipelines
-- under 'Lullaby'. Kept so a fresh build still creates the rows.
-- UPDATE MS_DOMAIN_RULES SET PLAN_DOMAIN = 'Legal'
-- WHERE CODENAME = 'Lupine' AND RULE_TYPE = 'ALL' AND METHOD IN ('D_PIPELINE', 'A_ALLOC');

INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Lullaby', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.NAME IN ('LGL_Lullaby_Production_xsmall_4DYAT', 'LGL_Lullaby_Production_small_4DYAT',
                 'LGL_Lullaby_Production_medium_4DYAT', 'LGL_Lullaby_Production_large_4DYAT',
                 'LGL_Lullaby_Production_xlarge_4DYAT')
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3w
-- ⭐ 2026-10-12, Matt: "let's do both". Harborlight read 0 active ECs while 50 submitted in 10/05..10/11 (249
-- submissions). The 10/09 intake switch moved its plan to the Abridge Hem/Onc workbook (one domain, Hem/Onc, 67 ECs
-- w/c 10/12..10/26), and the work moved to three pipelines nothing here mapped (prior week: 5 ECs, all old pipelines):
--   HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD   10 ECs -> the plan's Hem/Onc row
--   HC_Harborlight_Nursing_V1_CDS_Clinical_Quality_8DYAR 23 ECs -> crosswalked, NO plan row (unplaceable)
--   HC_Harborlight_GPV36_HPI_Note_Comparison_HhYAL      19 ECs -> crosswalked, NO plan row (unplaceable)
-- Nursing CDS / GP HPI are NOT folded into Hem/Onc -- that would invent coverage, the 3f Hospitalist reasoning.
-- They count in the project total and 07 UNPLACEABLE_ACTIVES says so. Nursing CDS has its own ramp workbook
-- ("[Abridge] Nursing CDS Clinical Quality", 1Pzy-G8q..., filed 10/08) but its Ramp_Plan_Long reads #REF! on every
-- row -- once Delivery fixes it, map it in MS_RAMP_XW and give this pipeline an EXACT rule to its domain.
-- Scope follows via 11e (1); no hand edit to SUPPLY_PROJECT_SCOPE.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Harborlight', p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.PROJECT_ID IN ('6b7b5806-96fb-4bcc-a6f4-94ecdd848781',   -- HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD
                       'ff7c3b69-5b0f-41f5-94dd-bd01d76ca43a',   -- HC_Harborlight_Nursing_V1_CDS_Clinical_Quality_8DYAR
                       '4259ac9e-d4ac-4143-b829-4f839d331e7f')   -- HC_Harborlight_GPV36_HPI_Note_Comparison_HhYAL
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Harborlight', 'D_PIPELINE', 'EXACT', 'HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD', 'Hem/Onc'
WHERE NOT EXISTS (SELECT 1 FROM MS_DOMAIN_RULES r
  WHERE r.CODENAME = 'Harborlight' AND r.METHOD = 'D_PIPELINE'
    AND r.PATTERN = 'HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD');

-- ---------------------------------------------------------------------------- step 3x
-- ⭐ 2026-10-18, Matt: "Separate them by project. Scan for active pipelines and update mapping accordingly (both
-- in project cross-walk and in supply scope). Please do this for other newly-ingested ramp plans too."
-- The week's ♠️ intakes (01 manual rows, same date) each get their own codename and their own pipelines:
--   Abridge Nursing CDS  HC_Harborlight_Nursing_V1_CDS_Clinical_Quality_8DYAR   (moved off Harborlight, was 3w)
--   Abridge Hem-Onc      HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD       (moved off Harborlight, was 3w)
--   Abridge GP V36       HC_Harborlight_GPV36_HPI_Note_Comparison_HhYAL         (production, created 10/15, new)
--                        ..._Calibration_HhYAL (moved off Harborlight; a GATE -- excluded by name in 04)
--                        ⚠ 3w's comment called 4259ac9e the production pipeline; it is the calibration one.
--   Abridge Beacon V17   HC_Beacon_V17_CDS+Retrieval_jBYAR      Abridge Beacon V18  HC_Beacon_V18_Retrieval_r3YAB
--   NVIDIA MedReasoning  HC-Node-Production-Medreasoning        Hark VQA            Hark VQA Production
--   Rhea                 Project Rhea V1                        Locus               Locus, Locus 1.0
-- Left UNMAPPED: HC_Harborlight_Nursing_CDS_Practice (an onboarding practice set: 13 ECs, 1 submission each),
-- HC_Beacon_V18_Retrieval_Test / _test2, Locus_static, and Zencastr (no platform pipeline exists).
-- Scope: 11 step 11d2 adds the new pipelines under the funnel's allocation labels; the moved ones already
-- sit under the Harborlight tab, which is where Abridge allocations live in Airtable.
UPDATE MS_PROJ_XWALK SET CODENAME = 'Abridge Nursing CDS' WHERE PROJECT_ID = 'ff7c3b69-5b0f-41f5-94dd-bd01d76ca43a';
UPDATE MS_PROJ_XWALK SET CODENAME = 'Abridge Hem-Onc'     WHERE PROJECT_ID = '6b7b5806-96fb-4bcc-a6f4-94ecdd848781';
UPDATE MS_PROJ_XWALK SET CODENAME = 'Abridge GP V36'      WHERE PROJECT_ID = '4259ac9e-d4ac-4143-b829-4f839d331e7f';
-- ⚠ MS_PROJ_XWALK.NAME is frozen at insert time. 3w stored 4259ac9e as '..._HhYAL'; Delivery renamed it
-- '..._Calibration_HhYAL' on 10/15 and gave the OLD name to the new production pipeline, so 04's by-name gate
-- exclusion matched nothing and the gate counted as actives. Refresh the name from the platform.
UPDATE MS_PROJ_XWALK x SET NAME = p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.PROJECT_ID = x.PROJECT_ID AND x.PROJECT_ID = '4259ac9e-d4ac-4143-b829-4f839d331e7f' AND x.NAME <> p.NAME;
-- 3w re-inserts this rule on every run (NOT EXISTS guard); the pipeline is no longer Harborlight's.
DELETE FROM MS_DOMAIN_RULES
WHERE CODENAME = 'Harborlight' AND PATTERN = 'HC_Harborlight_Hema/Onc_AI_Generated_Rules_z3YAD';

INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Abridge GP V36',      '8439ce04-f5e3-4573-b6bf-2f1f94b5d222'),   -- HC_Harborlight_GPV36_HPI_Note_Comparison_HhYAL
        ('Abridge Beacon V17',  '6476c9ce-05ad-4694-9335-af319c390b87'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR
        ('Abridge Beacon V18',  '9d2fc81a-b452-4004-bd31-ac95e8ecc7de'),   -- HC_Beacon_V18_Retrieval_r3YAB
        ('NVIDIA MedReasoning', '62933f95-716f-4643-be09-30f32db86286'),   -- HC-Node-Production-Medreasoning
        ('Hark VQA',            '0c1e45d4-fbdc-4f46-91bd-92fbb75e500c'),   -- Hark VQA Production
        ('Rhea',                '0c95b8eb-341c-43d8-9002-41e2092e7df1'),   -- Project Rhea V1
        ('Locus',               'bfa6317b-9e7d-4f84-b9fd-bf799fb03a06'),   -- Locus
        ('Locus',               '5c360641-b899-4284-af93-2500e43ddea1'),   -- Locus 1.0
        -- Matt, same day: Copperhead's successor pipeline (the unmapped-pipeline trap, sixth time). Created 10/13,
        -- 21 submitters / 123 submissions to 10/18 while Asset Validation went quiet after 10/13. Copperhead is
        -- A_ALLOC (3t), so no rule change; scope follows via 11e (1) under the 'Copperhead' tab, which is also the
        -- funnel's allocation label. Copperhead_Workflows (2 submitters) left unmapped -- not asked for.
        ('Copperhead',          '076c70d4-f33f-44c0-8932-d9a6177641c3')    -- Copperhead Asset and Workflow Validation
     ) v (CODENAME, PROJECT_ID)
  ON p.PROJECT_ID = v.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- Methods. One-domain plans take the Shasta shape (D_PIPELINE ALL -> the domain, tag methods no-scanned).
-- Beacon V17 and MedReasoning plan by specialty: REQUIRED task tags carry it on Beacon V17 (47 of 51
-- submissions, names identical to the plan's), so B_TASKTAG, the Starfish shape; MedReasoning has one
-- untagged submission so far -- B_TASKTAG on the expectation the HC team tags it like Beacon; 07
-- UNPLACEABLE_ACTIVES says so until it does. Hem-Onc has two plan domains, one pipeline and no tags:
-- D_PIPELINE with NO rule, so its actives are unplaced and 07 states the count -- never guessed.
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME IN ('Abridge Nursing CDS', 'Abridge Hem-Onc', 'Abridge GP V36',
  'Abridge Beacon V17', 'Abridge Beacon V18', 'NVIDIA MedReasoning', 'Hark VQA', 'Zencastr Audio', 'Rhea', 'Locus');
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT * FROM VALUES ('Abridge Nursing CDS', 'D_PIPELINE'), ('Abridge Hem-Onc', 'D_PIPELINE'),
                     ('Abridge GP V36', 'D_PIPELINE'),      ('Abridge Beacon V18', 'D_PIPELINE'),
                     ('Hark VQA', 'D_PIPELINE'),            ('Zencastr Audio', 'D_PIPELINE'),
                     ('Rhea', 'D_PIPELINE'),                ('Locus', 'D_PIPELINE'),
                     -- 2026-10-22: MedReasoning's 10/19 plan is project level only (02 step 2g) -> D_PIPELINE ALL
                     ('Abridge Beacon V17', 'B_TASKTAG'),   ('NVIDIA MedReasoning', 'D_PIPELINE');

DELETE FROM MS_DOMAIN_RULES WHERE CODENAME IN ('Abridge Nursing CDS', 'Abridge Hem-Onc', 'Abridge GP V36',
  'Abridge Beacon V17', 'Abridge Beacon V18', 'NVIDIA MedReasoning', 'Hark VQA', 'Zencastr Audio', 'Rhea', 'Locus');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES ('Abridge Nursing CDS', 'D_PIPELINE', 'ALL', '*', 'Nursing'),
                     ('Abridge GP V36',      'D_PIPELINE', 'ALL', '*', 'General Medicine'),
                     ('Abridge Beacon V18',  'D_PIPELINE', 'ALL', '*', 'General Medicine'),
                     ('Hark VQA',            'D_PIPELINE', 'ALL', '*', 'Generalist'),
                     -- 2026-11-05, Matt: the 10/29 plan re-filed Zencastr's one domain as 'Multimodal'
                     -- (48 @ 11/02); 'Generalist' left all 13 actives unplaced -> tracker read 0.
                     ('Zencastr Audio',      'D_PIPELINE', 'ALL', '*', 'Multimodal'),
                     ('Rhea',                'D_PIPELINE', 'ALL', '*', 'Radiology'),
                     ('Locus',               'D_PIPELINE', 'ALL', '*', 'Law'),
                     ('NVIDIA MedReasoning', 'D_PIPELINE', 'ALL', '*', '(project level - no specialty split)'),
                     -- the one tag spelled differently from its plan domain; Family / Internal Medicine and
                     -- Vascular Surgery are NOT folded into General Medicine (Delivery's call, not ours)
                     ('Abridge Beacon V17',  'B_TASKTAG',  'SYN', 'Pulmonary Disease', 'Pulmonology');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT n.c, m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT * FROM VALUES ('Abridge Nursing CDS'), ('Abridge Hem-Onc'), ('Abridge GP V36'), ('Abridge Beacon V18'),
                           ('Hark VQA'), ('Zencastr Audio'), ('Rhea'), ('Locus'), ('NVIDIA MedReasoning') AS t(c)) n,
     (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m
UNION ALL
SELECT n.c, 'D_PIPELINE', 'NOSCAN', '*', ''
FROM (SELECT * FROM VALUES ('Abridge Beacon V17') AS t(c)) n;

-- ---------------------------------------------------------------------------- step 3y
-- ⭐⭐ 2026-10-20, Matt: "Lullaby [is not] a continuation of Lupine, turns out they are two separate projects
-- still." Undoes the 10/12 rename (3v). The platform agrees: two projects, 68 vs 66 submitters, 18 on both.
--   Lupine  (LXNX O08)  LGL_Lupine_Production_qzYAD + docs_{small,medium,large,xlarge}_qzYAD   last sub 10/10
--   Lullaby (LXNX O07)  LGL_Lullaby_Production_{xsmall,small,medium,large,xlarge}_4DYAT       live
-- Left UNMAPPED, unchanged: Lupine-Pilot / -v2 / Lupine_Samples, LGL_Lupine_Calibration_25YAF (the gate),
-- LGL_Lullaby_Samples (filed under the Lupine platform project), LGL_Lullaby_Testing.
-- Lupine keeps D_PIPELINE ALL -> 'Law' (3t); Lullaby takes the same shape on its plan's one domain, 'Legal'.
-- Scope follows in 11 step 11d3 (TAB 'Lupine' -> 'Lullaby', the funnel's Lullaby allocation label).
UPDATE MS_PROJ_XWALK SET CODENAME = 'Lullaby'
WHERE CODENAME = 'Lupine'
  AND NAME IN ('LGL_Lullaby_Production_xsmall_4DYAT', 'LGL_Lullaby_Production_small_4DYAT',
                 'LGL_Lullaby_Production_medium_4DYAT', 'LGL_Lullaby_Production_large_4DYAT',
                 'LGL_Lullaby_Production_xlarge_4DYAT');
UPDATE MS_DOMAIN_RULES SET PLAN_DOMAIN = 'Law'
WHERE CODENAME = 'Lupine' AND RULE_TYPE = 'ALL' AND METHOD IN ('D_PIPELINE', 'A_ALLOC');

DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Lullaby';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) SELECT 'Lullaby', 'D_PIPELINE';
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Lullaby';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Lullaby', m.METHOD, 'ALL', '*', 'Legal'
FROM (SELECT 'D_PIPELINE' METHOD UNION ALL SELECT 'A_ALLOC') m;
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Lullaby', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y2
-- ⭐ 2026-10-22, Matt: Kora (KORA Bench [OBG], 01 manual row) is new -- a one-domain plan (Generalist, 12 ECs
-- w/c 10/19-11/02) and NO platform pipeline yet, so the Zencastr shape: D_PIPELINE ALL -> the domain, nothing
-- crosswalked, 0 active until Delivery stands a pipeline up. When one appears, add it here; scope follows (11e).
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Kora';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Kora', 'D_PIPELINE');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Kora';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
-- 2026-11-12: KORA Part B (01 pin 1ymcQP) re-cut the one domain from Generalist to the clinician domain.
SELECT 'Kora', 'D_PIPELINE', 'ALL', '*', 'Clinicians, Psychologists, Pyschiatrists, Social Worker'
UNION ALL
SELECT 'Kora', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM' UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y3
-- ⭐⭐ 2026-10-29, Matt (Nina: projects with "no data showing up"). Unmapped pipelines with live submitters on
-- tracked projects -- the unmapped-pipeline trap again. Identified by the PLATFORM PROJECT that holds them:
--   Zencastr Audio       Zipper - Podcast Batch 1 (platform project 'Zipper', 12 ECs from 10/27)
--   Hark VQA             arrakis_qa_production (platform project 'Arrakis', 39 ECs from 10/27)
--   Guardian             HC_Guardian_Prod_V4_qnYAB_v2 (16 ECs from 10/23; C_FORM radio-domain like V4)
--   NVIDIA MedReasoning  HC-Nodule-Int (platform project 'Node', 16 ECs from 10/21) -- flagged to Matt: name reads
--                        like an integration/test set; unmap if Delivery says it is not production
--   Abridge Beacon V17   HC_Beacon_V17_CDS+Retrieval_jBYAR_Stage_1b / _Stage_2
--   Abridge Beacon V18   HC_Beacon_V18_Retrieval_r3YAB_Stage_1b / _Stage_2
--   Viper (NEW, 01)      HC_Viper_V2_LpYAN + (Blocks) (platform project 'VEG'); the August V1 pipeline is not mapped
-- 'Kiwifruit' is Kora renamed (01 sheet label), not a new project. HC SDS (Airtable: 'Internal Test International
-- Clinical Tasking' -- flagged, may be a test) and TML Video-MME-v2 (NEW, 01): no pipeline with submissions yet -- the Kora shape, 0 active
-- until one appears. Left unmapped: HC_Harborlight_Hospitalist_V6 (hospitalists, no plan row -- 9/08 call),
-- assessments, Terminus Review Tasks / Trajectory Analysis, Geranium-Tasks-Audit, Merak, Hydrangea.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Zencastr Audio',      '543eb34b-971c-4be8-997f-5968f8d20a60'),   -- Zipper - Podcast Batch 1
        ('Hark VQA',            '67a6b7da-e1d0-4fb0-8689-f7da408c3bce'),   -- arrakis_qa_production
        ('Guardian',            'bc59953f-e878-4640-84c9-27cf6661d777'),   -- HC_Guardian_Prod_V4_qnYAB_v2
        ('NVIDIA MedReasoning', '8e0c0854-8d19-4513-b205-1752c72140d4'),   -- HC-Nodule-Int
        ('Abridge Beacon V17',  '0eda784e-d8f0-4b0c-9415-77edddc6e7b3'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR_Stage_1b
        ('Abridge Beacon V17',  '0afa63d7-7103-4e05-972b-ef2e7f376e79'),   -- HC_Beacon_V17_CDS+Retrieval_jBYAR_Stage_2
        ('Abridge Beacon V18',  '2e007ffc-046d-4c02-bb22-5c9f053327a6'),   -- HC_Beacon_V18_Retrieval_r3YAB_Stage_1b
        ('Abridge Beacon V18',  '18af5e7b-445d-477e-8d1f-b46deab55d29'),   -- HC_Beacon_V18_Retrieval_r3YAB_Stage_2
        ('Viper',               '8a4a59cc-a0d0-4ed2-9366-37333ae77225'),   -- HC_Viper_V2_LpYAN
        ('Viper',               '784b0afb-81bf-418a-b4b4-2ba869f072fd')    -- HC_Viper_V2_LpYAN (Blocks)
     ) v (CODENAME, PROJECT_ID)
  ON p.PROJECT_ID = v.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ⭐⭐ 2026-11-05, Matt (team: "Zencastr has active ECs", tracker 0). Only 'Zipper - Podcast Batch 1' was pinned;
-- Delivery has since opened Alphanumerics Batch 1-6, Multi-batch 7-16 / 17-30, Podcast 1.2/1.3, 2, 3 -- 33 of the
-- 38 ECs active 10/29-11/4 were in those. Map BY PLATFORM PROJECT (engagement 'Zipper', 47854ab6) so every new
-- batch is picked up nightly without a hand edit. 'TEST Zipper' is admitted here but MS_XW_F's %test% gate drops it.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Zencastr Audio', p.PIPELINE_ID, p.NAME
FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p
WHERE p.PROJECT_ID = '47854ab6-4b51-491c-ac40-aa5765e59b4e'
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);

-- New one-domain plans: D_PIPELINE ALL -> the plan's one domain, tag methods no-scanned (the Kora shape).
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME IN ('Viper', 'HC SDS', 'TML Video-MME-v2', 'Telemanus');   -- 11/18 pm: TML renamed Telemanus
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT * FROM VALUES ('Viper', 'D_PIPELINE'), ('HC SDS', 'D_PIPELINE'),
                     ('Telemanus', 'D_PIPELINE');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME IN ('Viper', 'HC SDS', 'TML Video-MME-v2', 'Telemanus');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES ('Viper',            'D_PIPELINE', 'ALL', '*', 'Veterinarians'),
                     ('HC SDS',           'D_PIPELINE', 'ALL', '*', 'General Medicine'),
                     ('Telemanus',        'D_PIPELINE', 'ALL', '*', 'Generalist');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT n.c, m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT * FROM VALUES ('Viper'), ('HC SDS'), ('Telemanus') AS t(c)) n,
     (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y4
-- ⭐ 2026-11-02, Matt: Terminal Engineering (Google) (01 pin + 02 step 2h). Its pipeline is
-- 'Terminus-Physical-Engineering-Samples' (a0713c7f…, created 10/28, type testing, platform project 'The Real World'):
-- physical-object engineering tasks with CAD / BOM / sign-off deliverables, "sample phase of up to 3 high-quality tasks".
-- 7 submitters w/c 10/26, 5 by Monday 11/02. Keyed on PIPELINE_ID, not the name -- 'Terminus-*' names collide with
-- Terminus 3.0's pipelines. One-domain plan -> D_PIPELINE ALL, tag methods no-scanned (the Viper shape).
-- 2026-12-10, Matt: "re-map CDG-Gerbil-Pilot to gerbil". This pipeline was renamed CDG-Gerbil-Pilot and sits under
-- platform project Gerbil (d2eaaaf3, Google O65 CAD Real World). Terminal Engineering (Google) is closed; the pipeline
-- restarted 12/7 for Gerbil's ramp plan. It now counts under Gerbil. The UPDATE moves the existing row.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME, ALT_CODENAMES)
SELECT 'Gerbil', p.PROJECT_ID, p.NAME, 'Real World'
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
WHERE p.PROJECT_ID = 'a0713c7f-bfff-4e89-8935-d44128e94fd4'
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);
UPDATE MS_PROJ_XWALK SET CODENAME = 'Gerbil', ALT_CODENAMES = 'Real World'
WHERE PROJECT_ID = 'a0713c7f-bfff-4e89-8935-d44128e94fd4' AND CODENAME <> 'Gerbil';
UPDATE SUPPLY_PROJECT_SCOPE SET TAB = 'Gerbil'
WHERE PROJECT_ID = 'a0713c7f-bfff-4e89-8935-d44128e94fd4' AND TAB <> 'Gerbil';

DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Terminal Engineering (Google)';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Terminal Engineering (Google)', 'D_PIPELINE');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Terminal Engineering (Google)';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
VALUES ('Terminal Engineering (Google)', 'D_PIPELINE', 'ALL', '*', 'Mechanical Engineering');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Terminal Engineering (Google)', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y5
-- ⭐ 2026-11-09, Matt: "why is TML not included in the tracker or assigned -> activated". The new-pipeline sweep
-- (5+ submitters in 14 days, unmapped on the tracker or in scope) found, among others:
--   TML Video-MME-v2  telemanus_production (65 ECs in 14d; 493 given roles since 10/29) + tml_qa_production (created
--                     10/28, platform project 'telemanus'). 3y3's D_PIPELINE ALL -> 'Generalist' rule already covers them.
--   Starfish          CDG_Starfish_Prod_uTYAV_Coding_V4 (27 ECs in 14d). B_TASKTAG places it like V3.
--   Merak             Merak Production Batch 4 (8 ECs, last 10/26). Merak has no plan or method; mapped for completeness.
-- Scope follows via 11e. Still unmapped, no plan to map to (Matt 11/09): Terminus Trajectory Analysis (30),
-- Terminus - Review Tasks (12), Terminus Dataset Evaluation (11), EK_Nile_KnowledgeExam (15), Geranium-Tasks-Audit (10).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Telemanus',        'de02c0a9-0c8f-482d-a4ce-f423eefc3780'),   -- telemanus_production
        ('Telemanus',        '9c2c0838-6588-4aa7-aac9-409811559a8a'),   -- tml_qa_production
        ('Starfish',         '19563d34-0f03-49d4-ab47-499050140d3d'),   -- CDG_Starfish_Prod_uTYAV_Coding_V4
        ('Merak',            '5ead5b08-adb7-48dd-aff1-4afa27b87ada')    -- Merak Production Batch 4
     ) v (CODENAME, PROJECT_ID) ON v.PROJECT_ID = p.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3y6
-- ⭐ 2026-11-09 pm, Matt: map the rest of the sweep's leftovers (scope follows via 11e):
--   Terminus 3.0  Terminus Trajectory Analysis (30 ECs in 14d) + Terminus Dataset Evaluation (11), both platform project
--                 '[(Internal) Snorkel DaaS] Terminal-Bench-3.0'; Terminus - Review Tasks (12, '(Internal) Terminus Research').
--                 Matt: "Terminus pipelines can just go under Terminus V3 for now". Its plan ended w/c 11/02 (grey).
--   Geranium      Geranium-Tasks-Audit (10, platform project 'Geranium').
--   Other         EK_Nile_KnowledgeExam (15; platform project 'Nile', created 11/06). Slack (11/06-11/08: David Luo,
--                 Tunni Chiang) shows an Expert Knowledge exam with no customer named -- likely the NVIDIA Knowledge
--                 samples Courtney Jeung sourced 11/06, unconfirmed -- so 'Other' per Matt. Re-map once Delivery names it.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Terminus 3.0', '163ea0a1-8144-4504-8470-b669ef12e67c'),   -- Terminus Trajectory Analysis
        ('Terminus 3.0', 'e818e9d6-109b-41a0-a6d5-eb52518a4275'),   -- Terminus Dataset Evaluation
        ('Terminus 3.0', '25ab509a-ef32-49d1-8303-c97193ffe8e2'),   -- Terminus - Review Tasks
        ('Geranium',     '3b496327-9f99-4728-9e8e-f0e426daa5bb'),   -- Geranium-Tasks-Audit
        ('Other',        '35db4b4e-ccd4-4f2b-b7ef-07018a8759fa')    -- EK_Nile_KnowledgeExam
     ) v (CODENAME, PROJECT_ID) ON v.PROJECT_ID = p.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);

-- ---------------------------------------------------------------------------- step 3y7
-- ⭐ 2026-11-10, Matt (Pawan flagged Copperhead "off vs what the team is reporting", #C0BNFRLAHNZ 11/09):
-- Copperhead moves A_ALLOC -> B_TASKTAG. Every task in 'Copperhead Asset and Workflow Validation' carries ONE
-- REQUIRED task tag naming the app (Krita, OpenEMR, ...; 7,536 of 7,542 tasks single-tagged), and Delivery
-- counts actives by that app. A_ALLOC placed ECs by the domain they were ALLOCATED under, which does not match
-- the app they actually work in: CUR 11/03-11/10 read Visual Arts 1 / General Medicine 0 / Renewable Energy 0
-- while the same ECs submitted 19 / 8 / 3 by app, and 19 of 58 actives had no domain at all.
-- App -> domain map = the v10 plan's own 'Delivery Ramp' tab (sheet 1XITHrYw..., APP TOTALS block, rows 59-115),
-- shared by Maria Mir / Antonio Hernandez in the 11/05 Copperhead Allocations thread on 11/10. Multi-domain apps
-- count in every listed domain, as the plan lists them (diagrams.net x4, Wireshark x2). The tag says 'GNU Radio'
-- where the plan says 'GNU Radio Companion'. QElectroTech has no tagged tasks yet; rule added so it lands when
-- it starts. 'Test' (6 tasks) maps nowhere. NOSCAN so an unmapped new app can never substring-match a domain.
-- ⚠ If Delivery adds an app, add it here -- an unmapped tag is silently unplaced.
-- ⚠ Supersedes 3t's A_ALLOC choice for Copperhead (3t still runs first; this UPDATE wins because it runs later).
UPDATE MS_CHOSEN_METHOD SET METHOD = 'B_TASKTAG' WHERE CODENAME = 'Copperhead';
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Copperhead' AND METHOD = 'B_TASKTAG';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Copperhead', 'B_TASKTAG', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
    ('Octave',                 'Applied Mathematics'),
    ('OpenModelica',           'Applied Mathematics'),
    ('Scilab Xcos',            'Applied Mathematics'),
    ('Zotero',                 'Applied Mathematics'),
    ('ParaView',               'Computer Graphics'),
    ('Godot',                  'Computer Graphics'),
    ('diagrams.net',           'Computer Networks'),
    ('diagrams.net',           'Cybersecurity'),
    ('diagrams.net',           'Project Management'),
    ('diagrams.net',           'Structural Engineering'),
    ('Wireshark',              'Computer Networks'),
    ('Wireshark',              'Cybersecurity'),
    ('OpenPLC Editor',         'Control Systems'),
    ('GNU Radio',              'Electrical Engineering'),
    ('GNU Radio Companion',    'Electrical Engineering'),
    ('Lepton EDA',             'Electrical Engineering'),
    ('Logisim-evolution',      'Electrical Engineering'),
    ('QElectroTech',           'Electrical Engineering'),
    ('GnuCash',                'Finance'),
    ('OpenEMR',                'General Medicine'),
    ('GNU Health',             'General Medicine'),
    ('JaamSim',                'Manufacturing'),
    ('OpenRocket',             'Mechanical Engineering'),
    ('OpenVSP',                'Mechanical Engineering'),
    ('CalculiX GraphiX + CCX', 'Mechanical Engineering'),
    ('MuseScore',              'Music'),
    ('Redmine',                'Project Management'),
    ('OpenProject',            'Project Management'),
    ('Energy3D',               'Renewable Energy'),
    ('Sweet Home 3D',          'Structural Engineering'),
    ('Eclipse SUMO',           'Transportation Engineering'),
    ('Krita',                  'Visual Arts'),
    ('Scribus',                'Visual Arts'),
    ('Kdenlive',               'Visual Arts')) v (PATTERN, PLAN_DOMAIN)
UNION ALL
SELECT 'Copperhead', 'B_TASKTAG', 'NOSCAN', '*', '';

-- ---------------------------------------------------------------------------- step 3y8
-- ⭐ 2026-11-16, Matt: ATLANTIC is its own project (Agents' Last Exam [OBG] follow-on; a new version of Asimov, kept
-- separate to match Robert's Active Projects dash). Plan 1vP4ywlx: 8 business domains, w/c 11/23 -> 01/04, peak 46.
-- Its pipeline is '[Asimov - Business and Accounting] Workflow Creation' (0fc2db15, created 11/13 under the platform
-- project Asimov): 15 of its first 17 assignees were allocated to Atlantic in Airtable on 11/12 (106 allocations).
-- Step 3a's '[Asimov%' insert had already filed it under Asimov, and that insert is NOT-EXISTS guarded, so MOVE it.
-- ⚠ Any further '[Asimov - ...]' pipeline created from 11/13 on is probably Atlantic too: check its allocations.
-- ⭐⭐ 2026-11-18 pm, Matt (after talking with Robert): REVERSED -- Agents' Last Exam [OBG] IS ASIMOV. Atlantic is
-- retired as a codename and everything below now writes 'Asimov': its pipelines, the A_ALLOC method and its rules.
-- Asimov's old plan (177FGaD2, rotating 41-domain campaign) ended 10/26 and its intake was Declined, so the Atlantic
-- workbook 1vP4ywlx is Asimov's plan now (01). Why A_ALLOC, not 3a's D_PIPELINE: the old '[Asimov - X] Workflows'
-- pipelines named the domain but have had no work since September; today's work is ONE pipeline (Workflow Creation,
-- plus its Review step) for all 8 business domains with no task tag, so the domain comes from the person, exactly
-- as it did under Atlantic. 3a still writes its D_PIPELINE rules; they are unused while the method is A_ALLOC.
-- The Asimov gate ('[Asimov - General] Workflows Assessment') is untouched: 04's '%assess%' filter still drops it.
UPDATE MS_PROJ_XWALK SET CODENAME = 'Asimov' WHERE CODENAME = 'Atlantic';
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Asimov', '0fc2db15-2522-4302-9532-eddda4d39959', '[Asimov - Business and Accounting] Workflow Creation'
WHERE NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK WHERE PROJECT_ID = '0fc2db15-2522-4302-9532-eddda4d39959');

-- One pipeline for all 8 plan domains and no task tag, so the domain comes from the PERSON: A_ALLOC.
-- Allocation vocabulary -> plan vocabulary, mapping chosen by Matt 11/16. Exact: Project Management, Human Resources.
-- Judgement calls: Medical Specialties -> Health Services Management, Finance -> Financial & Management Accounting,
-- Business -> Strategy & General Management, Regulatory & Compliance -> Auditing. Taxation and Supply Chain &
-- Procurement have no allocation domain yet (unplaced until one appears).
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME IN ('Atlantic', 'Asimov');
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Asimov', 'A_ALLOC');
-- Only Asimov's A_ALLOC rules are replaced; 3a's D_PIPELINE rules and the other methods' NOSCANs stay.
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Atlantic' OR (CODENAME = 'Asimov' AND METHOD = 'A_ALLOC');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Asimov', 'A_ALLOC', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
        ('Project Management',      'Project Management'),
        ('Human Resources',         'Human Resources'),
        ('Medical Specialties',     'Health Services Management'),
        ('Finance',                 'Financial & Management Accounting'),
        ('Business',                'Strategy & General Management'),
        ('Regulatory & Compliance', 'Auditing')
      AS t(PATTERN, PLAN_DOMAIN)) v;
-- Block the A_ALLOC substring scan ('Management' appears in four plan domains). 3a already NOSCANs the other
-- tag methods for Asimov. ⚠ 08 step 8b deletes Asimov's A_ALLOC NOSCAN later in the run (an August-era fix); the
-- EXACT rules above still win, so that only lets a label that CONTAINS a plan-domain name land on it.
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Asimov', 'A_ALLOC', 'NOSCAN', '*', '';

-- ---------------------------------------------------------------------------- step 3y9
-- ⭐ 2026-11-16, Matt: Mojave FIG read 0 actives on all three language rows while ECs were submitting. The plan
-- (11/02) asks per language; the form's Topic is one combined "French, Italian, and German". 04's C_FORM now emits
-- "French, Italian, and German - <language>" for Mojave FIG, taken from Topic.Subtopic; map those three EXACT.
-- No pipeline was missing: all FIG work is on EK-Mojave-Production, already crosswalked.
DELETE FROM MS_DOMAIN_RULES
WHERE CODENAME = 'Mojave' AND METHOD = 'C_FORM' AND PATTERN ILIKE 'French, Italian, and German - %';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Mojave', 'C_FORM', 'EXACT', v.PATTERN, v.PLAN_DOMAIN
FROM (SELECT * FROM VALUES
        ('French, Italian, and German - French',  'French (Français)'),
        ('French, Italian, and German - German',  'German (Deutsch)'),
        ('French, Italian, and German - Italian', 'Italian (Italiano)')
      AS t(PATTERN, PLAN_DOMAIN)) v;

-- ---------------------------------------------------------------------------- step 3y10
-- ⭐ 2026-11-18, Matt ("good with your recommendations"): pipelines missing for the projects mapped in 01 on 11/18.
-- Real submissions, last 30 days, as of 11/18:
--   Copperhead        Copperhead Task Validation (created 11/12, 4 ECs)
--   Telemanus         telemanus_refinement (created 11/12, 2 ECs, platform project 'Telemanus'; codename was TML Video-MME-v2)
--   Cheetah           Cheetah-Sample-Review (created 11/10, 2 ECs)
--   Asimov            [Asimov - Business and Accounting] Workflow Review (draft 11/17; review step of 3y8's pipeline; was Atlantic)
--   Stingray          CDG_Stingray_Pilot (draft 11/10, platform project 'Memory & Compaction Tasks'; its only pipeline)
--   Nile              EK_Nile_KnowledgeExam MOVES from 'Other' (3y6): NVIDIA pre-sales, confirmed 11/17. 17 ECs.
-- Whole Company Simulations has no pipeline on the platform yet, so it reads 0 active until one appears.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PROJECT_ID, p.NAME
FROM (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID, PROJECT_ID AS ENGAGEMENT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE) p
JOIN (SELECT * FROM VALUES
        ('Copperhead',       'c305f40d-12d4-4a96-b2a1-e48d134607c0'),   -- Copperhead Task Validation
        ('Telemanus',        'cbdb1cfa-621b-4b1d-8973-cbfaf912a9a1'),   -- telemanus_refinement
        ('Cheetah',          '80accf66-36a8-41ac-94e2-699c3b3c75f7'),   -- Cheetah-Sample-Review
        ('Asimov',           '302328ba-08fc-4279-a70e-a4bedbee0d1c'),   -- [Asimov - Business and Accounting] Workflow Review
        ('Stingray',         'ff483c26-032e-4616-b172-c82ba1ced362')    -- CDG_Stingray_Pilot
     ) v (CODENAME, PROJECT_ID) ON v.PROJECT_ID = p.PROJECT_ID
WHERE NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PROJECT_ID);
UPDATE MS_PROJ_XWALK SET CODENAME = 'Nile'
WHERE PROJECT_ID = '35db4b4e-ccd4-4f2b-b7ef-07018a8759fa' AND CODENAME <> 'Nile';

-- Domains. Stingray's plan has one domain (Coding): the Kora shape. Cheetah's has two (Coding, Electrical
-- Engineering) on one pipeline with no tags, so the domain comes from the person (A_ALLOC, substring scan left on).
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME IN ('Stingray', 'Cheetah');
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD)
SELECT * FROM VALUES ('Stingray', 'D_PIPELINE'), ('Cheetah', 'A_ALLOC');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME IN ('Stingray', 'Cheetah');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES ('Stingray', 'D_PIPELINE', 'ALL',   '*',                      'Coding'),
                     ('Cheetah',  'A_ALLOC',    'EXACT', 'Coding',                 'Coding'),
                     ('Cheetah',  'A_ALLOC',    'EXACT', 'Electrical Engineering', 'Electrical Engineering');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT n.c, m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT * FROM VALUES ('Stingray'), ('Cheetah') AS t(c)) n,
     (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- Nile (2026-11-18): one pipeline, four plan domains. Task tags carry only difficulty ('HIGH'); the form's
-- domain question stores 'option_N' codes with no labels, so the domain comes from the person (A_ALLOC).
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Nile';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Nile', 'A_ALLOC');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Nile';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT * FROM VALUES ('Nile', 'A_ALLOC', 'EXACT', 'Astrophysics',           'Astrophysics'),
                     ('Nile', 'A_ALLOC', 'EXACT', 'Electrical Engineering', 'Electrical Engineering'),
                     ('Nile', 'A_ALLOC', 'EXACT', 'Molecular Biology',      'Molecular Biology'),
                     ('Nile', 'A_ALLOC', 'EXACT', 'Radiology',              'Radiology');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Nile', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y11
-- ⭐⭐ 2026-11-18 pm, Matt (after talking with Robert): two codename changes.
--   TML Video-MME-v2 -> Telemanus  (Airtable codename and the workbook's own 'Project Codename' are both Telemanus)
--   Atlantic         -> Asimov     (Agents' Last Exam [OBG] is Asimov; see 3y8)
-- MS_PROJ_XWALK / MS_CHOSEN_METHOD / MS_DOMAIN_RULES are persistent and the steps above are NOT-EXISTS guarded, so rows
-- written before today keep the old names unless they are moved here. Safe to re-run: it only ever moves old -> new.
UPDATE MS_PROJ_XWALK SET CODENAME = 'Telemanus' WHERE CODENAME = 'TML Video-MME-v2';
UPDATE MS_PROJ_XWALK SET CODENAME = 'Asimov'    WHERE CODENAME = 'Atlantic';
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME IN ('TML Video-MME-v2', 'Atlantic');
DELETE FROM MS_DOMAIN_RULES  WHERE CODENAME IN ('TML Video-MME-v2', 'Atlantic');

-- ---------------------------------------------------------------------------- step 3y12
-- ⭐ 2026-11-24, Matt: Hue = [Harvey] Lab V2 (DaaS POV), on Supply's 'Actively Allocating' list. Its plan was filed in the
-- platform 11/20 (Law, 91 -> 227 -> 137 ECs w/c 11/23 - 12/07) and reaches the tracker through 01 step 0a2. Platform
-- project 'Hue' (865d93e3, created 11/18) holds 10 pipelines: LGL_Hue(v1/v3)_WS1_EQ / WS2_RQR / WS3_HP, 'Hue', archives
-- and TESTLGLHUE. Map BY PLATFORM PROJECT (the Zencastr shape) so new work streams are picked up nightly; MS_XW_F's
-- %test% gate drops TESTLGLHUE. One plan domain, so D_PIPELINE ALL -> 'Law' (the Kora shape).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Hue', p.PIPELINE_ID, p.NAME
FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p
WHERE p.PROJECT_ID = '865d93e3-d7fb-4028-8cd9-4d7f0a8d12ea'
  AND NOT COALESCE(p._FIVETRAN_DELETED, FALSE)
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);
DELETE FROM MS_CHOSEN_METHOD WHERE CODENAME = 'Hue';
INSERT INTO MS_CHOSEN_METHOD (CODENAME, METHOD) VALUES ('Hue', 'D_PIPELINE');
DELETE FROM MS_DOMAIN_RULES WHERE CODENAME = 'Hue';
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN) VALUES ('Hue', 'D_PIPELINE', 'ALL', '*', 'Law');
INSERT INTO MS_DOMAIN_RULES (CODENAME, METHOD, RULE_TYPE, PATTERN, PLAN_DOMAIN)
SELECT 'Hue', m.METHOD, 'NOSCAN', '*', ''
FROM (SELECT 'B_TASKTAG' METHOD UNION ALL SELECT 'C_FORM'
      UNION ALL SELECT 'E_SKILLTAG' UNION ALL SELECT 'F_USERTAG') m;

-- ---------------------------------------------------------------------------- step 3y13
-- 2026-12-14, Matt: track metrics for the Red Team Pilot (Airtable "[(Internal) Snorkel DaaS] Red Team Pilot",
-- record recWd33mKE6bkJ1VG, Actively Allocating; Pawan's 12/11 allocations "ALE Red Team" and "TB-Sci Red Team").
-- The pilot has one pipeline under each of two platform projects that also hold other work, so map BY PIPELINE ID,
-- not by platform project: 33d7e3c6 = ALE-RedTeam-Offline (platform project ALE), 69caf43d = TB-Science-RedTeam-Offline.
-- Codename 'Red Team Pilot' matches the dashboard's hand codename for that Airtable record (SPD_CODENAMES).
-- No domain rules yet: the pilot has no filed plan with domains.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Red Team Pilot', p.PIPELINE_ID, p.NAME
FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p
WHERE p.PIPELINE_ID IN ('33d7e3c6-c8b4-49ce-a854-80e6f6bba050', '69caf43d-c1fd-4b10-87a9-5cf7e1ccdaf6')
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);

-- ---------------------------------------------------------------------------- step 3y14
-- 2026-12-14, Matt: map Cheetah-Analog-Task-Idea-Generation (738e8e76) to the analog chip design project (Airtable
-- "[Mistral AI] BDD - Analog chip design (DaaS Pilot) (DaaS POV)", record recoVyUCkZe7xBlT0), not to Cheetah (the SRW chip
-- design work, recYOe3CPXHkHLtAA), even though the pipeline sits under the Cheetah platform project. By pipeline id only.
-- Codename 'Mistral Analog Chip' matches the dashboard's hand codename for that record (SPD_CODENAMES).
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'Mistral Analog Chip', p.PIPELINE_ID, p.NAME
FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p
WHERE p.PIPELINE_ID = '738e8e76-6d5d-4423-ba8c-704195956abf'
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);

-- ---------------------------------------------------------------------------- step 3y15
-- 2026-12-14, Matt: "Update copperhead pipeline mapping. These are the only active ones: 076c70d4, 5f88784c, 9ff1d766.
-- The others currently mapped should be noted as paused or inactive going forward."
-- Active (open window): 076c70d4 Copperhead Asset and Workflow Validation, 5f88784c Copperhead Task Realism,
-- 9ff1d766 Copperhead Verifier Quality. Every other Copperhead crosswalk pipeline gets ACTIVE_TO = 2026-12-06: its
-- history still counts, nothing from 12/6 on does. None of the 22 had any work on or after 12/6, so this changes no
-- count. 12/6, not 12/7: the dashboard (20_numbers MS_PD_PIPE_F) keeps a pipeline when ACTIVE_TO >= the week start,
-- so a 12/7 close still showed as counted in the week of 12/7. Listed by id, NOT "all Copperhead except three", so a pipeline
-- added later starts open. Of these, only c305f40d Copperhead Task Validation had recent work (8 experts, last 12/3).
-- The dashboard reads the same window (SPD_COUNTED) and lists these as "outside its crosswalk dates".
MERGE INTO MS_XWALK_CUTOFF t
USING (SELECT x.CODENAME, x.PROJECT_ID, x.NAME FROM MS_PROJ_XWALK x WHERE x.CODENAME = 'Copperhead' AND x.PROJECT_ID IN (
    'eddc9996-0ff3-47ab-a799-7c7638587b7b', 'b070f423-f061-4eef-bb26-4eb3445fd318', '21e28453-4e0d-4be6-9da1-5f7efcdc9fe8',
    'f1c5669a-96df-4889-b3bd-281c42aef9b8', 'a08d2914-a1e4-432d-925c-d6935127e2d9', 'c305f40d-12d4-4a96-b2a1-e48d134607c0',
    'b001e403-3d12-4900-b644-7497ca9504cf', 'a6d58447-760b-41ce-9f48-da2b065056a6', 'fc1a4972-ae2f-4188-b58b-e65fb81564b4',
    '13fdcbec-3520-400b-bb88-5c2b01b51a28', '0609fd35-0e76-40b8-b62f-ca2b4f7bcd55', 'df2d4394-725c-4ce1-a086-b6dd61ad37b6',
    'f1c08f7e-248c-4019-8c1e-70e2edc3ba74', '438d837a-c970-475b-a3ea-f05b79771c00', '0b298b73-29cd-4329-91fb-1468e809c9c6',
    '596322b3-eb8f-4e90-a7f4-600f2b75b55b', '217e2b9e-0179-4242-bd4e-da30bb8c7083', '4a32f1c1-e305-48a9-bd55-38e51d7556cb',
    '1665e288-2341-4d06-bc5d-e54cbf88f37e', 'f8ef97a7-8202-4559-8528-4a77361e40cb', '690b9269-190d-400e-adfb-d1f354f139d3',
    'd1ba4275-8d06-4030-89c1-5f93bd63e42f')) s
  ON t.PROJECT_ID = s.PROJECT_ID AND t.CODENAME = s.CODENAME
WHEN MATCHED THEN UPDATE SET ACTIVE_TO = '2026-12-06', REASON = 'Copperhead paused or inactive pipeline (Matt 12/14); only 076c70d4, 5f88784c, 9ff1d766 active'
WHEN NOT MATCHED THEN INSERT (CODENAME, PROJECT_ID, NAME, ACTIVE_FROM, ACTIVE_TO, REASON)
  VALUES (s.CODENAME, s.PROJECT_ID, s.NAME, NULL, '2026-12-06', 'Copperhead paused or inactive pipeline (Matt 12/14); only 076c70d4, 5f88784c, 9ff1d766 active');

-- ---------------------------------------------------------------------------- step 3y16
-- 2026-12-15, Matt: two active production pipelines were in neither map.
--  * 8c3fe808 HC-Leo-Imaging (platform project "Leo", 30 experts, work through 12/15) is the production queue for
--    Airtable "[(Internal) Snorkel DaaS] HC SDS - Medical Imaging Interpretation" (recSCjHV2GPG86CE4, codename HC-Leo).
--    The dashboard's name match missed it because the platform project is "Leo", not "HC-Leo".
--  * eda0dabb telemanus_openended (platform project Telemanus, 122 experts in the week to 12/15, opened 12/8) is
--    Telemanus's open-ended queue. Its three other pipelines were already here. Telemanus is off the Airtable list,
--    so the dashboard's matcher never looks at its pipelines.
-- By pipeline id only.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT v.CODENAME, p.PIPELINE_ID, p.NAME
FROM (SELECT 'HC-Leo' CODENAME, '8c3fe808-46e3-467f-8744-041b5a1775d3' PIPELINE_ID
      UNION ALL SELECT 'Telemanus', 'eda0dabb-72d3-4716-b7f6-da3de669c063') v
JOIN SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p ON p.PIPELINE_ID = v.PIPELINE_ID
WHERE NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);

-- ---------------------------------------------------------------------------- step 3y17
-- 2026-12-17, Matt: pipeline 38fdaf62 (Koala Samples v2) belongs to [TML] CritPT (recJuDlKPAAicVYUd, codename
-- "TML CritPT"). By pipeline id only.
INSERT INTO MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME)
SELECT 'TML CritPT', p.PIPELINE_ID, p.NAME
FROM SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p
WHERE p.PIPELINE_ID = '38fdaf62-3eff-4e6d-b658-c2e4ee8e5012'
  AND NOT EXISTS (SELECT 1 FROM MS_PROJ_XWALK x WHERE x.PROJECT_ID = p.PIPELINE_ID);

-- ---------------------------------------------------------------------------- step 3z
-- ⭐ 2026-09-23: RE-TEST THE AUTO-ADMISSION FLAGS AFTER THIS FILE HAS RUN. MS_RAMP_XW_AUTO is built
-- in 01, BEFORE this file adds pipelines and rules, so a project classified here (Lupine, 09-23)
-- still read HAS_PIPELINES/HAS_RULES = FALSE for the rest of the run and 07 greyed it as "not yet
-- classified" for one extra day. Keep this as the LAST step of 03 so every addition above counts.
-- Rebuilt with the SAME statement 01 uses (a correlated UPDATE ... SET EXISTS is not safe here).
CREATE OR REPLACE TABLE MS_RAMP_XW_AUTO
  COMMENT = 'Rows MS_RAMP_XW admitted automatically this run, with whether the project is also wired for actives/DP. Printed by 06 so an auto-admission is never silent. Re-tested at the end of 03 (2026-09-23).'
AS
SELECT x.EXT, x.CODENAME, x.IN_TRACKER, x.SOURCE,
       EXISTS (SELECT 1 FROM MS_PROJ_XWALK p WHERE p.CODENAME = x.CODENAME) AS HAS_PIPELINES,
       EXISTS (SELECT 1 FROM MS_DOMAIN_RULES r WHERE r.CODENAME = x.CODENAME) AS HAS_RULES
FROM MS_RAMP_XW x
WHERE x.SOURCE <> 'manual';


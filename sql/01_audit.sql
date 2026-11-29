-- Stage 4.1: Audit Staging Tables
-- Verifies primary key uniqueness, referential integrity, and domain bounds
-- before building the star schema. Zero failures required to proceed.

SELECT
    'stg_policies_unique_policy_id' AS check_name,
    COUNT(*) - COUNT(DISTINCT policy_id) AS failed_count,
    CASE WHEN COUNT(*) = COUNT(DISTINCT policy_id) THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_policies

UNION ALL

SELECT
    'stg_claims_no_orphan_policy_id' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_claims c
LEFT JOIN stg_policies p ON c.policy_id = p.policy_id
WHERE p.policy_id IS NULL

UNION ALL

SELECT
    'stg_policies_driver_age_ge_18' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_policies
WHERE driver_age < 18 OR driver_age IS NULL

UNION ALL

SELECT
    'stg_policies_bonus_malus_50_to_350' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_policies
WHERE bonus_malus < 50 OR bonus_malus > 350 OR bonus_malus IS NULL

UNION ALL

SELECT
    'stg_policies_exposure_gt_0_le_1' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_policies
WHERE exposure <= 0 OR exposure > 1.0 OR exposure IS NULL

UNION ALL

SELECT
    'stg_claims_incurred_amount_gt_0' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_claims
WHERE incurred_amount <= 0 OR incurred_amount IS NULL

UNION ALL

SELECT
    'stg_claims_paid_plus_reserve_eq_incurred' AS check_name,
    COUNT(*) AS failed_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM stg_claims
WHERE ABS((paid_amount + case_reserve) - incurred_amount) > 0.01;

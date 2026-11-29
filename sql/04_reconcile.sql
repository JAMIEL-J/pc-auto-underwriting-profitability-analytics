-- Stage 5: Financial Reconciliation Gate
-- Hard stop if any variance between staging and star-schema fact tables is non-zero.

WITH policy_recon AS (
    SELECT
        'earned_premium_sum' AS metric_name,
        ROUND((SELECT SUM(earned_premium) FROM stg_policies), 2) AS staging_value,
        ROUND((SELECT SUM(earned_premium) FROM fact_policies), 2) AS fact_value
    UNION ALL
    SELECT
        'exposure_sum' AS metric_name,
        ROUND((SELECT SUM(exposure) FROM stg_policies), 4) AS staging_value,
        ROUND((SELECT SUM(exposure) FROM fact_policies), 4) AS fact_value
    UNION ALL
    SELECT
        'written_premium_sum' AS metric_name,
        ROUND((SELECT SUM(written_premium) FROM stg_policies), 2) AS staging_value,
        ROUND((SELECT SUM(written_premium) FROM fact_policies), 2) AS fact_value
    UNION ALL
    SELECT
        'commission_cost_sum' AS metric_name,
        ROUND((SELECT SUM(commission_cost) FROM stg_policies), 2) AS staging_value,
        ROUND((SELECT SUM(commission_cost) FROM fact_policies), 2) AS fact_value
    UNION ALL
    SELECT
        'operating_expense_sum' AS metric_name,
        ROUND((SELECT SUM(operating_expense) FROM stg_policies), 2) AS staging_value,
        ROUND((SELECT SUM(operating_expense) FROM fact_policies), 2) AS fact_value
),
claim_recon AS (
    SELECT
        'incurred_amount_sum' AS metric_name,
        ROUND((SELECT SUM(incurred_amount) FROM stg_claims), 2) AS staging_value,
        ROUND((SELECT SUM(incurred_amount) FROM fact_claims), 2) AS fact_value
    UNION ALL
    SELECT
        'claim_id_count' AS metric_name,
        CAST((SELECT COUNT(claim_id) FROM stg_claims) AS DOUBLE) AS staging_value,
        CAST((SELECT COUNT(claim_id) FROM fact_claims) AS DOUBLE) AS fact_value
    UNION ALL
    SELECT
        'paid_amount_sum' AS metric_name,
        ROUND((SELECT SUM(paid_amount) FROM stg_claims), 2) AS staging_value,
        ROUND((SELECT SUM(paid_amount) FROM fact_claims), 2) AS fact_value
    UNION ALL
    SELECT
        'case_reserve_sum' AS metric_name,
        ROUND((SELECT SUM(case_reserve) FROM stg_claims), 2) AS staging_value,
        ROUND((SELECT SUM(case_reserve) FROM fact_claims), 2) AS fact_value
),
all_recon AS (
    SELECT * FROM policy_recon
    UNION ALL
    SELECT * FROM claim_recon
)
SELECT
    metric_name,
    staging_value,
    fact_value,
    ROUND(fact_value - staging_value, 4) AS variance,
    CASE WHEN ROUND(fact_value - staging_value, 4) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM all_recon;

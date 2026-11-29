-- Stage 6: SQL Validation Views & Tail-Risk Cuts
-- Pre-aggregates fact_claims to policy_id grain inside a CTE before joining to
-- fact_policies to prevent fan-out, computes 99th-percentile attritional cap,
-- and builds ground-truth validation views for BI QA.

-- 1. Base Policy + Pre-Aggregated Claims View (Fan-out-proof)
CREATE OR REPLACE VIEW vw_policy_claims_summary AS
WITH p99_cutoff AS (
    SELECT PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY incurred_amount) AS p99_threshold
    FROM fact_claims
),
claims_by_policy AS (
    SELECT
        fc.policy_id,
        COUNT(fc.claim_id) AS claim_count,
        SUM(fc.incurred_amount) AS incurred_amount,
        SUM(LEAST(fc.incurred_amount, p99.p99_threshold)) AS attritional_incurred_amount,
        SUM(fc.paid_amount) AS paid_amount,
        SUM(fc.case_reserve) AS case_reserve
    FROM fact_claims fc
    CROSS JOIN p99_cutoff p99
    GROUP BY fc.policy_id
)
SELECT
    fp.policy_id,
    fp.driver_key,
    fp.vehicle_key,
    fp.region_key,
    fp.policy_start_date_key,
    fp.exposure,
    fp.written_premium,
    fp.earned_premium,
    fp.commission_cost,
    fp.operating_expense,
    COALESCE(cbp.claim_count, 0) AS claim_count,
    COALESCE(cbp.incurred_amount, 0.0) AS incurred_amount,
    COALESCE(cbp.attritional_incurred_amount, 0.0) AS attritional_incurred_amount,
    COALESCE(cbp.paid_amount, 0.0) AS paid_amount,
    COALESCE(cbp.case_reserve, 0.0) AS case_reserve
FROM fact_policies fp
LEFT JOIN claims_by_policy cbp
    ON fp.policy_id = cbp.policy_id;


-- 2. Portfolio Headline KPIs & 99th-Percentile Cutoff
CREATE OR REPLACE VIEW vw_portfolio_kpi AS
WITH p99_cutoff AS (
    SELECT PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY incurred_amount) AS p99_threshold
    FROM fact_claims
)
SELECT
    COUNT(*) AS policy_count,
    ROUND(SUM(exposure), 2) AS total_exposure,
    SUM(claim_count) AS total_claims,
    ROUND(SUM(earned_premium), 2) AS total_earned_premium,
    ROUND(SUM(incurred_amount), 2) AS total_incurred_amount,
    ROUND(SUM(attritional_incurred_amount), 2) AS total_attritional_incurred,
    ROUND((SELECT p99_threshold FROM p99_cutoff), 2) AS p99_claim_cutoff,
    ROUND(SUM(commission_cost) + SUM(operating_expense), 2) AS total_expenses,
    ROUND(SUM(earned_premium) - SUM(incurred_amount) - SUM(commission_cost) - SUM(operating_expense), 2) AS underwriting_margin,
    ROUND(SUM(incurred_amount) / NULLIF(SUM(earned_premium), 0), 6) AS loss_ratio,
    ROUND(SUM(attritional_incurred_amount) / NULLIF(SUM(earned_premium), 0), 6) AS attritional_loss_ratio,
    ROUND((SUM(commission_cost) + SUM(operating_expense)) / NULLIF(SUM(earned_premium), 0), 6) AS expense_ratio,
    ROUND((SUM(incurred_amount) + SUM(commission_cost) + SUM(operating_expense)) / NULLIF(SUM(earned_premium), 0), 6) AS combined_ratio,
    ROUND(SUM(claim_count) / NULLIF(SUM(exposure), 0), 6) AS claim_frequency,
    ROUND(SUM(incurred_amount) / NULLIF(SUM(claim_count), 0), 2) AS claim_severity,
    ROUND(SUM(incurred_amount) / NULLIF(SUM(exposure), 0), 2) AS pure_premium
FROM vw_policy_claims_summary;


-- 3. Summary Cut by Region
CREATE OR REPLACE VIEW vw_cut_region AS
SELECT
    dr.region,
    COUNT(*) AS policy_count,
    ROUND(SUM(pcs.exposure), 2) AS total_exposure,
    SUM(pcs.claim_count) AS total_claims,
    ROUND(SUM(pcs.earned_premium), 2) AS earned_premium,
    ROUND(SUM(pcs.incurred_amount), 2) AS incurred_amount,
    ROUND(SUM(pcs.attritional_incurred_amount), 2) AS attritional_incurred,
    ROUND(SUM(pcs.earned_premium) - SUM(pcs.incurred_amount) - SUM(pcs.commission_cost) - SUM(pcs.operating_expense), 2) AS underwriting_margin,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS loss_ratio,
    ROUND(SUM(pcs.attritional_incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS attritional_loss_ratio,
    ROUND((SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS expense_ratio,
    ROUND((SUM(pcs.incurred_amount) + SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS combined_ratio,
    ROUND(SUM(pcs.claim_count) / NULLIF(SUM(pcs.exposure), 0), 6) AS claim_frequency,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.claim_count), 0), 2) AS claim_severity,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.exposure), 0), 2) AS pure_premium
FROM vw_policy_claims_summary pcs
INNER JOIN dim_region dr ON pcs.region_key = dr.region_key
GROUP BY dr.region
ORDER BY combined_ratio DESC;


-- 4. Summary Cut by Driver Age Band
CREATE OR REPLACE VIEW vw_cut_driver_age_band AS
SELECT
    dd.driver_age_band,
    COUNT(*) AS policy_count,
    ROUND(SUM(pcs.exposure), 2) AS total_exposure,
    SUM(pcs.claim_count) AS total_claims,
    ROUND(SUM(pcs.earned_premium), 2) AS earned_premium,
    ROUND(SUM(pcs.incurred_amount), 2) AS incurred_amount,
    ROUND(SUM(pcs.attritional_incurred_amount), 2) AS attritional_incurred,
    ROUND(SUM(pcs.earned_premium) - SUM(pcs.incurred_amount) - SUM(pcs.commission_cost) - SUM(pcs.operating_expense), 2) AS underwriting_margin,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS loss_ratio,
    ROUND(SUM(pcs.attritional_incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS attritional_loss_ratio,
    ROUND((SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS expense_ratio,
    ROUND((SUM(pcs.incurred_amount) + SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS combined_ratio,
    ROUND(SUM(pcs.claim_count) / NULLIF(SUM(pcs.exposure), 0), 6) AS claim_frequency,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.claim_count), 0), 2) AS claim_severity,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.exposure), 0), 2) AS pure_premium
FROM vw_policy_claims_summary pcs
INNER JOIN dim_driver dd ON pcs.driver_key = dd.driver_key
GROUP BY dd.driver_age_band
ORDER BY combined_ratio DESC;


-- 5. Summary Cut by Vehicle Power Band
CREATE OR REPLACE VIEW vw_cut_veh_power_band AS
SELECT
    dv.veh_power_band,
    COUNT(*) AS policy_count,
    ROUND(SUM(pcs.exposure), 2) AS total_exposure,
    SUM(pcs.claim_count) AS total_claims,
    ROUND(SUM(pcs.earned_premium), 2) AS earned_premium,
    ROUND(SUM(pcs.incurred_amount), 2) AS incurred_amount,
    ROUND(SUM(pcs.attritional_incurred_amount), 2) AS attritional_incurred,
    ROUND(SUM(pcs.earned_premium) - SUM(pcs.incurred_amount) - SUM(pcs.commission_cost) - SUM(pcs.operating_expense), 2) AS underwriting_margin,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS loss_ratio,
    ROUND(SUM(pcs.attritional_incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS attritional_loss_ratio,
    ROUND((SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS expense_ratio,
    ROUND((SUM(pcs.incurred_amount) + SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS combined_ratio,
    ROUND(SUM(pcs.claim_count) / NULLIF(SUM(pcs.exposure), 0), 6) AS claim_frequency,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.claim_count), 0), 2) AS claim_severity,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.exposure), 0), 2) AS pure_premium
FROM vw_policy_claims_summary pcs
INNER JOIN dim_vehicle dv ON pcs.vehicle_key = dv.vehicle_key
GROUP BY dv.veh_power_band
ORDER BY combined_ratio DESC;


-- 6. Summary Cut by Bonus-Malus Tier
CREATE OR REPLACE VIEW vw_cut_bonus_malus_tier AS
SELECT
    dd.bonus_malus_tier,
    COUNT(*) AS policy_count,
    ROUND(SUM(pcs.exposure), 2) AS total_exposure,
    SUM(pcs.claim_count) AS total_claims,
    ROUND(SUM(pcs.earned_premium), 2) AS earned_premium,
    ROUND(SUM(pcs.incurred_amount), 2) AS incurred_amount,
    ROUND(SUM(pcs.attritional_incurred_amount), 2) AS attritional_incurred,
    ROUND(SUM(pcs.earned_premium) - SUM(pcs.incurred_amount) - SUM(pcs.commission_cost) - SUM(pcs.operating_expense), 2) AS underwriting_margin,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS loss_ratio,
    ROUND(SUM(pcs.attritional_incurred_amount) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS attritional_loss_ratio,
    ROUND((SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS expense_ratio,
    ROUND((SUM(pcs.incurred_amount) + SUM(pcs.commission_cost) + SUM(pcs.operating_expense)) / NULLIF(SUM(pcs.earned_premium), 0), 6) AS combined_ratio,
    ROUND(SUM(pcs.claim_count) / NULLIF(SUM(pcs.exposure), 0), 6) AS claim_frequency,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.claim_count), 0), 2) AS claim_severity,
    ROUND(SUM(pcs.incurred_amount) / NULLIF(SUM(pcs.exposure), 0), 2) AS pure_premium
FROM vw_policy_claims_summary pcs
INNER JOIN dim_driver dd ON pcs.driver_key = dd.driver_key
GROUP BY dd.bonus_malus_tier
ORDER BY combined_ratio DESC;

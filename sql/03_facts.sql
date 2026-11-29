-- Stage 4.3: Build Fact Tables (Policy Grain & Claim Grain)
-- Keeps fact_policies and fact_claims strictly separate to prevent fan-out.

CREATE OR REPLACE TABLE fact_policies AS
SELECT
    p.policy_id,
    dd.driver_key,
    dv.vehicle_key,
    dr.region_key,
    CAST(STRFTIME(p.policy_start_date::DATE, '%Y%m%d') AS INTEGER) AS policy_start_date_key,
    CAST(STRFTIME(p.policy_end_date::DATE, '%Y%m%d') AS INTEGER) AS policy_end_date_key,
    p.exposure,
    p.claim_nb,
    p.written_premium,
    p.earned_premium,
    p.commission_cost,
    p.operating_expense
FROM stg_policies p
INNER JOIN dim_driver dd
    ON p.driver_age = dd.driver_age
   AND p.bonus_malus = dd.bonus_malus
INNER JOIN dim_vehicle dv
    ON p.veh_power = dv.veh_power
   AND p.veh_age = dv.veh_age
   AND p.veh_brand = dv.veh_brand
   AND p.veh_gas = dv.veh_gas
INNER JOIN dim_region dr
    ON p.region = dr.region
   AND p.area = dr.area
   AND CASE
           WHEN p.density < 100 THEN 'Rural (<100)'
           WHEN p.density < 1000 THEN 'Suburban (100-999)'
           WHEN p.density < 5000 THEN 'Urban (1000-4999)'
           ELSE 'Dense Metro (5000+)'
       END = dr.density_band;


CREATE OR REPLACE TABLE fact_claims AS
SELECT
    c.claim_id,
    c.policy_id,
    fp.driver_key,
    fp.vehicle_key,
    fp.region_key,
    fp.policy_start_date_key,
    CAST(STRFTIME(c.loss_date::DATE, '%Y%m%d') AS INTEGER) AS loss_date_key,
    CAST(STRFTIME(c.report_date::DATE, '%Y%m%d') AS INTEGER) AS report_date_key,
    CASE
        WHEN c.close_date IS NOT NULL
        THEN CAST(STRFTIME(c.close_date::DATE, '%Y%m%d') AS INTEGER)
        ELSE NULL
    END AS close_date_key,
    c.claim_status,
    c.incurred_amount,
    c.paid_amount,
    c.case_reserve,
    CASE
        WHEN c.close_date IS NOT NULL
        THEN DATE_DIFF('day', c.report_date::DATE, c.close_date::DATE)
        ELSE NULL
    END AS cycle_time_days
FROM stg_claims c
INNER JOIN fact_policies fp
    ON c.policy_id = fp.policy_id;

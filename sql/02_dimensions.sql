-- Stage 4.2: Build Dimension Tables
-- Creates dim_driver, dim_vehicle, dim_region, and dim_date with surrogate keys.

CREATE OR REPLACE TABLE dim_driver AS
WITH distinct_drivers AS (
    SELECT DISTINCT
        driver_age,
        CASE
            WHEN driver_age < 25 THEN '18-24 (Young)'
            WHEN driver_age < 35 THEN '25-34 (Early Career)'
            WHEN driver_age < 60 THEN '35-59 (Prime)'
            ELSE '60+ (Senior)'
        END AS driver_age_band,
        bonus_malus,
        CASE
            WHEN bonus_malus = 50 THEN '50 (Max Discount)'
            WHEN bonus_malus < 100 THEN '51-99 (Discount)'
            WHEN bonus_malus = 100 THEN '100 (Base)'
            WHEN bonus_malus <= 150 THEN '101-150 (Moderate Malus)'
            ELSE '151+ (High Malus)'
        END AS bonus_malus_tier
    FROM stg_policies
)
SELECT
    ROW_NUMBER() OVER (ORDER BY driver_age, bonus_malus) AS driver_key,
    driver_age,
    driver_age_band,
    bonus_malus,
    bonus_malus_tier
FROM distinct_drivers;


CREATE OR REPLACE TABLE dim_vehicle AS
WITH distinct_vehicles AS (
    SELECT DISTINCT
        veh_power,
        CASE
            WHEN veh_power <= 5 THEN 'Low (<=5)'
            WHEN veh_power <= 7 THEN 'Medium (6-7)'
            WHEN veh_power <= 10 THEN 'High (8-10)'
            ELSE 'Very High (11+)'
        END AS veh_power_band,
        veh_age,
        CASE
            WHEN veh_age <= 2 THEN '0-2 yrs (New)'
            WHEN veh_age <= 5 THEN '3-5 yrs (Recent)'
            WHEN veh_age <= 10 THEN '6-10 yrs (Mature)'
            ELSE '11+ yrs (Aged)'
        END AS veh_age_band,
        veh_brand,
        veh_gas
    FROM stg_policies
)
SELECT
    ROW_NUMBER() OVER (ORDER BY veh_power, veh_age, veh_brand, veh_gas) AS vehicle_key,
    veh_power,
    veh_power_band,
    veh_age,
    veh_age_band,
    veh_brand,
    veh_gas
FROM distinct_vehicles;


CREATE OR REPLACE TABLE dim_region AS
WITH distinct_regions AS (
    SELECT DISTINCT
        region,
        area,
        CASE
            WHEN density < 100 THEN 'Rural (<100)'
            WHEN density < 1000 THEN 'Suburban (100-999)'
            WHEN density < 5000 THEN 'Urban (1000-4999)'
            ELSE 'Dense Metro (5000+)'
        END AS density_band
    FROM stg_policies
)
SELECT
    ROW_NUMBER() OVER (ORDER BY region, area, density_band) AS region_key,
    region,
    area,
    density_band
FROM distinct_regions;


CREATE OR REPLACE TABLE dim_date AS
WITH date_bounds AS (
    SELECT
        MIN(min_dt)::DATE AS start_date,
        MAX(max_dt)::DATE AS end_date
    FROM (
        SELECT MIN(policy_start_date) AS min_dt, MAX(policy_end_date) AS max_dt FROM stg_policies
        UNION ALL
        SELECT MIN(loss_date) AS min_dt, MAX(COALESCE(close_date, report_date)) AS max_dt FROM stg_claims
    ) t
),
date_series AS (
    SELECT UNNEST(GENERATE_SERIES(start_date, end_date, INTERVAL 1 DAY))::DATE AS full_date
    FROM date_bounds
)
SELECT
    CAST(STRFTIME(full_date, '%Y%m%d') AS INTEGER) AS date_key,
    full_date,
    EXTRACT(YEAR FROM full_date)::INTEGER AS year,
    EXTRACT(QUARTER FROM full_date)::INTEGER AS quarter,
    EXTRACT(MONTH FROM full_date)::INTEGER AS month_num,
    STRFTIME(full_date, '%b') AS month_name,
    STRFTIME(full_date, '%Y-%m') AS year_month,
    EXTRACT(DAYOFWEEK FROM full_date)::INTEGER AS day_of_week
FROM date_series;

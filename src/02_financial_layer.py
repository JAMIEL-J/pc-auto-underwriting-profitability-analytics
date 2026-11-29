"""Stage 3: Build the Deterministic Financial Layer & Export to DuckDB.

Reads sanitized Parquet files from `data/processed/`, applies a fixed-seed
actuarial tariff, expense structure, and claims lifecycle model, calibrates
the base rate so the portfolio Combined Ratio lands between 102% and 105%,
and exports `stg_policies` and `stg_claims` into DuckDB.
"""

from __future__ import annotations

import logging
from pathlib import Path

import duckdb
import numpy as np
import pandas as pd

PROJECT_ROOT = Path(__file__).resolve().parent.parent
PROCESSED_DIR = PROJECT_ROOT / "data" / "processed"
DB_PATH = PROJECT_ROOT / "data" / "auto_insurance.duckdb"
LOG_FILE = PROJECT_ROOT / "logs" / "financial_layer.log"

RANDOM_SEED = 42
COMMISSION_RATE = 0.12
OPERATING_EXPENSE_RATE = 0.14
TARGET_COMBINED_RATIO = 1.035  # Midpoint of 102% - 105%


def setup_logger() -> logging.Logger:
    """Configure dual console + file logger for financial layer build."""
    LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("financial_layer")
    logger.setLevel(logging.INFO)
    logger.handlers.clear()

    formatter = logging.Formatter("%(asctime)s | %(levelname)s | %(message)s")

    file_handler = logging.FileHandler(LOG_FILE, mode="w", encoding="utf-8")
    file_handler.setFormatter(formatter)
    logger.addHandler(file_handler)

    stream_handler = logging.StreamHandler()
    stream_handler.setFormatter(formatter)
    logger.addHandler(stream_handler)
    return logger


def compute_tariff_score(policies: pd.DataFrame) -> pd.Series:
    """Compute deterministic multiplicative tariff relativities per policy."""
    # Driver age relativity (U-shaped: young and senior drivers carry surcharges)
    age = policies["driver_age"]
    age_rel = np.select(
        [age < 25, age < 35, age < 60, age >= 60],
        [1.45, 1.10, 1.00, 1.15],
        default=1.00,
    )

    # Vehicle power relativity (higher horsepower -> higher surcharge)
    power = policies["veh_power"]
    power_rel = np.select(
        [power <= 5, power <= 7, power <= 10, power > 10],
        [0.92, 1.00, 1.15, 1.35],
        default=1.00,
    )

    # Bonus-Malus relativity (French-style 50 = max discount, >100 = malus)
    bm_rel = (policies["bonus_malus"] / 100.0) ** 0.85

    # Deterministic region relativity derived from sorted unique region codes
    unique_regions = sorted(policies["region"].unique())
    region_map = {
        reg: round(0.92 + 0.012 * idx, 4) for idx, reg in enumerate(unique_regions)
    }
    region_rel = policies["region"].map(region_map).astype("float64")

    return pd.Series(
        age_rel * power_rel * bm_rel * region_rel,
        index=policies.index,
        dtype="float64",
    )


def build_policies_financials(
    policies: pd.DataFrame,
    total_incurred: float,
    rng: np.random.Generator,
    logger: logging.Logger,
) -> pd.DataFrame:
    """Add tariff premiums, expenses, and policy start/end dates."""
    df = policies.copy()
    tariff_score = compute_tariff_score(df)

    # Solve base_rate deterministically to hit TARGET_COMBINED_RATIO
    expense_rate = COMMISSION_RATE + OPERATING_EXPENSE_RATE
    denom = TARGET_COMBINED_RATIO * float((tariff_score * df["exposure"]).sum()) - (
        expense_rate * float(tariff_score.sum())
    )
    base_rate = round(total_incurred / denom, 2)

    df["written_premium"] = np.round(base_rate * tariff_score, 2)
    df["earned_premium"] = np.round(df["written_premium"] * df["exposure"], 2)
    df["commission_cost"] = np.round(df["written_premium"] * COMMISSION_RATE, 2)
    df["operating_expense"] = np.round(df["written_premium"] * OPERATING_EXPENSE_RATE, 2)

    # Deterministic policy effective dates in 2023
    start_offsets = rng.integers(0, 365, size=len(df))
    base_date = pd.Timestamp("2023-01-01")
    df["policy_start_date"] = base_date + pd.to_timedelta(start_offsets, unit="D")
    duration_days = np.maximum(1, np.round(df["exposure"] * 365).astype("int64"))
    df["policy_end_date"] = df["policy_start_date"] + pd.to_timedelta(
        duration_days, unit="D"
    )

    total_ep = float(df["earned_premium"].sum())
    total_comm = float(df["commission_cost"].sum())
    total_opex = float(df["operating_expense"].sum())
    loss_ratio = total_incurred / total_ep
    expense_ratio = (total_comm + total_opex) / total_ep
    combined_ratio = loss_ratio + expense_ratio

    logger.info(
        "Calibrated base_rate=%.2f | LossRatio=%.4f | ExpenseRatio=%.4f | CombinedRatio=%.4f",
        base_rate,
        loss_ratio,
        expense_ratio,
        combined_ratio,
    )
    return df


def build_claims_lifecycle(
    claims: pd.DataFrame,
    policies: pd.DataFrame,
    rng: np.random.Generator,
    logger: logging.Logger,
) -> pd.DataFrame:
    """Assign sequential claim_id, lifecycle dates, status, paid_amount, and case_reserve."""
    df = claims.sort_values(["policy_id", "claim_amount"], kind="mergesort").reset_index(
        drop=True
    )
    df["claim_id"] = np.arange(1, len(df) + 1, dtype="int64")
    df["incurred_amount"] = np.round(df["claim_amount"].astype("float64"), 2)

    # Merge policy dates onto claims to bound loss_date within coverage period
    policy_dates = policies[["policy_id", "policy_start_date", "policy_end_date"]]
    df = df.merge(policy_dates, on="policy_id", how="left", validate="many_to_one")

    policy_span = (
        (df["policy_end_date"] - df["policy_start_date"]).dt.days.clip(lower=1).to_numpy()
    )
    loss_offset = rng.integers(0, policy_span, size=len(df))
    df["loss_date"] = df["policy_start_date"] + pd.to_timedelta(loss_offset, unit="D")

    report_lag = rng.integers(0, 15, size=len(df))
    df["report_date"] = df["loss_date"] + pd.to_timedelta(report_lag, unit="D")

    # Larger claims have higher probability of remaining open and longer cycle times
    high_sev_flag = df["incurred_amount"] >= df["incurred_amount"].quantile(0.90)
    open_prob = np.where(high_sev_flag, 0.35, 0.15)
    is_open = rng.random(len(df)) < open_prob
    df["claim_status"] = np.where(is_open, "Open", "Closed")

    # Closed claims settle in 7..180 days (longer for high severity); open claims have NULL close_date
    settle_days = np.where(
        high_sev_flag,
        rng.integers(45, 210, size=len(df)),
        rng.integers(7, 95, size=len(df)),
    )
    df["close_date"] = pd.NaT
    closed_mask = ~is_open
    df.loc[closed_mask, "close_date"] = df.loc[closed_mask, "report_date"] + pd.to_timedelta(
        settle_days[closed_mask], unit="D"
    )

    # Split incurred_amount into paid_amount + case_reserve (exact cent reconciliation)
    paid_fraction = np.where(is_open, rng.uniform(0.20, 0.70, size=len(df)), 1.0)
    df["paid_amount"] = np.round(df["incurred_amount"] * paid_fraction, 2)
    df["case_reserve"] = np.round(df["incurred_amount"] - df["paid_amount"], 2)

    # Drop temporary policy date columns from claims staging table
    df = df[
        [
            "claim_id",
            "policy_id",
            "claim_amount",
            "incurred_amount",
            "paid_amount",
            "case_reserve",
            "claim_status",
            "loss_date",
            "report_date",
            "close_date",
        ]
    ].copy()

    logger.info(
        "Claims lifecycle built | rows=%d | open_claims=%d | closed_claims=%d",
        len(df),
        int(is_open.sum()),
        int(closed_mask.sum()),
    )
    return df


def export_to_duckdb(
    stg_policies: pd.DataFrame, stg_claims: pd.DataFrame, logger: logging.Logger
) -> None:
    """Export staging tables to DuckDB and log table schemas (no raw data values)."""
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(str(DB_PATH))
    try:
        con.register("df_policies", stg_policies)
        con.register("df_claims", stg_claims)
        con.execute("CREATE OR REPLACE TABLE stg_policies AS SELECT * FROM df_policies")
        con.execute("CREATE OR REPLACE TABLE stg_claims AS SELECT * FROM df_claims")

        for table_name in ("stg_policies", "stg_claims"):
            row_count = con.execute(f"SELECT COUNT(*) FROM {table_name}").fetchone()[0]
            schema_rows = con.execute(f"DESCRIBE {table_name}").fetchall()
            schema_str = ", ".join(f"{col}:{dtype}" for col, dtype, *_ in schema_rows)
            logger.info("DuckDB table %s | rows=%d | schema=[%s]", table_name, row_count, schema_str)
    finally:
        con.close()


def main() -> None:
    logger = setup_logger()
    rng = np.random.default_rng(RANDOM_SEED)

    policies = pd.read_parquet(PROCESSED_DIR / "policies_sanitized.parquet")
    claims = pd.read_parquet(PROCESSED_DIR / "claims_sanitized.parquet")

    total_incurred = float(np.round(claims["claim_amount"].astype("float64"), 2).sum())
    stg_policies = build_policies_financials(policies, total_incurred, rng, logger)
    stg_claims = build_claims_lifecycle(claims, stg_policies, rng, logger)

    export_to_duckdb(stg_policies, stg_claims, logger)
    logger.info("DuckDB export complete at %s", DB_PATH)


if __name__ == "__main__":
    main()

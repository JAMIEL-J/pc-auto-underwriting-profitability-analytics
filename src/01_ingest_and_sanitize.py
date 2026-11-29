"""Stage 2: Ingest & Sanitize Raw Actuarial Data (`freMTPL2freq` & `freMTPL2sev`).

Pulls raw datasets from OpenML, preserves untouched raw copies in `data/raw/`,
applies deterministic sanitization rules, logs all capped/dropped rows to
`logs/sanitization.log`, and writes sanitized Parquet files to `data/processed/`.
"""

from __future__ import annotations

import logging
import re
from pathlib import Path

import pandas as pd
from sklearn.datasets import fetch_openml

PROJECT_ROOT = Path(__file__).resolve().parent.parent
RAW_DIR = PROJECT_ROOT / "data" / "raw"
PROCESSED_DIR = PROJECT_ROOT / "data" / "processed"
LOG_FILE = PROJECT_ROOT / "logs" / "sanitization.log"

FREQ_OPENML_ID = 41214
SEV_OPENML_ID = 41215

# Explicit mapping to readable, domain-standard snake_case column names
COLUMN_RENAME_MAP = {
    "IDpol": "policy_id",
    "ClaimNb": "claim_nb",
    "Exposure": "exposure",
    "Area": "area",
    "VehPower": "veh_power",
    "VehAge": "veh_age",
    "DrivAge": "driver_age",
    "BonusMalus": "bonus_malus",
    "VehBrand": "veh_brand",
    "VehGas": "veh_gas",
    "Density": "density",
    "Region": "region",
    "ClaimAmount": "claim_amount",
}

STRING_COLUMNS = ["area", "veh_brand", "veh_gas", "region"]


def setup_logger() -> logging.Logger:
    """Configure dual console + file logger for sanitization audit trail."""
    LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("ingest_sanitize")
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


def to_snake_case(name: str) -> str:
    """Convert any unmapped CamelCase/mixed column name to snake_case."""
    s1 = re.sub(r"(.)([A-Z][a-z]+)", r"\1_\2", name.strip())
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", s1).lower()


def standardize_columns(df: pd.DataFrame) -> pd.DataFrame:
    """Rename columns using explicit readable mapping with snake_case fallback."""
    rename_dict = {
        col: COLUMN_RENAME_MAP.get(col, to_snake_case(col)) for col in df.columns
    }
    return df.rename(columns=rename_dict)


def fetch_and_save_raw(logger: logging.Logger) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Load raw datasets from `data/raw/` if present, otherwise fetch from OpenML."""
    RAW_DIR.mkdir(parents=True, exist_ok=True)
    freq_raw_path = RAW_DIR / "freMTPL2freq_raw.parquet"
    sev_raw_path = RAW_DIR / "freMTPL2sev_raw.parquet"

    if freq_raw_path.exists() and sev_raw_path.exists():
        logger.info("Raw files already exist in %s; reading strictly read-only.", RAW_DIR)
        freq_raw = pd.read_parquet(freq_raw_path)
        sev_raw = pd.read_parquet(sev_raw_path)
        return freq_raw, sev_raw

    logger.info("Fetching freMTPL2freq (OpenML ID %d)...", FREQ_OPENML_ID)
    freq_bundle = fetch_openml(data_id=FREQ_OPENML_ID, as_frame=True, parser="auto")
    freq_raw = freq_bundle.frame.copy()

    logger.info("Fetching freMTPL2sev (OpenML ID %d)...", SEV_OPENML_ID)
    sev_bundle = fetch_openml(data_id=SEV_OPENML_ID, as_frame=True, parser="auto")
    sev_raw = sev_bundle.frame.copy()

    # Save untouched raw copies (CSV + Parquet) for reproducibility
    freq_raw.to_parquet(freq_raw_path, index=False)
    sev_raw.to_parquet(sev_raw_path, index=False)
    freq_raw.to_csv(RAW_DIR / "freMTPL2freq_raw.csv", index=False)
    sev_raw.to_csv(RAW_DIR / "freMTPL2sev_raw.csv", index=False)
    logger.info("Saved untouched raw copies to %s", RAW_DIR)
    return freq_raw, sev_raw


def sanitize_policies(freq_raw: pd.DataFrame, logger: logging.Logger) -> pd.DataFrame:
    """Sanitize policy-level frequency dataset."""
    df = standardize_columns(freq_raw.copy())

    # Strip stray single quotes and surrounding whitespace from string columns
    for col in STRING_COLUMNS:
        if col in df.columns:
            df[col] = df[col].astype(str).str.strip().str.strip("'").str.strip()

    # Cast numeric types explicitly
    df["policy_id"] = pd.to_numeric(df["policy_id"], errors="raise").astype("int64")
    df["claim_nb"] = pd.to_numeric(df["claim_nb"], errors="raise").astype("int64")
    df["exposure"] = pd.to_numeric(df["exposure"], errors="raise").astype("float64")
    df["veh_power"] = pd.to_numeric(df["veh_power"], errors="raise").astype("int64")
    df["veh_age"] = pd.to_numeric(df["veh_age"], errors="raise").astype("int64")
    df["driver_age"] = pd.to_numeric(df["driver_age"], errors="raise").astype("int64")
    df["bonus_malus"] = pd.to_numeric(df["bonus_malus"], errors="raise").astype("int64")
    df["density"] = pd.to_numeric(df["density"], errors="raise").astype("int64")

    # Cap exposure at 1.0; keep short partial-year policies intact
    capped_mask = df["exposure"] > 1.0
    capped_count = int(capped_mask.sum())
    exposure_before = float(df["exposure"].sum())
    df.loc[capped_mask, "exposure"] = 1.0
    exposure_after = float(df["exposure"].sum())

    logger.info(
        "Policies sanitized | rows=%d | distinct_policy_id=%d | exposure_capped_rows=%d | "
        "exposure_removed=%.4f",
        len(df),
        df["policy_id"].nunique(),
        capped_count,
        exposure_before - exposure_after,
    )
    return df


def sanitize_claims(
    sev_raw: pd.DataFrame, valid_policy_ids: pd.Series, logger: logging.Logger
) -> pd.DataFrame:
    """Sanitize claim-level severity dataset and drop orphan policy_id rows."""
    df = standardize_columns(sev_raw.copy())

    df["policy_id"] = pd.to_numeric(df["policy_id"], errors="raise").astype("int64")
    df["claim_amount"] = pd.to_numeric(df["claim_amount"], errors="raise").astype("float64")

    # Drop orphan policy_id rows not present in policy table
    orphan_mask = ~df["policy_id"].isin(set(valid_policy_ids))
    orphan_count = int(orphan_mask.sum())
    orphan_amount = float(df.loc[orphan_mask, "claim_amount"].sum())

    logger.info(
        "Orphan claims dropped | dropped_rows=%d | dropped_claim_amount=$%s",
        orphan_count,
        f"{orphan_amount:,.2f}",
    )
    df = df.loc[~orphan_mask].copy()

    # Keep all valid positive claim_amount rows; never delete catastrophic outliers
    non_positive_mask = df["claim_amount"] <= 0
    non_positive_count = int(non_positive_mask.sum())
    if non_positive_count > 0:
        non_positive_amount = float(df.loc[non_positive_mask, "claim_amount"].sum())
        logger.warning(
            "Non-positive claim_amount rows dropped | dropped_rows=%d | amount=$%s",
            non_positive_count,
            f"{non_positive_amount:,.2f}",
        )
        df = df.loc[~non_positive_mask].copy()

    logger.info(
        "Claims sanitized | retained_rows=%d | retained_claim_amount=$%s | max_claim=$%s",
        len(df),
        f"{float(df['claim_amount'].sum()):,.2f}",
        f"{float(df['claim_amount'].max()):,.2f}",
    )
    return df.reset_index(drop=True)


def main() -> None:
    logger = setup_logger()
    PROCESSED_DIR.mkdir(parents=True, exist_ok=True)

    freq_raw, sev_raw = fetch_and_save_raw(logger)
    logger.info(
        "Raw shapes | freMTPL2freq=%s | freMTPL2sev=%s",
        freq_raw.shape,
        sev_raw.shape,
    )

    policies_clean = sanitize_policies(freq_raw, logger)
    claims_clean = sanitize_claims(sev_raw, policies_clean["policy_id"], logger)

    policies_out = PROCESSED_DIR / "policies_sanitized.parquet"
    claims_out = PROCESSED_DIR / "claims_sanitized.parquet"
    policies_clean.to_parquet(policies_out, index=False)
    claims_clean.to_parquet(claims_out, index=False)

    logger.info("Saved sanitized policies to %s", policies_out)
    logger.info("Saved sanitized claims to %s", claims_out)


if __name__ == "__main__":
    main()

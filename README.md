# P&C Auto Insurance Underwriting Profitability & Claims Analytics

> 📊 **[Explore the Live Interactive Tableau Dashboard](https://public.tableau.com/app/profile/jamiel.j/viz/auto_underwriting_analytics/OverallPortfolioDashboard)**

An end-to-end **Property & Casualty (P&C) Auto Insurance** analytics project built with **Python, DuckDB, SQLite, SQL, and Tableau**. Starting from raw French motor third-party liability actuarial datasets (`freMTPL2freq` and `freMTPL2sev`), I engineered a deterministic financial layer, a fan-out-proof star schema with a zero-variance SQL reconciliation gate, and a 3-page Tableau executive dashboard to diagnose a **`103.50%` Combined Ratio (`-$4.01M` underwriting loss)** and quantify a surgical pricing & underwriting recovery plan.

---

## 1. Business Problem
An auto insurance portfolio is operating at an underwriting loss (**`103.50%` Combined Ratio** on **`$114.45M` Earned Premium**), but leadership lacks visibility into **why** it is losing money:
* Is the loss driven by **everyday attritional claim frequency** or **1% catastrophic tail events**?
* Which **driver, vehicle power, bonus-malus, and regional cohorts** are silently bleeding margin?
* What exact **rate action or underwriting cutoff** is required to push the Combined Ratio back below `100%` without driving away profitable low-risk policyholders?

---

## 2. How I Built It (End-to-End Pipeline)

### Stage 1–2: Ingestion & Actuarial Sanitization (`src/01_ingest_and_sanitize.py` / `.ipynb`)
* Pulled `freMTPL2freq` (`678,013` policies) and `freMTPL2sev` (`26,639` claims) from OpenML and preserved untouched raw copies in `data/raw/`.
* Standardized all columns to `snake_case`, stripped stray quotes from categorical strings (`area`, `veh_brand`, `veh_gas`, `region`), and cast `policy_id` to `int64`.
* Capped `exposure` at `1.0` (`1,224` policies adjusted, `139.34` excess exposure-years removed) while keeping partial-year policies intact.
* Dropped **`195` orphan claim rows (`$788,714.18`)** with no matching `policy_id` and retained all **`26,444` valid positive claims (`$59,909,216.50`, max `$4,075,400.56`)** — preserving catastrophic tail outliers.

### Stage 3: Deterministic Financial & Claims Lifecycle Layer (`src/02_financial_layer.py` / `.ipynb`)
* Set a fixed random seed (`42`) for 100% reproducibility.
* Built a multiplicative tariff formula using `driver_age`, `veh_power`, `bonus_malus`, and `region` relativities (`base_rate = $455.68`), computing `written_premium`, `earned_premium = written_premium * exposure`, `commission_cost` (`12%` of WP), and `operating_expense` (`14%` of WP) calibrated to a **`103.50%` Combined Ratio**.
* Generated sequential `claim_id`s (`1..26,444`), bounded `loss_date`, `report_date`, and `close_date`, `claim_status` (`4,452` Open / `21,992` Closed), and split `incurred_amount` into `paid_amount` (`$48.33M`) + `case_reserve` (`$11.58M`).

### Stage 4–6: Star Schema, Zero-Variance Reconciliation & SQL Views (`sql/`, `src/03_sql_warehouse_and_audit.ipynb`)
* **`01_audit.sql`:** Passed `7/7` staging checks (unique `policy_id`, zero orphans, valid domain bounds, and `paid + reserve = incurred`).
* **`02_dimensions.sql` & `03_facts.sql`:** Built 4 conformed dimensions (`dim_driver`, `dim_vehicle`, `dim_region`, `dim_date`) and **2 strictly separated fact tables** (`fact_policies` at policy grain, `fact_claims` at claim grain) to prevent many-to-many fan-out.
* **`04_reconcile.sql`:** Passed **`9/9` financial reconciliation checks** between staging and star-schema fact tables with **`0.0000` variance** across Earned Premium (`$114,447,304.68`), Exposure (`358,360.11`), Expenses (`$58,544,372.70`), Incurred Loss (`$59,909,216.50`), and Claim Count (`26,444`).
* **`05_views.sql`:** Pre-aggregated `fact_claims` to `policy_id` grain inside a CTE before joining `fact_policies`, computed the **99th-percentile claim cutoff (`$16,451.22`)**, and built ground-truth views for **All-In vs. Attritional Loss Ratio**, **Frequency**, **Severity**, and **Pure Premium**.

### Stage 7: 3-Page Tableau Dashboard (`bi/auto_underwriting_analytics.twbx`)
* **Semantic Model:** Built with two fan-out-proof Data Sources — `vw_policy_claims_summary` (from `05_views.sql`, joined to `dim_driver`, `dim_vehicle`, `dim_region`, `dim_date`, and a `1=1` `waterfall_scaffold` for Pages 1 & 2) and `fact_claims` (claim-level Data Source for Page 3 tail-risk and cycle-time views).
* **Page 1 (`01_Executive_PnL`):** Portfolio KPI strip, dynamic Combined Ratio Waterfall bridge (`Earned Premium → Paid → Reserves → Commission → OpEx → -$4.01M Margin`), and monthly cohort Loss Ratio trend vs. `100%` breakeven.
* **Page 2 (`02_Risk_Pricing_Matrix`):** Claim Frequency vs. Severity bubble scatter, Region × Bonus-Malus Combined Ratio heatmap, and an interactive **What-If Rate Hike Simulator**.
* **Page 3 (`03_Claims_Tail_Risk_Audit`):** Log-scale Claim Severity distribution with 95th/99th percentile markers, All-In vs. Attritional Loss Ratio toggle, and `>90-day` claims cycle-time leakage audit.

---

## 3. Key Findings & Underwriting Recommendations

### Diagnosis: Tail-Risk Driven Loss
* **Portfolio Combined Ratio:** **`103.50%`** (`52.35%` All-In Loss Ratio + `51.15%` Expense Ratio) → **`-$4,006,284.52`** underwriting loss.
* **Catastrophic Tail Impact:** Capping individual claims at the **99th percentile (`$16,451.22`)** drops the Loss Ratio by **16.09 pts** to **`36.26%`** (`$41.49M` attritional vs. `$59.91M` all-in). The top 1% of claims drive **`$18,414,309.38` (`30.7%` of all losses)** — meaning the core attritional book is actually profitable at an **`87.41%` Combined Ratio**.

### Top Bleeding Cohorts
| Bleeding Cohort | Policies | Earned Premium | All-In Loss Ratio | Combined Ratio | Underwriting Margin |
|---|---:|---:|---:|---:|---:|
| **`18-24 (Young)` × `High (8-10)` Power** | `3,194` | `$851,618.72` | `546.77%` | `617.45%` | **`-$4,406,684.10`** |
| **`100 (Base)` Bonus-Malus Tier** | `19,530` | `$3,473,091.17` | `293.31%` | `375.64%` | **`-$9,573,185.81`** |
| **`18-24 (Young)` Drivers (All Power)** | `30,198` | `$7,534,634.13` | `155.83%` | `220.07%` | **`-$9,046,730.66`** |
| **`101-150 (Moderate Malus)` Tier** | `7,585` | `$2,169,745.30` | `111.87%` | `168.87%` | **`-$1,494,271.44`** |

### Recommended Action & Quantified Impact
Rather than an across-the-board `+5.0%` rate hike that risks losing profitable `50 (Max Discount)` drivers (`80.30%` CR, `+$12.34M` profit):
1. **Hard Underwriting Cutoff (`18-24` Young × `High 8-10` Power):** Non-renewing this `0.74%`-of-EP micro-segment (`3,194` policies) eliminates **`-$4,406,684.10`** in underwriting loss and immediately swings the portfolio from **`103.50%` CR to `99.65%` CR (`+$400,399.58` underwriting profit)**.
2. **Targeted `+15.0%` Rate Hike on `100 (Base)` & `101-150 (Moderate Malus)` Tiers:** On the remaining `$5,389,669.51` non-overlapping EP (assuming `15%` retention loss, i.e., `85%` retained at `1.15x` rate), net portfolio EP adjusts to `$113,474,418.40`, improving the Combined Ratio to **`98.16%`** and recovering **`+$6,091,634.19` in total underwriting margin** (`-$4,006,284.52` → **`+$2,085,349.67`**).

### Data Audit Notes
* **`claim_nb` vs. Severity Discrepancy:** `SUM(claim_nb)` in `freMTPL2freq` is `36,102` vs. `26,444` matched rows in `freMTPL2sev` (a known OpenML dataset artifact). All Loss Ratio, Frequency, and Severity KPIs use matched `fact_claims` (`26,444` claims).

---

## 4. Repository Structure & How to Reproduce

```text
├── bi/
│   └── auto_underwriting_analytics.twbx   # Packaged 3-page Tableau workbook
├── data/
│   └── raw/                               # Populated by 01_ingest_and_sanitize
├── sql/
│   ├── 01_audit.sql                       # Staging integrity & domain assertions
│   ├── 02_dimensions.sql                  # Conformed dimensions + recursive dim_date
│   ├── 03_facts.sql                       # Separate policy & claim fact tables
│   ├── 04_reconcile.sql                   # Zero-variance staging-to-fact gate
│   └── 05_views.sql                       # Fan-out-proof KPI & tail-risk views
├── src/
│   ├── 01_ingest_and_sanitize.py/.ipynb   # OpenML pull & actuarial sanitization
│   ├── 02_financial_layer.py/.ipynb       # Deterministic P&L & DuckDB export
│   └── 03_sql_warehouse_and_audit.ipynb   # Annotated SQLite execution notebook
├── requirements.txt
└── README.md
```

```bash
pip install -r requirements.txt
python src/01_ingest_and_sanitize.py
python src/02_financial_layer.py
```

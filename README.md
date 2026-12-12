# Anti-Money Laundering (AML) Transaction Risk Scoring & Alert Optimization

An end-to-end AML analytics case study built on the **IBM AML HI-Medium dataset (~32 million transactions)** using **DuckDB** and **SQL**. 

👩🏻‍💻 **Find Dataset Here-** https://www.kaggle.com/datasets/ealtman2019/ibm-transactions-for-anti-money-laundering-aml?resource=download&select=HI-Medium_Trans.csv

This project demonstrates how iterative behavioral account features, time-window checks, and scoring-band tiers help balance laundering-capture and false-positive alerts across complex typologies, and how that trade-off can be turned into operational controls.

📊 **View Live Interactive Dashboard-** https://public.tableau.com/shared/4BNFPZ8SH?:display_count=n&:origin=viz_share_link


---

## 1. Executive Summary & Business Problem

Traditional rule-based transaction monitoring systems frequently generate unsustainable false-positive rates that overwhelm compliance analysts, while failing to isolate multi-step laundering patterns like pass-through layering and rapid scatter-gather flows.

Using a **daily-level account behavioral scoring architecture**, this case study progresses through three final analytical iterations ('risk_scored_v2', 'risk_scored_v3', and 'risk_scored_v4'), preceded by two archived runs for v2, to balance **laundering day capture** against **overall alerts**:
* **`v2` (Broad Baseline):** Establishes high initial laundering capture using foundational payer, payee, and historical baseline signals, but generates high alert volume.
* **`v3` (Precision Gating):** Tightens thresholds used in v2 and uses variables based on activity in the past 48-hours to determine unusual surge. False positives drop sharply while revealing capture trade-offs on specific typologies.
* **`v4` (Final optimised iteration):** Introduces daily pre-aggregations and SQL window functions to evaluate 48-hour flow surges and pass-through ratios, recovering missed laundering days without reverting to `v2` alert volumes.

---

## 2. Business Implementation: From Account Profiling to Real-Time Controls

In a live transaction monitoring environment, account-level behavioral scoring connects directly to real-time payments in two layers:
1. **Behavioral Scoring Engine:** Continuously updates each account's rolling risk profile (`risk_score`) across 24-hour velocity, 48-hour pass-through dynamics, and 30-day historical baselines.
2. **Real-Time Payment Monitoring:** When an outbound payment is initiated, the decision engine checks the payer's current `risk_score` in milliseconds and executes a **three-tier operational response** as follows:

| Risk Score Band | Operational Tier | Action & Governance Rationale |
| :--- | :--- | :--- |
| **Risk Score = 6** | **Tier 1: Immediate Containment** | Place real-time transaction holds, restrict high-risk payment channels, or trigger step-up verification before funds clear. Represents the highest-conviction behavioral convergence. |
| **Risk Score 4–5** | **Tier 2: Standard Alerts & Due Diligence** | Allow legitimate customer payments to clear without friction while routing the account-day into the compliance analyst queue for Enhanced Due Diligence (EDD) and review. |
| **Risk Score >= 7** | **Tier 3: Model & Rule Diagnostics** | Route to specialist review for scoring model enhancement rather than account-level actioning. This prevents business flow disruption because laundering capture is minimal compared to alert volume at this score level. |

---

## 3. Repository Structure

All SQL scripts presented in execution order so the entire analytical pipeline can be inspected and reproduced cleanly:

```text
├── LICENSE
├── README.md
└── sql/
    ├── 01_tagged_txns.sql                # Deduplicates pattern labels, parses timestamps safely, joins laundering patterns to raw transactions
    ├── 02_payer_features.sql             # Daily-level outbound account features (velocity, volume, channel shares, rolling windows)
    ├── 03_payee_features.sql             # Daily-level inbound account features (incoming volume, distinct payers, pass-through cues)
    ├── 04_payee_hist.sql                 # Rolling 30-day historical inbound variables
    ├── 05_risk_scored_v2.sql             # Final baseline behavioral risk scoring model (v2)
    ├── 06_risk_scored_v3.sql             # Enhanced scoring model with tighter channel and surge rules (v3)
    ├── 07_risk_scored_v4.sql             # Final window-function scoring model with passthrough and surge ratios (v4)
    └── 08_model_comparison.sql           # Diagnostic queries: overall capture/False Positives, typology capture, and v4 score bands
└── Archive/
    ├── 05_risk_scored_v2_initial.sql                             # First v2 run
    ├── 05_risk_scored_v2_initial_payee_dispersion.sql            # Second v2 run (added payee dispersion to v2_initial)
```

---

## 4. v2 Version History

The scoring logic for v2 went through several iterations. Queries for the first two runs are in the Archive folder. 

| Version | What changed | Overall capture (score >= 4) | Fan-out capture |
|---|---|---|---|
| v2 initial | Baseline payer, payee and historical signals | 54.86% | 36.87% |
| v2 initial + payee dispersion | Added payee-dispersion clause to close the fan-out gap | 74.65% | 82.46% |
| v2 (final) | Final baseline scoring logic | 66.67% | 79.21% |

Payee dispersion was added to lift the fan-out capture. Minor threshold changes were then made to reduce alert volume and derive the final v2 logic. v3 and v4 were subsequently configured to balance laundering capture and false positives.

---

## 5. Analytical & Engineering Highlights

**1. Scale Optimization on Local Hardware:** Engineered SQL transformations, daily pre-aggregations, and window functions in DuckDB (PRAGMA threads=4; PRAGMA memory_limit='6GB';) to process ~32 million transactions locally without memory spills.

**2. Data Hygiene & Pattern Reconciliation (01_tagged_txns.sql):** Converted the laundering patterns PDF to CSV in the terminal, loaded it directly into DuckDB (raw_patterns), extracted and parsed timestamps safely, deduplicated pattern records, and matched them to raw_txns.

**3. Typology-Level Evaluation:** Evaluated model performance across distinct laundering typologies (STACK, GATHER-SCATTER, SCATTER-GATHER, FAN-IN, FAN-OUT, CYCLE, BIPARTITE, etc.) rather than relying solely on aggregate accuracy metrics.

---

## 6. Synthetic Data & Caveats
The IBM AML dataset is generated using a multi-agent simulator rather than collected from a live bank. While synthetic data makes large-scale experimentation and evaluation possible without privacy constraints, keep these caveats in mind when interpreting results:

**1. Simulated patterns vs. real-world laundering:** Laundering typologies in the dataset follow programmed simulation rules and statistical distributions; real-world bad actors adapt continuously and have messier, less structured behavior.

**2. Exact ground truth vs. incomplete real labels:** Simulated data provides known laundering and typology labels, whereas real institutions face undetected laundering and delayed labels—meaning exact capture rates and false-positive rates will differ.

---

## 7. How to Reproduce

**1. Prepare the Raw Files:**
* Download the IBM Transactions for Anti-Money Laundering (AML) HI-Medium transaction CSV and patterns PDF (from Kaggle link shared above).
* Convert the patterns PDF into a CSV via terminal commands and load it directly into DuckDB as raw_patterns.
* Load the ~32M-row transaction CSV into DuckDB as raw_txns.
* Initialize DuckDB (aml.duckdb): Create/connect to your local DuckDB database and load raw_txns and raw_patterns.

**2. Configure Resource Limits:**
Apply these settings to the top of every script for consistent behavior:
```text
PRAGMA threads=4;
PRAGMA memory_limit='6GB';
```

**3. Run Scripts Sequentially:**
* Execute sql/01_tagged_txns.sql through sql/08_model_comparison.sql in order to materialize the feature tables, generate risk_scored_v2 through risk_scored_v4, and output the comparison tables.
* The archived queries in Archive folder are not part of the main pipeline. They have been added to record version-history and v2 iterations.

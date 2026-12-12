/*
ARCHIVED: First run of v2 (initial baseline)
Status: Superseded by Archive/05_risk_scored_v2_initial_payee_dispersion.sql (revised logic)
Result at score >= 4: Fan-out capture 36.87% | Overall capture 54.86%
Dependencies: Run after sql/01-04
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE risk_scored_v2_initial AS
WITH combined AS (
  SELECT
    COALESCE(p.payer, q.payee) AS account_id,
    COALESCE(p.pay_date, q.pay_date) AS pay_date,
    COALESCE(p.txn_cnt_24h, 0) AS txn_cnt_24h,
    COALESCE(p.distinct_payees_24h, 0) AS distinct_payees_24h,
    COALESCE(p.txn_burst_24h_vs_7d, 0.0) AS txn_burst_24h_vs_7d,
    COALESCE(p.ach_share_24h, 0.0) AS ach_share_24h,
    COALESCE(p.cross_bank_share_24h, 0.0) AS cross_bank_share_24h,
    COALESCE(q.distinct_payers_24h, 0) AS distinct_payers_24h,
    COALESCE(q.passthrough_ratio_24h, 0.0) AS passthrough_ratio_24h,
    COALESCE(q.next_out_to_in_ratio, 0.0) AS next_out_to_in_ratio
  FROM payer_features p
  FULL OUTER JOIN payee_features q
    ON p.payer = q.payee AND p.pay_date = q.pay_date
),
scored AS (
  SELECT
    c.*,
    (CASE WHEN txn_burst_24h_vs_7d >= 2.5 THEN 2 ELSE 0 END) +
    (CASE WHEN distinct_payees_24h >= 7 THEN 2 ELSE 0 END) +
    (CASE WHEN distinct_payers_24h >= 6 THEN 2 ELSE 0 END) +
    (CASE WHEN ach_share_24h >= 0.5 THEN 1 ELSE 0 END) +
    (CASE WHEN cross_bank_share_24h >= 0.5 THEN 1 ELSE 0 END) +
    (CASE WHEN passthrough_ratio_24h BETWEEN 0.7 AND 1.3 OR next_out_to_in_ratio BETWEEN 0.7 AND 1.3 THEN 2 ELSE 0 END)
      AS risk_score
  FROM combined c
),
account_day_typology AS (
  SELECT
    payer AS account_id,
    txn_date AS pay_date,
    MAX(is_laundering) AS any_laundering_flag,
    COALESCE(MAX(typology), 'Untagged / Other') AS typology
  FROM tagged_txns
  WHERE is_laundering = 1
  GROUP BY 1, 2
)
SELECT
  s.*,
  COALESCE(l.any_laundering_flag, 0) AS any_laundering_flag,
  COALESCE(l.typology, 'Non-Laundering') AS typology
FROM scored s
LEFT JOIN account_day_typology l
  ON s.account_id = l.account_id AND s.pay_date = l.pay_date;

-- 1. Alert volume vs laundering capture across cutoffs
WITH totals AS (
  SELECT SUM(any_laundering_flag) AS total_launder_days
  FROM risk_scored_account_days
)
SELECT
  cutoff,
  COUNT(*) FILTER (WHERE risk_score >= cutoff) AS alert_days,
  SUM(any_laundering_flag) FILTER (WHERE risk_score >= cutoff) AS caught_launder_days,
  ROUND(
    100.0 * SUM(any_laundering_flag) FILTER (WHERE risk_score >= cutoff)
    / NULLIF((SELECT total_launder_days FROM totals), 0),
    2
  ) AS capture_rate_pct,
  ROUND(
    100.0 * SUM(any_laundering_flag) FILTER (WHERE risk_score >= cutoff)
    / NULLIF(COUNT(*) FILTER (WHERE risk_score >= cutoff), 0),
    2
  ) AS alert_precision_pct
FROM risk_scored_account_days
CROSS JOIN UNNEST([2, 3, 4, 5, 6]) AS t(cutoff)
GROUP BY cutoff
ORDER BY cutoff;


-- Check result at score >= 4
SELECT
  typology,
  COUNT(*) AS total_launder_days,
  COUNT(*) FILTER (WHERE risk_score >= 4) AS caught_at_score_4,
  ROUND(100.0 * COUNT(*) FILTER (WHERE risk_score >= 4) / NULLIF(COUNT(*), 0), 2) AS typology_capture_pct
FROM risk_scored_v2_initial
WHERE any_laundering_flag = 1
GROUP BY typology
ORDER BY total_launder_days DESC;

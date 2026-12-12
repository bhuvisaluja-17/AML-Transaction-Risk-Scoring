/*
ARCHIVED: Second run of v2 (with payee-dispersion clause)
Status: Superseded by sql/05_risk_scored_v2.sql (final logic)
v2_initial vs v2_initial_payee_dispersion: Added payee-dispersion clause to address the fan-out capture gap
Result at score >= 4: overall capture ~74% | fan-out capture ~82%
Dependencies: Run after sql/01-04
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE risk_scored_v2_initial_payee_dispersion AS
WITH payee_hist AS (
  SELECT
    a.payer, a.txn_date AS pay_date,
    COUNT(DISTINCT b.payee) FILTER (WHERE b.txn_date > a.txn_date - INTERVAL '7 days') AS payees_7d,
    COUNT(DISTINCT b.payee) AS payees_30d
  FROM (SELECT DISTINCT payer, txn_date FROM tagged_txns) a
  JOIN tagged_txns b
    ON a.payer = b.payer
   AND b.txn_date > a.txn_date - INTERVAL '30 days'
   AND b.txn_date <= a.txn_date
  GROUP BY 1, 2
),
labels AS (
  SELECT payer AS account_id, txn_date AS pay_date, MAX(typology) AS typology
  FROM tagged_txns
  WHERE is_laundering = 1
  GROUP BY 1, 2
)
SELECT
  COALESCE(p.payer, q.payee) AS account_id,
  COALESCE(p.pay_date, q.pay_date) AS pay_date,
  (CASE WHEN COALESCE(p.txn_burst_24h_vs_7d, 0) >= 2.0 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.distinct_payees_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(q.distinct_payers_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.ach_share_24h, 0) >= 0.5 THEN 1 ELSE 0 END) +
  (CASE WHEN COALESCE(p.cross_bank_share_24h, 0) >= 0.5 THEN 1 ELSE 0 END) +
  (CASE WHEN COALESCE(q.passthrough_ratio_24h, 0) BETWEEN 0.7 AND 1.3
          OR COALESCE(q.next_out_to_in_ratio, 0) BETWEEN 0.7 AND 1.3 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(h.payees_30d, 0) - COALESCE(h.payees_7d, 0) <= 2
          AND COALESCE(h.payees_7d, 0) >= 5 THEN 2 ELSE 0 END) AS risk_score,
  CASE WHEN l.account_id IS NOT NULL THEN 1 ELSE 0 END AS is_launder_day,
  COALESCE(l.typology, CASE WHEN l.account_id IS NOT NULL THEN 'Untagged / Other' ELSE 'Non-Laundering' END) AS typology
FROM payer_features p
FULL OUTER JOIN payee_features q ON p.payer = q.payee AND p.pay_date = q.pay_date
LEFT JOIN payee_hist h ON COALESCE(p.payer, q.payee) = h.payer AND COALESCE(p.pay_date, q.pay_date) = h.pay_date
LEFT JOIN labels l ON COALESCE(p.payer, q.payee) = l.account_id AND COALESCE(p.pay_date, q.pay_date) = l.pay_date;



--Check result at score >= 4
SELECT
  typology,
  COUNT(*) AS total_days,
  COUNT(*) FILTER (WHERE risk_score >= 4) AS caught_at_4,
  ROUND(100.0 * COUNT(*) FILTER (WHERE risk_score >= 4) / COUNT(*), 2) AS capture_pct
FROM risk_scored_v2_initial_payee_dispersion
WHERE is_launder_day = 1
GROUP BY 1
ORDER BY total_days DESC;

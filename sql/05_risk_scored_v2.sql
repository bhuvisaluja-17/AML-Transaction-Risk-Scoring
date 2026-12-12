/*
Description: Final v2 logic (see Archive folder for progression). Computes the broad baseline risk score on daily-level using payer, payee, and historical behavioral indicators.
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE risk_scored_v2 AS
WITH labels AS (
  SELECT
    payer AS account_id,
    txn_date AS pay_date,
    MAX(typology) AS typology
  FROM tagged_txns
  WHERE is_laundering = 1
  GROUP BY 1, 2
),
combined_keys AS (
  SELECT payer AS account_id, pay_date FROM payer_features
  UNION
  SELECT payee AS account_id, pay_date FROM payee_features
)
SELECT
  k.account_id,
  k.pay_date,
  (CASE WHEN COALESCE(p.txn_burst_24h_vs_7d, 0) >= 3.0 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.distinct_payees_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(q.distinct_payers_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.ach_share_24h, 0) >= 0.5 THEN 1 ELSE 0 END) +
  (CASE WHEN COALESCE(p.cross_bank_share_24h, 0) >= 0.5 THEN 1 ELSE 0 END) +
  (CASE WHEN COALESCE(q.passthrough_ratio_24h, 0) BETWEEN 0.7 AND 1.3
          OR COALESCE(q.next_out_to_in_ratio, 0) BETWEEN 0.7 AND 1.3 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(h.payees_30d, 0) - COALESCE(h.payees_7d, 0) <= 2
          AND COALESCE(h.payees_7d, 0) >= 5 THEN 2 ELSE 0 END) AS risk_score,
  CASE WHEN l.account_id IS NOT NULL THEN 1 ELSE 0 END AS is_launder_day,
  CASE
  WHEN l.account_id IS NULL THEN 'non-laundering'
  ELSE COALESCE(NULLIF(TRIM(l.typology), ''), 'missing typology')
END AS typology
FROM combined_keys k
LEFT JOIN payer_features p
  ON k.account_id = p.payer AND k.pay_date = p.pay_date
LEFT JOIN payee_features q
  ON k.account_id = q.payee AND k.pay_date = q.pay_date
LEFT JOIN payee_hist h
  ON k.account_id = h.payer AND k.pay_date = h.pay_date
LEFT JOIN labels l
  ON k.account_id = l.account_id AND k.pay_date = l.pay_date;

/*
Description: Combining the risk scoring parameters from risk_scored_v2 and risk_scored_v3 to balance laundering capture with false positive reduction.
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE risk_scored_v4 AS
WITH acct_days AS (
  SELECT payer AS account_id, pay_date FROM payer_features
  UNION
  SELECT payee AS account_id, pay_date FROM payee_features
),
daily_out AS (
  SELECT
    payer AS account_id,
    txn_date,
    COUNT(*) AS out_cnt
  FROM tagged_txns
  WHERE payer IS NOT NULL
  GROUP BY 1, 2
),
daily_in AS (
  SELECT
    payee AS account_id,
    txn_date,
    COUNT(*) AS in_cnt
  FROM tagged_txns
  WHERE payee IS NOT NULL
  GROUP BY 1, 2
),
daily_self AS (
  SELECT
    payer AS account_id,
    txn_date,
    COUNT(*) AS self_cnt
  FROM tagged_txns
  WHERE payer IS NOT NULL AND payer = payee
  GROUP BY 1, 2
),
daily_acct_events AS (
  SELECT
    COALESCE(o.account_id, i.account_id, s.account_id) AS account_id,
    COALESCE(o.txn_date, i.txn_date, s.txn_date) AS txn_date,
    COALESCE(o.out_cnt, 0) AS out_cnt,
    COALESCE(i.in_cnt, 0) AS in_cnt,
    COALESCE(o.out_cnt, 0) + COALESCE(i.in_cnt, 0) - COALESCE(s.self_cnt, 0) AS any_cnt
  FROM daily_out o
  FULL OUTER JOIN daily_in i
    ON o.account_id = i.account_id AND o.txn_date = i.txn_date
  FULL OUTER JOIN daily_self s
    ON COALESCE(o.account_id, i.account_id) = s.account_id
   AND COALESCE(o.txn_date, i.txn_date) = s.txn_date
),
windowed_acct AS (
  SELECT
    account_id,
    txn_date,
    in_cnt AS in_txn_cnt_1d,
    SUM(out_cnt) OVER (
      PARTITION BY account_id
      ORDER BY txn_date
      RANGE BETWEEN CURRENT ROW AND INTERVAL '1 day' FOLLOWING
    ) AS succ_out_txn_cnt_48h,
    SUM(any_cnt) OVER (
      PARTITION BY account_id
      ORDER BY txn_date
      RANGE BETWEEN CURRENT ROW AND INTERVAL '1 day' FOLLOWING
    ) AS total_txn_cnt_48h,
    SUM(any_cnt) OVER (
      PARTITION BY account_id
      ORDER BY txn_date
      RANGE BETWEEN INTERVAL '30 days' PRECEDING AND INTERVAL '3 days' PRECEDING
    ) AS prior_30d_excl_48h_cnt
  FROM daily_acct_events
),
flow_48h AS (
  SELECT
    d.account_id,
    d.pay_date,
    COALESCE(w.in_txn_cnt_1d, 0) AS in_txn_cnt_1d,
    COALESCE(w.succ_out_txn_cnt_48h, 0) AS succ_out_txn_cnt_48h,
    COALESCE(w.total_txn_cnt_48h, 0) AS total_txn_cnt_48h,
    COALESCE(w.prior_30d_excl_48h_cnt, 0) AS prior_30d_excl_48h_cnt
  FROM acct_days d
  LEFT JOIN windowed_acct w
    ON d.account_id = w.account_id AND d.pay_date = w.txn_date
),
labels AS (
  SELECT
    payer AS account_id,
    txn_date AS pay_date,
    MAX(typology) AS typology
  FROM tagged_txns
  WHERE is_laundering = 1
  GROUP BY 1, 2
)
SELECT
  f.account_id,
  f.pay_date,
  (CASE WHEN COALESCE(p.txn_burst_24h_vs_7d, 0) >= 3.0 AND COALESCE(p.txn_cnt_24h, 0) >= 3 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.distinct_payees_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(q.distinct_payers_24h, 0) >= 5 THEN 2 ELSE 0 END) +
  (CASE WHEN COALESCE(p.ach_share_24h, 0) >= 0.6 THEN 1 ELSE 0 END) +
  (CASE WHEN COALESCE(p.cross_bank_share_24h, 0) >= 0.6 THEN 1 ELSE 0 END) +
  (CASE
     WHEN (
       COALESCE(q.passthrough_ratio_24h, 0) BETWEEN 0.7 AND 1.3
       OR COALESCE(q.next_out_to_in_ratio, 0) BETWEEN 0.7 AND 1.3
     )
     AND (
       COALESCE(q.in_txn_cnt_24h, 0) >= 2
       OR COALESCE(q.out_txn_cnt_24h, 0) >= 2
     ) THEN 2
     ELSE 0
   END) +
  (CASE
     WHEN COALESCE(f.total_txn_cnt_48h, 0) > 3
      AND COALESCE(f.prior_30d_excl_48h_cnt, 0) > 0
      AND f.total_txn_cnt_48h > 1.2 * f.prior_30d_excl_48h_cnt
      AND COALESCE(f.succ_out_txn_cnt_48h, 0) > 0
      AND (
        (f.in_txn_cnt_1d::DOUBLE / f.succ_out_txn_cnt_48h) < 0.2
        OR (f.in_txn_cnt_1d::DOUBLE / f.succ_out_txn_cnt_48h) > 0.8
      ) THEN 2
     ELSE 0
   END) +
  (CASE WHEN COALESCE(h.payees_30d, 0) - COALESCE(h.payees_7d, 0) <= 2
          AND COALESCE(h.payees_7d, 0) >= 5 THEN 2 ELSE 0 END) AS risk_score,
  CASE WHEN l.account_id IS NOT NULL THEN 1 ELSE 0 END AS is_launder_day,
  CASE
    WHEN l.account_id IS NULL THEN 'non-laundering'
    ELSE COALESCE(NULLIF(TRIM(l.typology), ''), 'missing typology')
  END AS typology
FROM flow_48h f
LEFT JOIN payer_features p
  ON f.account_id = p.payer AND f.pay_date = p.pay_date
LEFT JOIN payee_features q
  ON f.account_id = q.payee AND f.pay_date = q.pay_date
LEFT JOIN payee_hist h
  ON f.account_id = h.payer AND f.pay_date = h.pay_date
LEFT JOIN labels l
  ON f.account_id = l.account_id AND f.pay_date = l.pay_date;

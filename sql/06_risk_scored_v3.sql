/*
Description: Refines the scoring parameters used in risk_scored_v2 by tightening volume, channel-share, and 48-hour flow. Output shows a sharp 
reduction in false positives while trading off capture across specific typologies.
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE risk_scored_v3 AS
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
daily_any AS (
  SELECT
    account_id,
    txn_date,
    COUNT(*) AS any_cnt
  FROM (
    SELECT payer AS account_id, txn_date, epoch_ms(current_timestamp) AS _dummy FROM tagged_txns WHERE FALSE
  ) x
  GROUP BY 1, 2
),
daily_acct_events AS (
  SELECT
    account_id,
    txn_date,
    SUM(out_cnt) AS out_cnt,
    SUM(in_cnt) AS in_cnt,
    SUM(any_cnt) AS any_cnt
  FROM (
    SELECT account_id, txn_date, out_cnt, 0::BIGINT AS in_cnt, out_cnt AS any_cnt
    FROM daily_out
    UNION ALL
    SELECT account_id, txn_date, 0::BIGINT AS out_cnt, in_cnt, in_cnt AS any_cnt
    FROM daily_in
    -- Subtract self-transfers so an account where payer = payee on a txn isn't counted twice in any_cnt
    UNION ALL
    SELECT
      payer AS account_id,
      txn_date,
      0::BIGINT AS out_cnt,
      0::BIGINT AS in_cnt,
      -COUNT(*) AS any_cnt
    FROM tagged_txns
    WHERE payer IS NOT NULL AND payer = payee
    GROUP BY 1, 2
  ) combined_events
  GROUP BY 1, 2
),
windowed_acct AS (
  SELECT
    account_id,
    txn_date,
    in_cnt AS in_txn_cnt_1d,
    SUM(out_cnt) OVER (
      PARTITION BY account_id
      ORDER BY txn_date
      RANGE BETWEEN CURRENT ROW AND INTERVAL '48 hours' FOLLOWING
    ) - COALESCE(
      SUM(out_cnt) FILTER (WHERE txn_date = txn_date) OVER (
        PARTITION BY account_id
        ORDER BY txn_date
        RANGE BETWEEN INTERVAL '48 hours' FOLLOWING AND INTERVAL '48 hours' FOLLOWING
      ), 0
    ) AS succ_out_txn_cnt_48h_raw,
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
    COALESCE(
      SUM(o.out_cnt) FILTER (
        WHERE o.txn_date >= d.pay_date
          AND o.txn_date < d.pay_date + INTERVAL '48 hours'
      ), 0
    ) AS succ_out_txn_cnt_48h,
    COALESCE(w.total_txn_cnt_48h, 0) AS total_txn_cnt_48h,
    COALESCE(w.prior_30d_excl_48h_cnt, 0) AS prior_30d_excl_48h_cnt
  FROM acct_days d
  LEFT JOIN windowed_acct w
    ON d.account_id = w.account_id AND d.pay_date = w.txn_date
  LEFT JOIN daily_out o
    ON d.account_id = o.account_id
   AND o.txn_date >= d.pay_date
   AND o.txn_date < d.pay_date + INTERVAL '48 hours'
  GROUP BY 1, 2, 3, 5, 6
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
     WHEN COALESCE(f.total_txn_cnt_48h, 0) > 3
      AND COALESCE(f.prior_30d_excl_48h_cnt, 0) > 0
      AND f.total_txn_cnt_48h > 1.2*f.prior_30d_excl_48h_cnt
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

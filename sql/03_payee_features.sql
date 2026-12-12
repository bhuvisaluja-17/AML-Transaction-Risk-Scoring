/*
Description: Aggregates inbound/payee activity from tagged_txns into daily-level features—such as incoming transaction volume, distinct incoming 
senders, and pass-through indicators.
*/


CREATE OR REPLACE TABLE payee_features AS
WITH incoming_daily AS (
  SELECT
    payee,
    txn_date AS pay_date,
    COUNT(*) AS in_txn_cnt_1d,
    SUM(CASE WHEN from_bank != to_bank THEN 1 ELSE 0 END) AS in_cross_bank_cnt_1d,
    SUM(CASE WHEN payment_format = 'ACH' THEN 1 ELSE 0 END) AS in_ach_cnt_1d,
    SUM(CASE WHEN payment_currency != receiving_currency THEN 1 ELSE 0 END) AS in_fx_cnt_1d,
    SUM(amount_received) AS in_amt_sum_1d,
    MAX(amount_received) AS in_amt_max_1d,
    COUNT(DISTINCT payer) AS distinct_payers_1d,
    COUNT(DISTINCT from_bank) AS distinct_payer_banks_1d
  FROM tagged_txns
  GROUP BY 1, 2
),
outgoing_daily AS (
  SELECT
    payer AS account_id,
    txn_date AS pay_date,
    COUNT(*) AS out_txn_cnt_1d,
    SUM(amount_paid) AS out_amt_sum_1d
  FROM tagged_txns
  GROUP BY 1, 2
),
combined_daily AS (
  SELECT
    p.payee,
    p.pay_date,
    p.in_txn_cnt_1d,
    p.in_cross_bank_cnt_1d,
    p.in_ach_cnt_1d,
    p.in_fx_cnt_1d,
    p.in_amt_sum_1d,
    p.in_amt_max_1d,
    p.distinct_payers_1d,
    p.distinct_payer_banks_1d,
    COALESCE(o.out_txn_cnt_1d, 0) AS out_txn_cnt_1d,
    COALESCE(o.out_amt_sum_1d, 0.0) AS out_amt_sum_1d,
    COALESCE(
      LEAD(o.out_amt_sum_1d) OVER (PARTITION BY p.payee ORDER BY p.pay_date),
      0.0
    ) AS next_out_amt_1d
  FROM incoming_daily p
  LEFT JOIN outgoing_daily o
    ON p.payee = o.account_id
   AND p.pay_date = o.pay_date
),
rolled AS (
  SELECT
    payee,
    pay_date,
    in_txn_cnt_1d AS in_txn_cnt_24h,
    SUM(in_txn_cnt_1d) OVER w3 AS in_txn_cnt_3d,
    SUM(in_txn_cnt_1d) OVER w7 AS in_txn_cnt_7d,
    SUM(in_txn_cnt_1d) OVER w30 AS in_txn_cnt_30d,
    distinct_payers_1d AS distinct_payers_24h,
    distinct_payer_banks_1d AS distinct_payer_banks_24h,
    in_cross_bank_cnt_1d AS in_cross_bank_cnt_24h,
    SUM(in_cross_bank_cnt_1d) OVER w7 AS in_cross_bank_cnt_7d,
    in_ach_cnt_1d AS in_ach_cnt_24h,
    SUM(in_ach_cnt_1d) OVER w7 AS in_ach_cnt_7d,
    in_fx_cnt_1d AS in_fx_cnt_24h,
    SUM(in_fx_cnt_1d) OVER w7 AS in_fx_cnt_7d,
    in_amt_sum_1d AS in_amt_sum_24h,
    SUM(in_amt_sum_1d) OVER w3 AS in_amt_sum_3d,
    SUM(in_amt_sum_1d) OVER w7 AS in_amt_sum_7d,
    SUM(in_amt_sum_1d) OVER w30 AS in_amt_sum_30d,
    in_amt_max_1d AS in_amt_max_24h,
    out_txn_cnt_1d AS out_txn_cnt_24h,
    SUM(out_txn_cnt_1d) OVER w3 AS out_txn_cnt_3d,
    SUM(out_txn_cnt_1d) OVER w7 AS out_txn_cnt_7d,
    out_amt_sum_1d AS out_amt_sum_24h,
    SUM(out_amt_sum_1d) OVER w3 AS out_amt_sum_3d,
    SUM(out_amt_sum_1d) OVER w7 AS out_amt_sum_7d,
    next_out_amt_1d
  FROM combined_daily
  WINDOW
    w3  AS (PARTITION BY payee ORDER BY pay_date RANGE BETWEEN INTERVAL '2 days' PRECEDING AND CURRENT ROW),
    w7  AS (PARTITION BY payee ORDER BY pay_date RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW),
    w30 AS (PARTITION BY payee ORDER BY pay_date RANGE BETWEEN INTERVAL '29 days' PRECEDING AND CURRENT ROW)
)
SELECT
  *,
  distinct_payers_24h / NULLIF(in_txn_cnt_24h, 0) AS payers_per_in_txn_24h,
  (in_txn_cnt_24h * 7.0) / NULLIF(in_txn_cnt_7d, 0) AS in_txn_burst_24h_vs_7d,
  (in_amt_sum_24h * 7.0) / NULLIF(in_amt_sum_7d, 0) AS in_amt_burst_24h_vs_7d,
  out_amt_sum_24h / NULLIF(in_amt_sum_24h, 0) AS passthrough_ratio_24h,
  out_amt_sum_3d / NULLIF(in_amt_sum_3d, 0) AS passthrough_ratio_3d,
  next_out_amt_1d / NULLIF(in_amt_sum_24h, 0) AS next_out_to_in_ratio
FROM rolled;

/*
Description: Aggregates outbound/payer activity from tagged_txns into day-level behavioral features—such as transaction counts, payment volumes, 
channel share (ACH, cross-bank), and rolling activity windows.
*/


CREATE OR REPLACE TABLE payer_features AS
WITH daily AS (
  SELECT
    payer,
    txn_date AS pay_date,
    COUNT(*) AS txn_cnt_1d,
    SUM(CASE WHEN from_bank != to_bank THEN 1 ELSE 0 END) AS cross_bank_txn_cnt_1d,
    SUM(CASE WHEN payment_format = 'ACH' THEN 1 ELSE 0 END) AS ach_txn_cnt_1d,
    SUM(CASE WHEN payment_currency != receiving_currency THEN 1 ELSE 0 END) AS fx_txn_cnt_1d,
    SUM(CASE WHEN payer = payee THEN 1 ELSE 0 END) AS self_txn_cnt_1d,
    SUM(amount_paid) AS amt_sum_1d,
    MAX(amount_paid) AS amt_max_1d,
    COUNT(DISTINCT payee) AS distinct_payees_1d,
    COUNT(DISTINCT to_bank) AS distinct_payee_banks_1d
  FROM tagged_txns
  GROUP BY 1, 2
),
rolled AS (
  SELECT
    payer,
    pay_date,
    txn_cnt_1d AS txn_cnt_24h,
    SUM(txn_cnt_1d) OVER w3 AS txn_cnt_3d,
    SUM(txn_cnt_1d) OVER w7 AS txn_cnt_7d,
    SUM(txn_cnt_1d) OVER w30 AS txn_cnt_30d,
    distinct_payees_1d AS distinct_payees_24h,
    distinct_payee_banks_1d AS distinct_payee_banks_24h,
    1 AS active_days_24h,
    COUNT(*) OVER w3 AS active_days_3d,
    COUNT(*) OVER w7 AS active_days_7d,
    COUNT(*) OVER w30 AS active_days_30d,
    cross_bank_txn_cnt_1d AS cross_bank_txn_cnt_24h,
    SUM(cross_bank_txn_cnt_1d) OVER w7 AS cross_bank_txn_cnt_7d,
    ach_txn_cnt_1d AS ach_txn_cnt_24h,
    SUM(ach_txn_cnt_1d) OVER w7 AS ach_txn_cnt_7d,
    fx_txn_cnt_1d AS fx_txn_cnt_24h,
    SUM(fx_txn_cnt_1d) OVER w7 AS fx_txn_cnt_7d,
    self_txn_cnt_1d AS self_txn_cnt_24h,
    amt_sum_1d AS amt_sum_24h,
    SUM(amt_sum_1d) OVER w3 AS amt_sum_3d,
    SUM(amt_sum_1d) OVER w7 AS amt_sum_7d,
    SUM(amt_sum_1d) OVER w30 AS amt_sum_30d,
    amt_max_1d AS amt_max_24h
  FROM daily
  WINDOW
    w3  AS (PARTITION BY payer ORDER BY pay_date RANGE BETWEEN INTERVAL '2 days' PRECEDING AND CURRENT ROW),
    w7  AS (PARTITION BY payer ORDER BY pay_date RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW),
    w30 AS (PARTITION BY payer ORDER BY pay_date RANGE BETWEEN INTERVAL '29 days' PRECEDING AND CURRENT ROW)
)
SELECT
  *,
  distinct_payees_24h / NULLIF(txn_cnt_24h, 0) AS payees_per_txn_24h,
  (txn_cnt_24h * 7.0) / NULLIF(txn_cnt_7d, 0) AS txn_burst_24h_vs_7d,
  (amt_sum_24h * 7.0) / NULLIF(amt_sum_7d, 0) AS amt_burst_24h_vs_7d,
  amt_sum_24h / NULLIF(txn_cnt_24h, 0) AS avg_ticket_24h,
  ach_txn_cnt_24h / NULLIF(txn_cnt_24h, 0) AS ach_share_24h,
  cross_bank_txn_cnt_24h / NULLIF(txn_cnt_24h, 0) AS cross_bank_share_24h
FROM rolled;

/*
Description: Builds rolling historical counterparty and payee baselines (including prior 30-day activity excluding recent 48-hour windows) to 
flag sudden surges in established account behavior.
*/


PRAGMA threads=4;
PRAGMA memory_limit='6GB';

CREATE OR REPLACE TABLE payee_hist AS
WITH daily_payee_lists AS (
  SELECT
    payer,
    txn_date AS pay_date,
    LIST(DISTINCT payee) AS payees_1d
  FROM tagged_txns
  WHERE payer IS NOT NULL AND payee IS NOT NULL
  GROUP BY payer, txn_date
)
SELECT
  payer,
  pay_date,
  LEN(LIST_DISTINCT(FLATTEN(
    LIST(payees_1d) OVER (
      PARTITION BY payer
      ORDER BY pay_date
      RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW
    )
  ))) AS payees_7d,
  LEN(LIST_DISTINCT(FLATTEN(
    LIST(payees_1d) OVER (
      PARTITION BY payer
      ORDER BY pay_date
      RANGE BETWEEN INTERVAL '29 days' PRECEDING AND CURRENT ROW
    )
  ))) AS payees_30d
FROM daily_payee_lists;

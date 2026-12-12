/*
Description: Combining the raw transactions dataset (~31M rows) with the laudering patterns file to standardise IBM AML Medium transactions dataset for further 
analysis. Known laundering transactions in the raw dataset are now attributed a specific laundering typology (like STACK, BIPARTITIE, FAN-IN, etc.) 
if the same has been mentioned in the laundering patterns file.
*/


CREATE OR REPLACE VIEW tagged_txns AS
WITH patterns_dedup AS (
  SELECT DISTINCT
    typology,
    attempt_id,
    detail,
    CAST(
      TRY_STRPTIME(
        REGEXP_EXTRACT(CAST(timestamp AS VARCHAR), '\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}'),
        '%Y/%m/%d %H:%M'
      ) AS TIMESTAMP
    ) AS ts_norm,
    CAST(from_bank AS VARCHAR) AS from_bank,
    CAST(from_account AS VARCHAR) AS from_account,
    CAST(to_bank AS VARCHAR) AS to_bank,
    CAST(to_account AS VARCHAR) AS to_account,
    CAST(amount_paid AS DOUBLE) AS amount_paid,
    CAST(payment_format AS VARCHAR) AS payment_format
  FROM raw_patterns
  WHERE TRY_STRPTIME(
    REGEXP_EXTRACT(CAST(timestamp AS VARCHAR), '\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}'),
    '%Y/%m/%d %H:%M'
  ) IS NOT NULL
)
SELECT
  t."Timestamp" AS ts,
  CAST(t."Timestamp" AS DATE) AS txn_date,
  CAST(t."From Bank" AS VARCHAR) AS from_bank,
  CAST(t."Account" AS VARCHAR) AS from_account,
  CONCAT(CAST(t."From Bank" AS VARCHAR), '-', CAST(t."Account" AS VARCHAR)) AS payer,
  CAST(t."To Bank" AS VARCHAR) AS to_bank,
  CAST(t."Account_1" AS VARCHAR) AS to_account,
  CONCAT(CAST(t."To Bank" AS VARCHAR), '-', CAST(t."Account_1" AS VARCHAR)) AS payee,
  CAST(t."Amount Paid" AS DOUBLE) AS amount_paid,
  CAST(t."Payment Currency" AS VARCHAR) AS payment_currency,
  CAST(t."Amount Received" AS DOUBLE) AS amount_received,
  CAST(t."Receiving Currency" AS VARCHAR) AS receiving_currency,
  CAST(t."Payment Format" AS VARCHAR) AS payment_format,
  CAST(t."Is Laundering" AS BIGINT) AS is_laundering,
  p.typology,
  p.attempt_id,
  p.detail
FROM raw_txns t
LEFT JOIN patterns_dedup p
  ON CAST(t."Timestamp" AS TIMESTAMP) = p.ts_norm
 AND CAST(t."From Bank" AS VARCHAR) = p.from_bank
 AND CAST(t."Account" AS VARCHAR) = p.from_account
 AND CAST(t."To Bank" AS VARCHAR) = p.to_bank
 AND CAST(t."Account_1" AS VARCHAR) = p.to_account
 AND ABS(CAST(t."Amount Paid" AS DOUBLE) - p.amount_paid) < 0.01
 AND CAST(t."Payment Format" AS VARCHAR) = p.payment_format;



-- Verify matched typologies
SELECT
  COALESCE(typology, 'Untagged') AS typology,
  COUNT(*) AS txn_cnt,
  SUM(is_laundering) AS laundering_cnt
FROM tagged_txns
GROUP BY 1
ORDER BY txn_cnt DESC;

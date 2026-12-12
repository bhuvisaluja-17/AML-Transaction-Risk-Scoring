/*
Description: Comparing laundering capture percentage and false positive rates between v2, v3 and v4 to demonstrate why v4 is a viable model. 
Also compares v4 risk score bands to support a tiered action plan.
*/


---- Query 1: Overall capture and false positive comparison across v2, v3, and v4 (risk_score >= 4)

WITH total_laundering_days AS (
  SELECT COUNT(*) AS total_laundering_count
  FROM risk_scored_v4
  WHERE is_launder_day = 1
),
model_versions AS (
  SELECT 'v2' AS model_version, risk_score, is_launder_day FROM risk_scored_v2
  UNION ALL
  SELECT 'v3' AS model_version, risk_score, is_launder_day FROM risk_scored_v3
  UNION ALL
  SELECT 'v4' AS model_version, risk_score, is_launder_day FROM risk_scored_v4
)
SELECT
  m.model_version,
  COUNT(*) FILTER (WHERE m.risk_score >= 4) AS total_alerts,
  COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 1) AS true_laundering_catches,
  COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 0) AS false_positive_alerts,
  ROUND(
    100.0 * COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 1)
    / NULLIF(t.total_laundering_count, 0),
    2
  ) AS laundering_capture_pct,
  ROUND(
    100.0 * COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 0)
    / NULLIF(COUNT(*) FILTER (WHERE m.risk_score >= 4), 0),
    2
  ) AS alert_false_positive_pct,
  ROUND(
    COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 0)::DOUBLE
    / NULLIF(COUNT(*) FILTER (WHERE m.risk_score >= 4 AND m.is_launder_day = 1), 0),
    1
  ) AS false_positives_per_true_catch
FROM model_versions m
CROSS JOIN total_laundering_days t
GROUP BY m.model_version, t.total_laundering_count
ORDER BY m.model_version;



------ Query 2: Typology-wise capture comparison across v2, v3, and v4 (risk_score >= 4)
WITH v2_by_typology AS (
  SELECT
    typology AS laundering_typology,
    COUNT(*) FILTER (WHERE risk_score >= 4 AND is_launder_day = 1) AS v2_true_catches
  FROM risk_scored_v2
  WHERE is_launder_day = 1
  GROUP BY 1
),
v3_by_typology AS (
  SELECT
    typology AS laundering_typology,
    COUNT(*) FILTER (WHERE risk_score >= 4 AND is_launder_day = 1) AS v3_true_catches
  FROM risk_scored_v3
  WHERE is_launder_day = 1
  GROUP BY 1
),
v4_by_typology AS (
  SELECT
    typology AS laundering_typology,
    COUNT(*) AS total_actual_laundering_days,
    COUNT(*) FILTER (WHERE risk_score >= 4 AND is_launder_day = 1) AS v4_true_catches
  FROM risk_scored_v4
  WHERE is_launder_day = 1
  GROUP BY 1
)
SELECT
  v4.laundering_typology,
  v4.total_actual_laundering_days,
  COALESCE(v2.v2_true_catches, 0) AS v2_true_catches,
  COALESCE(v3.v3_true_catches, 0) AS v3_true_catches,
  v4.v4_true_catches,
  ROUND(100.0 * COALESCE(v2.v2_true_catches, 0) / NULLIF(v4.total_actual_laundering_days, 0), 2) AS v2_capture_pct,
  ROUND(100.0 * COALESCE(v3.v3_true_catches, 0) / NULLIF(v4.total_actual_laundering_days, 0), 2) AS v3_capture_pct,
  ROUND(100.0 * v4.v4_true_catches / NULLIF(v4.total_actual_laundering_days, 0), 2) AS v4_capture_pct
FROM v4_by_typology v4
LEFT JOIN v2_by_typology v2 ON v4.laundering_typology = v2.laundering_typology
LEFT JOIN v3_by_typology v3 ON v4.laundering_typology = v3.laundering_typology
ORDER BY v4.total_actual_laundering_days DESC;



------ Query 3: Capture and false positive comparison for v4 risk scores 4, 5, 6, and >= 7
WITH total_laundering_days AS (
  SELECT COUNT(*) AS total_laundering_count
  FROM risk_scored_v4
  WHERE is_launder_day = 1
),
scored_bands AS (
  SELECT
    CASE
      WHEN risk_score = 4 THEN 'Score 4'
      WHEN risk_score = 5 THEN 'Score 5'
      WHEN risk_score = 6 THEN 'Score 6'
      WHEN risk_score >= 7 THEN 'Score >= 7'
    END AS risk_score_band,
    CASE
      WHEN risk_score = 4 THEN 4
      WHEN risk_score = 5 THEN 5
      WHEN risk_score = 6 THEN 6
      WHEN risk_score >= 7 THEN 7
    END AS band_sort_order,
    risk_score,
    is_launder_day
  FROM risk_scored_v4
  WHERE risk_score >= 4
)
SELECT
  s.risk_score_band,
  COUNT(*) AS alerts_in_band,
  COUNT(*) FILTER (WHERE s.is_launder_day = 1) AS true_laundering_catches,
  COUNT(*) FILTER (WHERE s.is_launder_day = 0) AS false_positive_alerts,
  ROUND(
    100.0 * COUNT(*) FILTER (WHERE s.is_launder_day = 1)
    / NULLIF(t.total_laundering_count, 0),
    2
  ) AS band_capture_of_total_laundering_pct,
  ROUND(
    100.0 * COUNT(*) FILTER (WHERE s.is_launder_day = 0)
    / NULLIF(COUNT(*), 0),
    2
  ) AS band_false_positive_pct,
  ROUND(
    COUNT(*) FILTER (WHERE s.is_launder_day = 0)::DOUBLE
    / NULLIF(COUNT(*) FILTER (WHERE s.is_launder_day = 1), 0),
    1
  ) AS false_positives_per_true_catch
FROM scored_bands s
CROSS JOIN total_laundering_days t
GROUP BY s.risk_score_band, s.band_sort_order, t.total_laundering_count
ORDER BY s.band_sort_order;

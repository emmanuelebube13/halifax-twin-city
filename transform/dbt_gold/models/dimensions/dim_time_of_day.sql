{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_time_of_day_hour ON {{ this }} (hour_of_day)"
  )
}}

SELECT h.hour_of_day::integer AS hour_of_day,
       lpad(h.hour_of_day::text, 2, '0') || ':00' AS hour_label,
       CASE
         WHEN h.hour_of_day BETWEEN 6 AND 8 THEN 'Morning rush'
         WHEN h.hour_of_day BETWEEN 9 AND 14 THEN 'Midday'
         WHEN h.hour_of_day BETWEEN 15 AND 17 THEN 'Afternoon rush'
         WHEN h.hour_of_day BETWEEN 18 AND 21 THEN 'Evening'
         ELSE 'Overnight'
       END AS service_period_name,
       (h.hour_of_day IN (6, 7, 8, 15, 16, 17)) AS peak_period_flag,
       (h.hour_of_day BETWEEN 7 AND 18) AS frequent_service_window_flag
  FROM generate_series(0, 23) AS h(hour_of_day)

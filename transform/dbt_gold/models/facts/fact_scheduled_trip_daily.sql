{{
  config(
    materialized='incremental',
    unique_key=['service_date', 'scheduled_trip_id'],
    incremental_strategy='delete+insert',
    post_hook="CREATE INDEX IF NOT EXISTS ix_gold_fact_scheduled_trip_daily_day_status ON {{ this }} (service_date, trip_status)"
  )
}}

WITH bounds AS (
    SELECT (min(f.fetched_ts) AT TIME ZONE 'America/Halifax')::date AS min_day,
           (now() AT TIME ZONE 'America/Halifax')::date AS max_day
      FROM {{ source('bronze', 'feed_fetch') }} f
     WHERE f.source_id = 'SRC-002'
       AND f.http_status = 200
),
target_days AS (
    SELECT g.day::date AS day
      FROM bounds b
     CROSS JOIN LATERAL generate_series(
           {% if is_incremental() %}
               greatest(
                   b.min_day,
                   coalesce((SELECT max(service_date) - 1 FROM {{ this }}), b.min_day)
               ),
           {% else %}
               b.min_day,
           {% endif %}
               b.max_day,
               interval '1 day'
           ) AS g(day)
     WHERE b.min_day IS NOT NULL
)
SELECT s.service_date,
       s.scheduled_trip_id,
       s.source_trip_key,
       s.route_asset_id,
       s.route_short_name,
       s.direction_code,
       s.trip_headsign,
       s.first_departure_ts,
       s.last_arrival_ts,
       s.trip_event_id,
       s.trip_status,
       300::integer AS coverage_gap_seconds,
       now() AS dw_refreshed_ts
  FROM target_days d
 CROSS JOIN LATERAL gold.scheduled_trip_status(d.day, now(), 300) AS s

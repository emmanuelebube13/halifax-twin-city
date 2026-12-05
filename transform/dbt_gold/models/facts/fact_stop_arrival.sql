{{
  config(
    materialized='incremental',
    unique_key='arrival_event_id',
    incremental_strategy='delete+insert',
    post_hook=[
      "CREATE INDEX IF NOT EXISTS ix_gold_fact_stop_arrival_day_route_hour ON {{ this }} (service_date, route_asset_id, hour_of_day)",
      "CREATE INDEX IF NOT EXISTS ix_gold_fact_stop_arrival_day_stop ON {{ this }} (service_date, stop_asset_id)"
    ]
  )
}}

WITH target_days AS (
    SELECT DISTINCT te.event_date AS service_date
      FROM {{ source('silver', 'event') }} te
     WHERE te.event_type_code = 'Trip'
       AND te.source_id = 'SRC-002'
    {% if is_incremental() %}
       AND te.event_date >= (
           SELECT coalesce(max(service_date) - 1, date '2020-01-01')
             FROM {{ this }}
       )
    {% endif %}
),
planned AS MATERIALIZED (
    SELECT d.service_date,
           p.schedule_version_id,
           p.scheduled_trip_id,
           p.source_trip_key,
           p.route_asset_id,
           p.route_short_name,
           p.direction_code,
           p.trip_headsign,
           p.stop_sequence_number,
           p.stop_asset_id,
           p.stop_code,
           p.stop_name,
           p.scheduled_arrival_ts,
           p.scheduled_departure_ts
      FROM target_days d
     CROSS JOIN LATERAL gold.planned_stop_time(d.service_date) AS p
),
observed AS MATERIALIZED (
    SELECT sa.event_id AS arrival_event_id,
           te.event_date AS service_date,
           ae.event_date AS arrival_date,
           extract(hour FROM ae.event_start_ts AT TIME ZONE 'America/Halifax')::integer AS hour_of_day,
           te.event_id AS trip_event_id,
           split_part(te.source_event_key, '|', 1)::varchar AS source_trip_key,
           p.scheduled_trip_id,
           t.route_asset_id,
           r.route_short_name,
           p.direction_code,
           sa.stop_sequence_number,
           sa.stop_asset_id,
           s.stop_code,
           s.stop_name,
           ae.subsector_id,
           ae.source_id,
           ae.event_start_ts AS actual_arrival_ts,
           sa.actual_departure_ts,
           p.scheduled_arrival_ts,
           p.scheduled_departure_ts,
           sa.reported_delay_seconds
      FROM target_days d
      JOIN {{ source('silver', 'event') }} te
        ON te.event_date = d.service_date
      JOIN {{ source('silver', 'trip') }} t
        ON t.event_id = te.event_id
      JOIN {{ source('silver', 'stop_arrival') }} sa
        ON sa.trip_event_id = te.event_id
      JOIN {{ source('silver', 'event') }} ae
        ON ae.event_id = sa.event_id
      JOIN {{ source('silver', 'route') }} r
        ON r.asset_id = t.route_asset_id
      JOIN {{ source('silver', 'stop') }} s
        ON s.asset_id = sa.stop_asset_id
      LEFT JOIN planned p
        ON p.service_date = te.event_date
       AND p.source_trip_key = split_part(te.source_event_key, '|', 1)
       AND p.stop_sequence_number = sa.stop_sequence_number
     WHERE te.event_type_code = 'Trip'
       AND te.source_id = 'SRC-002'
),
planned_ranked AS (
    SELECT p.service_date,
           p.source_trip_key,
           p.stop_sequence_number,
           row_number() OVER w AS planned_rank,
           extract(epoch FROM p.scheduled_arrival_ts - lag(p.scheduled_arrival_ts) OVER w)::numeric AS scheduled_headway_seconds
      FROM planned p
    WINDOW w AS (
        PARTITION BY p.service_date, p.stop_asset_id, p.route_asset_id, p.direction_code
        ORDER BY p.scheduled_arrival_ts, p.source_trip_key
    )
),
matched_for_headway AS (
    SELECT o.arrival_event_id,
           o.service_date,
           o.stop_asset_id,
           o.route_asset_id,
           o.direction_code,
           o.source_trip_key,
           o.actual_arrival_ts,
           pl.planned_rank,
           pl.scheduled_headway_seconds
      FROM observed o
      JOIN planned_ranked pl
        ON pl.service_date = o.service_date
       AND pl.source_trip_key = o.source_trip_key
       AND pl.stop_sequence_number = o.stop_sequence_number
     WHERE o.scheduled_trip_id IS NOT NULL
),
headways AS (
    SELECT m.arrival_event_id,
           extract(epoch FROM m.actual_arrival_ts - lag(m.actual_arrival_ts) OVER w)::numeric AS actual_headway_seconds,
           m.scheduled_headway_seconds,
           extract(epoch FROM lead(m.actual_arrival_ts) OVER w - m.actual_arrival_ts)::numeric AS next_actual_headway_seconds,
           coalesce(abs(m.planned_rank - lag(m.planned_rank) OVER w) = 1, false) AS headway_complete
      FROM matched_for_headway m
    WINDOW w AS (
        PARTITION BY m.service_date, m.stop_asset_id, m.route_asset_id, m.direction_code
        ORDER BY m.actual_arrival_ts, m.source_trip_key
    )
),
observed_with_segments AS (
    SELECT o.*,
           lag(o.stop_sequence_number) OVER w AS prev_stop_seq,
           lag(o.stop_asset_id) OVER w AS raw_prev_stop_asset_id,
           lag(o.stop_name) OVER w AS raw_prev_stop_name,
           lag(o.actual_arrival_ts) OVER w AS prev_actual_arrival_ts,
           lag(o.actual_departure_ts) OVER w AS prev_actual_departure_ts,
           lag(o.scheduled_departure_ts) OVER w AS prev_scheduled_departure_ts
      FROM observed o
    WINDOW w AS (
        PARTITION BY o.trip_event_id
        ORDER BY o.stop_sequence_number
    )
)
SELECT o.arrival_event_id,
       o.service_date,
       o.arrival_date,
       o.hour_of_day,
       o.trip_event_id,
       o.source_trip_key,
       o.scheduled_trip_id,
       o.route_asset_id,
       o.route_short_name,
       o.direction_code,
       o.stop_sequence_number,
       o.stop_asset_id,
       o.stop_code,
       o.stop_name,
       o.subsector_id,
       o.source_id,
       o.actual_arrival_ts,
       o.actual_departure_ts,
       o.scheduled_arrival_ts,
       o.scheduled_departure_ts,
       o.reported_delay_seconds,
       h.actual_headway_seconds,
       h.scheduled_headway_seconds,
       h.next_actual_headway_seconds,
       coalesce(h.headway_complete, false) AS headway_complete,
       CASE
         WHEN o.prev_stop_seq = o.stop_sequence_number - 1
          AND o.prev_scheduled_departure_ts IS NOT NULL
          AND o.scheduled_arrival_ts IS NOT NULL
         THEN o.raw_prev_stop_asset_id
       END AS prev_stop_asset_id,
       CASE
         WHEN o.prev_stop_seq = o.stop_sequence_number - 1
          AND o.prev_scheduled_departure_ts IS NOT NULL
          AND o.scheduled_arrival_ts IS NOT NULL
         THEN o.raw_prev_stop_name
       END AS prev_stop_name,
       CASE
         WHEN o.prev_stop_seq = o.stop_sequence_number - 1
          AND o.prev_scheduled_departure_ts IS NOT NULL
          AND o.scheduled_arrival_ts IS NOT NULL
         THEN extract(epoch FROM o.actual_arrival_ts - coalesce(o.prev_actual_departure_ts, o.prev_actual_arrival_ts))::numeric
       END AS segment_actual_seconds,
       CASE
         WHEN o.prev_stop_seq = o.stop_sequence_number - 1
          AND o.prev_scheduled_departure_ts IS NOT NULL
          AND o.scheduled_arrival_ts IS NOT NULL
         THEN extract(epoch FROM o.scheduled_arrival_ts - o.prev_scheduled_departure_ts)::numeric
       END AS segment_scheduled_seconds,
       (o.reported_delay_seconds BETWEEN -60 AND 300) AS on_time_flag,
       (o.reported_delay_seconds > 300) AS late_flag,
       (o.reported_delay_seconds < -60) AS early_flag,
       coalesce(
         coalesce(h.headway_complete, false)
         AND h.scheduled_headway_seconds > 0
         AND h.actual_headway_seconds < 0.25 * h.scheduled_headway_seconds,
         false
       ) AS bunched_flag,
       coalesce(
         coalesce(h.headway_complete, false)
         AND h.scheduled_headway_seconds > 0
         AND h.actual_headway_seconds < 0.25 * h.scheduled_headway_seconds
         AND h.next_actual_headway_seconds > 1.5 * h.scheduled_headway_seconds,
         false
       ) AS bunched_then_long_gap_flag,
       now() AS dw_refreshed_ts
  FROM observed_with_segments o
  LEFT JOIN headways h
    ON h.arrival_event_id = o.arrival_event_id

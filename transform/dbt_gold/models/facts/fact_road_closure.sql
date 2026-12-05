{{
  config(
    post_hook=[
      "CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_fact_road_closure_pk ON {{ this }} (closure_event_id)",
      "CREATE INDEX IF NOT EXISTS ix_gold_fact_road_closure_start_date ON {{ this }} (start_date)"
    ]
  )
}}

WITH active_routes AS MATERIALIZED (
    SELECT r.asset_id AS route_asset_id,
           ST_Transform(rl.location_geometry, 32620) AS geom_32620
      FROM {{ source('silver', 'route') }} r
      JOIN {{ source('silver', 'asset') }} a
        ON a.asset_id = r.asset_id
      JOIN {{ source('silver', 'location') }} rl
        ON rl.location_id = a.location_id
     WHERE a.asset_status_code = 'Active'
       AND rl.location_geometry IS NOT NULL
),
closure_route_proximity AS (
    SELECT e.event_id AS closure_event_id,
           count(DISTINCT ar.route_asset_id)::integer AS near_bus_route_count
      FROM {{ source('silver', 'event') }} e
      JOIN {{ source('silver', 'location') }} l
        ON l.location_id = e.location_id
      JOIN active_routes ar
        ON ST_DWithin(ST_Transform(l.location_geometry, 32620), ar.geom_32620, 20.0)
     WHERE e.event_type_code = 'Road Closure'
       AND l.location_geometry IS NOT NULL
     GROUP BY e.event_id
)
SELECT e.event_id AS closure_event_id,
       e.source_event_key,
       e.event_date AS start_date,
       e.event_start_ts,
       e.event_end_ts,
       e.event_status_code,
       e.subsector_id,
       e.source_id,
       rc.closure_type_code,
       rc.closure_reason_code,
       rc.detour_description,
       l.location_name,
       l.centroid_latitude,
       l.centroid_longitude,
       CASE
         WHEN e.event_end_ts IS NOT NULL
         THEN round((extract(epoch FROM e.event_end_ts - e.event_start_ts) / 86400.0)::numeric, 1)
       END AS planned_duration_days,
       (e.event_start_ts <= now() AND e.event_end_ts IS NOT NULL AND e.event_end_ts > now()) AS in_effect_flag,
       coalesce(p.near_bus_route_count, 0) AS near_bus_route_count,
       (coalesce(p.near_bus_route_count, 0) > 0) AS near_bus_route_flag,
       now() AS dw_refreshed_ts
  FROM {{ source('silver', 'event') }} e
  JOIN {{ source('silver', 'road_closure') }} rc
    ON rc.event_id = e.event_id
  LEFT JOIN {{ source('silver', 'location') }} l
    ON l.location_id = e.location_id
  LEFT JOIN closure_route_proximity p
    ON p.closure_event_id = e.event_id
 WHERE e.event_type_code = 'Road Closure'

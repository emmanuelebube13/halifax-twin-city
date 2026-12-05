{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_route_segment_distance_pk ON {{ this }} (route_asset_id, from_stop_asset_id, to_stop_asset_id)"
  )
}}

WITH pairs AS (
    SELECT st.route_asset_id,
           sst1.stop_asset_id AS from_stop_asset_id,
           sst2.stop_asset_id AS to_stop_asset_id
      FROM {{ source('silver', 'scheduled_stop_time') }} sst1
      JOIN {{ source('silver', 'scheduled_stop_time') }} sst2
        ON sst2.scheduled_trip_id = sst1.scheduled_trip_id
       AND sst2.stop_sequence_number = sst1.stop_sequence_number + 1
      JOIN {{ source('silver', 'scheduled_trip') }} st
        ON st.scheduled_trip_id = sst1.scheduled_trip_id
    UNION
    SELECT t.route_asset_id,
           sa1.stop_asset_id AS from_stop_asset_id,
           sa2.stop_asset_id AS to_stop_asset_id
      FROM {{ source('silver', 'stop_arrival') }} sa1
      JOIN {{ source('silver', 'stop_arrival') }} sa2
        ON sa2.trip_event_id = sa1.trip_event_id
       AND sa2.stop_sequence_number = sa1.stop_sequence_number + 1
      JOIN {{ source('silver', 'trip') }} t
        ON t.event_id = sa1.trip_event_id
)
SELECT p.route_asset_id,
       p.from_stop_asset_id,
       p.to_stop_asset_id,
       round(dist.straight_m::numeric, 1) AS straight_line_metres,
       dist.route_m::numeric AS route_path_metres
  FROM pairs p
  JOIN {{ source('silver', 'asset') }} af       ON af.asset_id = p.from_stop_asset_id
  JOIN {{ source('silver', 'location') }} lf    ON lf.location_id = af.location_id
  JOIN {{ source('silver', 'asset') }} at       ON at.asset_id = p.to_stop_asset_id
  JOIN {{ source('silver', 'location') }} lt    ON lt.location_id = at.location_id
  LEFT JOIN {{ source('silver', 'route') }} rt  ON rt.asset_id = p.route_asset_id
  LEFT JOIN {{ source('silver', 'asset') }} ar  ON ar.asset_id = rt.asset_id
  LEFT JOIN {{ source('silver', 'location') }} rl ON rl.location_id = ar.location_id
 CROSS JOIN LATERAL (
       SELECT ST_Distance(lf.location_geometry::geography, lt.location_geometry::geography) AS straight_m,
              CASE
                WHEN rl.location_geometry IS NOT NULL
                 AND ST_GeometryType(rl.location_geometry) = 'ST_LineString'
                THEN CASE
                  WHEN ST_Distance(rl.location_geometry::geography, lf.location_geometry::geography) <= 80
                   AND ST_Distance(rl.location_geometry::geography, lt.location_geometry::geography) <= 80
                   AND ST_LineLocatePoint(rl.location_geometry, lf.location_geometry)
                       < ST_LineLocatePoint(rl.location_geometry, lt.location_geometry)
                  THEN coalesce(
                         nullif(
                           ST_Length(
                             ST_LineSubstring(
                               rl.location_geometry,
                               ST_LineLocatePoint(rl.location_geometry, lf.location_geometry),
                               ST_LineLocatePoint(rl.location_geometry, lt.location_geometry)
                             )::geography
                           ),
                           0
                         ),
                         ST_Distance(lf.location_geometry::geography, lt.location_geometry::geography)
                       )
                  ELSE ST_Distance(lf.location_geometry::geography, lt.location_geometry::geography)
                END
                ELSE ST_Distance(lf.location_geometry::geography, lt.location_geometry::geography)
              END AS route_m
 ) dist

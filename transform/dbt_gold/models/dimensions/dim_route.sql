{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_route_route_asset_id ON {{ this }} (route_asset_id)"
  )
}}

SELECT r.asset_id AS route_asset_id,
       a.source_asset_key,
       r.route_short_name,
       r.route_long_name,
       r.route_mode_code,
       a.asset_status_code,
       a.subsector_id,
       a.source_id,
       l.centroid_latitude,
       l.centroid_longitude,
       r.valid_from_ts,
       r.dw_loaded_ts
  FROM {{ source('silver', 'route') }} r
  JOIN {{ source('silver', 'asset') }} a ON a.asset_id = r.asset_id
  LEFT JOIN {{ source('silver', 'location') }} l ON l.location_id = a.location_id

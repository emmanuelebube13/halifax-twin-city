{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_stop_stop_asset_id ON {{ this }} (stop_asset_id)"
  )
}}

SELECT s.asset_id AS stop_asset_id,
       a.source_asset_key,
       s.stop_code,
       s.stop_name,
       s.stop_kind_code,
       s.parent_stop_asset_id,
       s.wheelchair_boarding_code,
       s.shelter_flag,
       a.asset_status_code,
       a.subsector_id,
       a.source_id,
       l.centroid_latitude,
       l.centroid_longitude,
       s.valid_from_ts,
       s.dw_loaded_ts
  FROM {{ source('silver', 'stop') }} s
  JOIN {{ source('silver', 'asset') }} a ON a.asset_id = s.asset_id
  LEFT JOIN {{ source('silver', 'location') }} l ON l.location_id = a.location_id

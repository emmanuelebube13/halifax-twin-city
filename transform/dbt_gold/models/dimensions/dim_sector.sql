{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_sector_subsector_id ON {{ this }} (subsector_id)"
  )
}}

SELECT ss.subsector_id,
       ss.subsector_name,
       s.sector_id,
       s.sector_name,
       s.sector_description,
       s.phase_number
  FROM {{ source('silver', 'subsector') }} ss
  JOIN {{ source('silver', 'sector') }} s USING (sector_id)

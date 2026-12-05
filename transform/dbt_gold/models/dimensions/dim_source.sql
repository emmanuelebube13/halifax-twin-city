{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_source_source_id ON {{ this }} (source_id)"
  )
}}

SELECT s.source_id,
       s.dataset_name,
       p.party_name AS publisher_name,
       s.cadence_code,
       s.availability_code,
       s.licence_name,
       s.reliability_tier_code,
       s.source_status_code
  FROM {{ source('silver', 'source') }} s
  LEFT JOIN {{ source('silver', 'party') }} p ON p.party_id = s.publisher_party_id

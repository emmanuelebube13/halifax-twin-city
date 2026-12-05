{{
  config(
    post_hook=[
      "CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_fact_building_permit_pk ON {{ this }} (permit_event_id)",
      "CREATE INDEX IF NOT EXISTS ix_gold_fact_building_permit_issue_date ON {{ this }} (issue_date)",
      "CREATE INDEX IF NOT EXISTS ix_gold_fact_building_permit_year_type ON {{ this }} (issue_year, permit_type_code)"
    ]
  )
}}

SELECT e.event_id AS permit_event_id,
       e.source_event_key AS permit_number,
       e.event_date AS issue_date,
       extract(year FROM e.event_date)::integer AS issue_year,
       (e.event_end_ts AT TIME ZONE 'America/Halifax')::date AS completion_date,
       e.event_start_ts AS issue_ts,
       e.event_end_ts AS completion_ts,
       e.event_status_code,
       e.subsector_id,
       e.source_id,
       bp.permit_type_code,
       bp.work_description,
       bp.construction_value_amount,
       bp.units_created_count,
       bp.units_removed_count,
       (coalesce(bp.units_created_count, 0) - coalesce(bp.units_removed_count, 0)) AS net_units_count,
       CASE
         WHEN e.event_end_ts IS NOT NULL AND e.event_end_ts >= e.event_start_ts
         THEN round(extract(epoch FROM e.event_end_ts - e.event_start_ts) / 86400.0)::integer
       END AS issue_to_completion_days,
       l.location_name,
       l.centroid_latitude,
       l.centroid_longitude,
       now() AS dw_refreshed_ts
  FROM {{ source('silver', 'event') }} e
  JOIN {{ source('silver', 'building_permit') }} bp
    ON bp.event_id = e.event_id
  LEFT JOIN {{ source('silver', 'location') }} l
    ON l.location_id = e.location_id
 WHERE e.event_type_code = 'Building Permit'

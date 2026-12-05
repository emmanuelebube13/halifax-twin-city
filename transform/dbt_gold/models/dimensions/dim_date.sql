{{
  config(
    post_hook="CREATE UNIQUE INDEX IF NOT EXISTS ix_gold_dim_date_calendar_date ON {{ this }} (calendar_date)"
  )
}}

SELECT calendar_date,
       calendar_year,
       quarter_number,
       month_number,
       to_char(calendar_date, 'Mon')::varchar(10) AS month_short_name,
       to_char(calendar_date, 'YYYY-MM')::varchar(7) AS year_month_code,
       week_of_year_number,
       day_of_week_name,
       extract(isodow FROM calendar_date)::integer AS day_of_week_iso,
       weekend_flag,
       statutory_holiday_flag,
       holiday_name,
       season_name
  FROM {{ source('silver', 'calendar_date') }}

# Learning note: Silver-to-Gold Kimball star schema and BI layer (`t16-gold-star-schema`)

25 Nov 2026 · Prepared for Emmanuel Mbachu (Cards T16 & T17, Gate 2 foundation)

## 1. What was built and why

In Phase 1 we saw why a normalized third-normal-form (3NF) Silver warehouse (`63` tables) is ideal for data integrity and single-point updates, yet expensive when dashboards or API endpoints repeatedly join six tables, expand schedules day by day, and compute window functions on demand (`1.8–2.4 s` after just four days of data).

In Phase 2 we added the **Gold Kimball dimensional layer** (`transform/dbt_gold/`) while keeping the existing read-only data quality project (`transform/dbt/`) untouched:

1. **Seven conformed dimensions (`gold.dim_*`):**
   - `gold.dim_date` (`7,670` calendar days, Nova Scotia holidays, seasons, year-month codes)
   - `gold.dim_time_of_day` (`24` hours, Halifax rush-hour service periods, peak and frequent-service flags)
   - `gold.dim_sector` (`29` Phase 1 + core subsectors joined to the `17` sectors)
   - `gold.dim_source` (`18` sources with publisher, cadence, licence, and reliability tier)
   - `gold.dim_route` (`81` routes with mode, status, and centroid coordinates)
   - `gold.dim_stop` (`2,358` stops with HRM `stop_code`, accessibility, shelter, and coordinates)
   - `gold.dim_route_segment_distance` (`5,171` consecutive stop-to-stop pairs with pre-computed route-path and straight-line metres so PostGIS `ST_LineSubstring` never runs at query time)

2. **Four Kimball fact tables (`gold.fact_*`):**
   - `gold.fact_stop_arrival` (incremental with a 2-day rolling lookback: one row per recorded arrival with `reported_delay_seconds`, `actual_headway_seconds`, `scheduled_headway_seconds`, `headway_complete`, consecutive stop `segment_actual_seconds` / `segment_scheduled_seconds`, and ready-made boolean flags `on_time_flag`, `late_flag`, `early_flag`, `bunched_flag` for drag-and-drop BI visuals)
   - `gold.fact_scheduled_trip_daily` (incremental: one row per planned trip per service day with `Seen`, `Cancelled`, `Not seen`, `Not covered`, `Not yet due`)
   - `gold.fact_road_closure` (civic closures with duration days, `in_effect_flag`, and 20 m bus-route proximity `near_bus_route_count`)
   - `gold.fact_building_permit` (`14,822` issued permits with net new units, construction value, and `issue_to_completion_days`)

3. **Serving API Gold fast path (`services/api/halifax_api/numbers.py` & `layers.py`) and BI security (`database/gold/bi_reader.sql`):**
   - When `gold.fact_stop_arrival` and its companion tables are populated, `/v1/numbers/*` and `/v1/layers/*` (`TRN-Q02`, `Q03`, `Q04`, `Q05`, `Q11`) query `gold.*` directly in milliseconds, falling back automatically to the `gold.*()` SQL functions in function-only test databases.
   - `database/gold/bi_reader.sql` defines a read-only PostgreSQL role (`bi_reader`) restricted strictly to `SCHEMA gold` (`30 s` statement timeout, `default_transaction_read_only = on`), keeping `silver` and `bronze` isolated from BI tools.

## 2. How to run and verify

```powershell
# 1. Incremental Gold refresh + Kimball PK/FK dbt tests:
powershell -ExecutionPolicy Bypass -File halifax-twin-city\scripts\gold-refresh.ps1

# 2. Full rebuild + dbt lineage documentation:
powershell -ExecutionPolicy Bypass -File halifax-twin-city\transform\dbt_gold\run-gold.ps1 -FullRefresh -DocsGenerate

# 3. Independent Gate 2 SQL reconciliation (verifies zero difference between Gold tables and Silver):
C:\halifax-twin-data\pgsql\bin\psql.exe -h localhost -p 5433 -U postgres -w -d halifax_twin -f halifax-twin-city\database\gold\reconcile_gold.sql

# 4. Keep verifying that the read-only Silver DQ project still passes:
C:\Users\emman\AppData\Local\Programs\Python\Python312\python.exe -m unittest halifax-twin-city\transform\dbt\test_rule_coverage.py
```

## 3. Hands-on exercise: your first Kimball star query & Power BI Desktop connection

### Part A — Run a 3-table Kimball star query by hand

In `psql` (or DBeaver / pgAdmin connected over Tailscale to `100.112.70.72:5433`), run this star-schema query joining `fact_stop_arrival` to `dim_route`, `dim_time_of_day`, and `dim_date`—notice there are no complex GTFS interval calculations or lateral joins needed:

```sql
SELECT r.route_short_name,
       t.service_period_name,
       count(*) AS arrivals,
       round(100.0 * count(*) FILTER (WHERE f.late_flag) / count(*), 1) AS late_pct
  FROM gold.fact_stop_arrival f
  JOIN gold.dim_route r       ON r.route_asset_id = f.route_asset_id
  JOIN gold.dim_time_of_day t ON t.hour_of_day = f.hour_of_day
  JOIN gold.dim_date d        ON d.calendar_date = f.service_date
 WHERE d.weekend_flag = false
   AND f.reported_delay_seconds IS NOT NULL
 GROUP BY 1, 2
 HAVING count(*) >= 30
 ORDER BY late_pct DESC
 LIMIT 15;
```

### Part B — Connect Power BI Desktop on your PC over Tailscale

1. Open **Power BI Desktop** (free on Windows) -> **Get Data** -> **PostgreSQL database**.
2. Enter **Server:** `100.112.70.72:5433` and **Database:** `halifax_twin`, choose **Import** (or **DirectQuery**), and sign in with your database credentials.
3. Expand only the **`gold`** schema and select `dim_date`, `dim_time_of_day`, `dim_route`, `dim_stop`, and `fact_stop_arrival` -> **Load**.
4. Open Power BI's **Model view**: arrange the four `dim_*` tables around `fact_stop_arrival` (1-to-many single-direction relationships on `calendar_date -> service_date`, `hour_of_day`, `route_asset_id`, `stop_asset_id`)—that is your first live Kimball star model for `TRN-Q02`.

## 4. Enterprise and certification mapping

Kimball dimensional modelling—grain declaration, conformed dimensions, enterprise bus matrix, and star-schema relationship cardinality (**Microsoft PL-300 Power BI Data Analyst**, **CDMP Data Modelling & Design**, and **dbt Analytics Engineering**).

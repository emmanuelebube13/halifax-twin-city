# Silver-to-Gold source-to-target mapping

Step 10, part 2 of the data-design method (Card T16 / Gate 2). 25 Nov 2026.

The first mapping (`sttm.md` and `sttm.csv`) covers Bronze to Silver. This document maps the conformed 3NF Silver layer (`silver.*`, plus `bronze.feed_fetch` for feed-coverage checks) to the materialized Kimball star schemas in `gold.*`, built by the dbt project in `transform/dbt_gold/`. The full column-by-column mapping is `sttm-gold.csv`.

Every metric in the materialized Gold tables uses the same business-rule defaults documented in `config/business-rules.yaml` and `database/gold/README.md` (on-time window `-60` to `+300` seconds, bunched ratio `0.25`, long-gap ratio `1.5`, coverage gap `300` seconds, closure route buffer `20` metres), so serving API queries (`/v1/numbers/*`), BI tools connected via `bi_reader`, and the read-only reference SQL functions (`gold.*()`) agree with zero discrepancy (`reconcile_gold.sql`).

## Star schema grain declaration

| Gold table | Role | Grain | Update strategy | Primary key | Dimensions joined | Questions and BI panels served |
| --- | --- | --- | --- | --- | --- | --- |
| `gold.dim_date` | Dimension | One row per calendar date (2015-01-01 to 2035-12-31) | Full table rebuild (`table`) | `calendar_date` | None | All questions across Transportation, Public Works, and Housing & Real Estate; BI calendar slicers |
| `gold.dim_time_of_day` | Dimension | One row per Halifax clock hour (`0` to `23`) | Full table rebuild (`table`) | `hour_of_day` | None | `TRN-Q02`, `TRN-Q03`; hourly heatmaps and peak-period filters |
| `gold.dim_sector` | Dimension | One row per subsector joined to its parent sector | Full table rebuild (`table`) | `subsector_id` | None | All questions; cross-sector executive summary and T25 sector slicer |
| `gold.dim_source` | Dimension | One row per registered data source with publisher name | Full table rebuild (`table`) | `source_id` | None | All questions; trust/provenance footers, reliability tier, and licence attribution |
| `gold.dim_route` | Dimension | One row per current Halifax Transit route (`Bus` or `Ferry`) | Full table rebuild (`table`) | `route_asset_id` | `dim_sector`, `dim_source` | `TRN-Q01` to `TRN-Q05`, `TRN-Q11`, `TRN-Q25`, `PWK-Q16`; route scorecards and map pins |
| `gold.dim_stop` | Dimension | One row per current Halifax Transit stop or station | Full table rebuild (`table`) | `stop_asset_id` | `dim_sector`, `dim_source` | `TRN-Q03`, `TRN-Q04`, `TRN-Q09`, `TRN-Q11`; stop wait rankings and point maps |
| `gold.dim_route_segment_distance` | Dimension | One row per consecutive stop pair `(route, from_stop, to_stop)` | Full table rebuild (`table`) | `(route_asset_id, from_stop_asset_id, to_stop_asset_id)` | `dim_route`, `dim_stop` | `TRN-Q11`; straight-line and route-path corridor speed panels |
| `gold.fact_stop_arrival` | Fact | One row per recorded `SRC-002` stop arrival | Incremental `delete+insert` on `arrival_event_id` (rolling 1-day lookback) | `arrival_event_id` | `dim_date` (`service_date`, `arrival_date`), `dim_time_of_day`, `dim_route`, `dim_stop`, `dim_sector`, `dim_source` | `TRN-Q02`, `TRN-Q03`, `TRN-Q04`, `TRN-Q09`, `TRN-Q11`; transit reliability, bunching, excess wait, and segment speed panels |
| `gold.fact_scheduled_trip_daily` | Fact | One row per planned trip per GTFS service date | Incremental `delete+insert` on `(service_date, scheduled_trip_id)` (rolling 1-day lookback) | `(service_date, scheduled_trip_id)` | `dim_date` (`service_date`), `dim_route` | `TRN-Q05`; daily trips planned vs run / cancelled / missed / uncovered |
| `gold.fact_road_closure` | Fact | One row per `Road Closure` event (`SRC-015`) | Full table rebuild (`table`) | `closure_event_id` | `dim_date` (`start_date`), `dim_sector`, `dim_source`, spatial proximity to `dim_route` | `TRN-Q09`, `TRN-Q25`, `PWK-Q13`, `PWK-Q16`; active/upcoming closures, duration bands, and transit-impact panels |
| `gold.fact_building_permit` | Fact | One row per issued `Building Permit` event (`SRC-066`) | Full table rebuild (`table`) | `permit_event_id` | `dim_date` (`issue_date`, `completion_date`), `dim_sector`, `dim_source` | `HRE-Q08`, `HRE-Q29`, `HRE-Q30`; annual units created, construction value, and issue-to-completion cycle times |

## Conformed dimensions bus matrix

| Fact table | Sector(s) | `dim_date` | `dim_time_of_day` | `dim_sector` | `dim_source` | `dim_route` | `dim_stop` | `dim_route_segment_distance` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `gold.fact_stop_arrival` | Transportation | X (`service_date`, `arrival_date`) | X (`hour_of_day`) | X (`subsector_id`) | X (`source_id`) | X (`route_asset_id`) | X (`stop_asset_id`, `prev_stop_asset_id`) | X (via `route_asset_id`, `prev_stop_asset_id`, `stop_asset_id`) |
| `gold.fact_scheduled_trip_daily` | Transportation | X (`service_date`) | - | - | - | X (`route_asset_id`) | - | - |
| `gold.fact_road_closure` | Public Works, Transportation | X (`start_date`) | - | X (`subsector_id`) | X (`source_id`) | Spatial (`near_bus_route_count` within 20 m) | - | - |
| `gold.fact_building_permit` | Housing & Real Estate | X (`issue_date`, `completion_date`) | - | X (`subsector_id`) | X (`source_id`) | - | - | - |

`dim_date`, `dim_sector`, and `dim_source` are conformed across all three sectors (`S04` Transportation, `S05` Public Works, `S09` Housing & Real Estate), allowing a single BI semantic model to slice transit reliability, roadworks, and housing supply on shared calendars, sectors, and source trust tiers.

## Gold data quality rules (`GOLD-DQ-001` to `GOLD-DQ-012`)

Severity follows `standards.md`: **error** means the Gold build or reconciliation fails Gate 2 and must be investigated; **warn** means a known upstream nuance or threshold condition is surfaced for review without blocking reconciliation.

| Rule id | Severity | Target table(s) | Check description |
| --- | --- | --- | --- |
| `GOLD-DQ-001` | error | All 7 dims and 4 facts | Primary key uniqueness and non-nullity on every Gold table (`calendar_date`, `hour_of_day`, `subsector_id`, `source_id`, `route_asset_id`, `stop_asset_id`, `(route_asset_id, from_stop_asset_id, to_stop_asset_id)`, `arrival_event_id`, `(service_date, scheduled_trip_id)`, `closure_event_id`, `permit_event_id`). |
| `GOLD-DQ-002` | error | All 4 facts, `dim_route`, `dim_stop`, `dim_route_segment_distance` | Referential integrity: every `service_date`, `start_date`, `issue_date`, `hour_of_day`, `subsector_id`, `source_id`, `route_asset_id`, and `stop_asset_id` resolves to a row in its conformed Gold dimension. |
| `GOLD-DQ-003` | error | `fact_stop_arrival` | Row count parity per `service_date` over the last 7 service days matches `gold.observed_stop_arrival(day)` (`diff = 0`). |
| `GOLD-DQ-004` | error | `fact_stop_arrival` | `TRN-Q02` reconciliation over the last 7 service days: `arrival_count` (`reported_delay_seconds IS NOT NULL`) and `late_count` (`late_flag`) match `gold.route_lateness_by_hour` (`diff = 0`). |
| `GOLD-DQ-005` | error | `fact_stop_arrival` | `TRN-Q03` reconciliation over the last 7 service days: `headways_judged` (`headway_complete AND scheduled_headway_seconds > 0`) and `bunched_count` (`bunched_flag`) match `gold.bunching_by_route_hour` (`diff = 0`). |
| `GOLD-DQ-006` | error | `fact_stop_arrival` | `TRN-Q04` reconciliation over the last 7 service days: total `headways_observed` and weighted `excess_wait_seconds` match `gold.stop_wait_comparison` (`diff = 0`). |
| `GOLD-DQ-007` | error | `fact_scheduled_trip_daily` | `TRN-Q05` reconciliation for yesterday's service date: row counts grouped by `trip_status` match `gold.scheduled_trip_status(yesterday, now(), 300)` (`diff = 0`). |
| `GOLD-DQ-008` | error | `fact_road_closure`, `fact_building_permit` | Civic and housing reconciliation: `fact_road_closure` count matches `silver.event WHERE event_type_code = 'Road Closure'`, and `fact_building_permit` row count and total `units_created_count` match `silver.building_permit` (`diff = 0`). |
| `GOLD-DQ-009` | error | `fact_stop_arrival` | Mutually exclusive arrival classification: whenever `reported_delay_seconds IS NOT NULL`, exactly one of `(early_flag, on_time_flag, late_flag)` is true. |
| `GOLD-DQ-010` | error | `fact_stop_arrival`, `dim_route_segment_distance` | Non-negative headway and distance invariants: `scheduled_headway_seconds >= 0` (when present), `straight_line_metres >= 0`, `route_path_metres >= straight_line_metres` (1 m tolerance for rounding), and `segment_actual_seconds` / `segment_scheduled_seconds` finite. |
| `GOLD-DQ-011` | warn | `fact_stop_arrival` | Upstream Silver `DQ-043` awareness: when `scheduled_trip_id IS NOT NULL`, verify share of arrivals where `silver.scheduled_stop_time.stop_asset_id <> fact_stop_arrival.stop_asset_id` remains within historical ~20% GTFS-RT `stop_sequence` offset baseline rather than silently dropping rows. |
| `GOLD-DQ-012` | warn | `fact_road_closure`, `fact_building_permit`, `fact_stop_arrival` | Upstream Silver `DQ-060` and `DQ-061` awareness: flag closures with `planned_duration_days < 0` (`event_end_ts < event_start_ts`), permits with `issue_to_completion_days IS NULL` when `completion_ts < issue_ts`, and arrivals where `arrival_date <> (actual_arrival_ts AT TIME ZONE 'America/Halifax')::date` without altering row parity. |

## Summary mapping tables

### Conformed dimensions

#### `gold.dim_date`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `calendar_date` | `date` | `silver.calendar_date.calendar_date` | Primary key; 1:1 from 2015-01-01 to 2035-12-31 |
| `calendar_year`, `quarter_number`, `month_number` | `smallint`, `integer` | `silver.calendar_date` | Direct pass-through |
| `month_short_name`, `year_month_code` | `varchar(10)`, `varchar(7)` | `silver.calendar_date.calendar_date` | `to_char(..., 'Mon')` and `to_char(..., 'YYYY-MM')` |
| `week_of_year_number`, `day_of_week_name`, `day_of_week_iso` | `integer`, `varchar(200)`, `integer` | `silver.calendar_date` | Direct week/day name; `extract(isodow FROM calendar_date)::integer` |
| `weekend_flag`, `statutory_holiday_flag`, `holiday_name`, `season_name` | `boolean`, `varchar(200)` | `silver.calendar_date` | Direct Nova Scotia holiday and meteorological season attributes |

#### `gold.dim_time_of_day`

| Gold column | Type | Source | Transformation rule |
| --- | --- | --- | --- |
| `hour_of_day` | `integer` | `generate_series(0, 23)` | Primary key; Halifax 24-hour clock hour |
| `hour_label` | `text` | Derived | `lpad(hour_of_day::text, 2, '0') || ':00'` |
| `service_period_name` | `text` | Derived | `6-8` Morning rush, `9-14` Midday, `15-17` Afternoon rush, `18-21` Evening, else Overnight |
| `peak_period_flag`, `frequent_service_window_flag` | `boolean` | Derived | Peak in `(6,7,8,15,16,17)`; frequent window `7..18` (`config/business-rules.yaml`) |

#### `gold.dim_sector`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `subsector_id`, `subsector_name` | `varchar(30)`, `varchar(200)` | `silver.subsector` | Primary key `subsector_id` (29 subsectors) |
| `sector_id`, `sector_name`, `sector_description`, `phase_number` | `varchar`, `integer` | `silver.sector` | Joined on `sector_id` (17 sectors, denormalized for star queries) |

#### `gold.dim_source`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `source_id`, `dataset_name`, `cadence_code`, `availability_code`, `licence_name`, `reliability_tier_code`, `source_status_code` | `varchar`, `varchar` | `silver.source` | Primary key `source_id`; direct provenance attributes |
| `publisher_name` | `varchar(200)` | `silver.party.party_name` | `LEFT JOIN silver.party ON party_id = publisher_party_id` |

#### `gold.dim_route`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `route_asset_id` | `bigint` | `silver.route.asset_id` | Primary key; durable Silver asset identifier |
| `source_asset_key`, `asset_status_code`, `subsector_id`, `source_id` | `varchar` | `silver.asset` | Joined on `asset_id`; `source_asset_key` holds GTFS `route_id` |
| `route_short_name`, `route_long_name`, `route_mode_code`, `valid_from_ts`, `dw_loaded_ts` | `varchar`, `timestamptz` | `silver.route` | Direct current-version attributes (`Bus`, `Ferry`) |
| `centroid_latitude`, `centroid_longitude` | `numeric(9,6)` | `silver.location` | `LEFT JOIN silver.location ON location_id = a.location_id` |

#### `gold.dim_stop`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `stop_asset_id` | `bigint` | `silver.stop.asset_id` | Primary key; durable Silver asset identifier |
| `source_asset_key`, `asset_status_code`, `subsector_id`, `source_id` | `varchar` | `silver.asset` | Joined on `asset_id`; `source_asset_key` holds GTFS `stop_id` |
| `stop_code`, `stop_name`, `stop_kind_code`, `parent_stop_asset_id`, `wheelchair_boarding_code`, `shelter_flag`, `valid_from_ts`, `dw_loaded_ts` | `varchar`, `bigint`, `boolean`, `timestamptz` | `silver.stop` | Direct current-version attributes; `stop_code` is the HRM rider-facing number |
| `centroid_latitude`, `centroid_longitude` | `numeric(9,6)` | `silver.location` | `LEFT JOIN silver.location ON location_id = a.location_id` |

#### `gold.dim_route_segment_distance`

| Gold column | Type | Silver source | Transformation rule |
| --- | --- | --- | --- |
| `route_asset_id`, `from_stop_asset_id`, `to_stop_asset_id` | `bigint` | `silver.scheduled_trip`, `silver.scheduled_stop_time`, `silver.trip`, `silver.stop_arrival` | Composite primary key from union of consecutive scheduled and observed stop pairs (`n` to `n + 1`) |
| `straight_line_metres` | `numeric` | `silver.location.location_geometry` | `round(ST_Distance(lf.location_geometry::geography, lt.location_geometry::geography)::numeric, 1)` |
| `route_path_metres` | `numeric` | `silver.location.location_geometry` | `ST_Length(ST_LineSubstring(route_geom, from_frac, to_frac)::geography)` when route is a `ST_LineString`, both stops are within 80 m, and `from_frac < to_frac`; otherwise `straight_line_metres` |

### Fact tables

#### `gold.fact_stop_arrival`

| Column group | Columns | Silver / Gold source | Transformation rule |
| --- | --- | --- | --- |
| Keys and dimensions | `arrival_event_id` (PK), `service_date`, `arrival_date`, `hour_of_day`, `trip_event_id`, `source_trip_key`, `scheduled_trip_id`, `route_asset_id`, `route_short_name`, `direction_code`, `stop_sequence_number`, `stop_asset_id`, `stop_code`, `stop_name`, `subsector_id`, `source_id` | `silver.stop_arrival`, `silver.event` (Trip and Stop Arrival), `silver.trip`, `silver.route`, `silver.stop`, `gold.planned_stop_time(service_date)` | Incremental `delete+insert` by `service_date` (1-day lookback). Scheduled fields matched on `source_trip_key` and `stop_sequence_number`; unscheduled trips retain `NULL` scheduled columns. `hour_of_day` is Halifax arrival hour (`0..23`). |
| Timestamps and delay | `actual_arrival_ts`, `actual_departure_ts`, `scheduled_arrival_ts`, `scheduled_departure_ts`, `reported_delay_seconds` | `silver.event`, `silver.stop_arrival`, `gold.planned_stop_time` | Actual arrival from Stop Arrival `event_start_ts`; planned timestamps in `America/Halifax` |
| Headway measures | `actual_headway_seconds`, `scheduled_headway_seconds`, `next_actual_headway_seconds`, `headway_complete` | Windowed over `PARTITION BY service_date, stop_asset_id, route_asset_id, direction_code` | Computed on scheduled arrivals; `headway_complete` is true when `abs(planned_rank - lag(planned_rank)) = 1` (matches `gold.stop_headway`) |
| Segment measures | `prev_stop_asset_id`, `prev_stop_name`, `segment_actual_seconds`, `segment_scheduled_seconds` | Windowed over `PARTITION BY trip_event_id ORDER BY stop_sequence_number` | Populated when `prev_stop_seq = stop_sequence_number - 1` and both scheduled endpoints are non-null |
| Business-rule flags | `on_time_flag`, `late_flag`, `early_flag`, `bunched_flag`, `bunched_then_long_gap_flag` | Derived from `reported_delay_seconds` and headways | `on_time`: `-60..300`; `late`: `> 300`; `early`: `< -60`; `bunched`: `headway_complete` and `actual < 0.25 * scheduled`; `long_gap`: `next > 1.5 * scheduled` |
| Audit | `dw_refreshed_ts` | `now()` | Timestamp written by dbt incremental run |

#### `gold.fact_scheduled_trip_daily`

| Column group | Columns | Silver / Gold source | Transformation rule |
| --- | --- | --- | --- |
| Keys and attributes | `service_date` (PK), `scheduled_trip_id` (PK), `source_trip_key`, `route_asset_id`, `route_short_name`, `direction_code`, `trip_headsign` | `gold.scheduled_trip_status(d.day, now(), 300)` | Incremental `delete+insert` across Halifax dates from first `SRC-002` `200` fetch to today (1-day lookback) |
| Schedule bounds and status | `first_departure_ts`, `last_arrival_ts`, `trip_event_id`, `trip_status`, `coverage_gap_seconds` | `gold.scheduled_trip_status` | Classifies each planned trip as `Seen`, `Cancelled`, `Not seen`, `Not covered`, or `Not yet due` using `coverage_gap_seconds = 300` |
| Audit | `dw_refreshed_ts` | `now()` | Timestamp written by dbt incremental run |

#### `gold.fact_road_closure`

| Column group | Columns | Silver source | Transformation rule |
| --- | --- | --- | --- |
| Keys and dimensions | `closure_event_id` (PK), `source_event_key`, `start_date`, `subsector_id`, `source_id` | `silver.event`, `silver.road_closure` | Filter `e.event_type_code = 'Road Closure'`; `start_date = e.event_date` |
| Closure attributes and location | `event_start_ts`, `event_end_ts`, `event_status_code`, `closure_type_code`, `closure_reason_code`, `detour_description`, `location_name`, `centroid_latitude`, `centroid_longitude` | `silver.event`, `silver.road_closure`, `silver.location` | `LEFT JOIN silver.location` on `location_id` |
| Derived measures and transit impact | `planned_duration_days`, `in_effect_flag`, `near_bus_route_count`, `near_bus_route_flag`, `dw_refreshed_ts` | `silver.event`, `silver.route`, `silver.asset`, `silver.location` | Duration rounded to 0.1 day when `event_end_ts` is set; `near_bus_route_count` counts distinct Active routes within `20.0` m in EPSG:32620 (`ST_DWithin`) |

#### `gold.fact_building_permit`

| Column group | Columns | Silver source | Transformation rule |
| --- | --- | --- | --- |
| Keys and dates | `permit_event_id` (PK), `permit_number`, `issue_date`, `issue_year`, `completion_date`, `issue_ts`, `completion_ts`, `event_status_code`, `subsector_id`, `source_id` | `silver.event`, `silver.building_permit` | Filter `e.event_type_code = 'Building Permit'`; `issue_date = e.event_date`; `completion_date` in `America/Halifax` |
| Permit attributes and counts | `permit_type_code`, `work_description`, `construction_value_amount`, `units_created_count`, `units_removed_count`, `net_units_count`, `issue_to_completion_days` | `silver.building_permit`, `silver.event` | `net_units_count = coalesce(units_created_count, 0) - coalesce(units_removed_count, 0)`; cycle time rounded to integer days when `event_end_ts >= event_start_ts` |
| Location and audit | `location_name`, `centroid_latitude`, `centroid_longitude`, `dw_refreshed_ts` | `silver.location` | `LEFT JOIN silver.location` on `location_id` |

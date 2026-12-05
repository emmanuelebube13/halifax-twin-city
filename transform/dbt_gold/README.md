# Gold Kimball star schema (dbt)

Silver-to-Gold dbt Core project that builds conformed dimensions and fact tables in the `gold` schema of `halifax_twin`. Existing read-only SQL helper functions in `database/gold/` remain untouched; `fact_stop_arrival` and `fact_scheduled_trip_daily` reuse `gold.planned_stop_time(date)` and `gold.scheduled_trip_status(date, timestamptz, integer)` so metrics reconcile identically.

## Setup

Copy `profiles.example.yml` to `profiles.yml` (git-ignored). No password is stored in `profiles.yml`; libpq reads `%APPDATA%\postgresql\pgpass.conf` automatically because `password` is empty.

`run-gold.ps1` automatically locates an existing `dbt.exe` or creates `C:\halifax-twin-data\venvs\dbt` with Python 3.12 and installs `requirements.txt`.

## Run

```powershell
cd transform\dbt_gold
.\run-gold.ps1                      # incremental run + dbt test
.\run-gold.ps1 -FullRefresh         # full rebuild of all dimensions and facts
.\run-gold.ps1 -Select fact_stop_arrival
.\run-gold.ps1 -DocsGenerate        # also generate dbt docs catalogue
```

To run on a schedule or from the repository root with logging and locking:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\gold-refresh.ps1
```

## Models

### Conformed dimensions (`models/dimensions/`)

| Model | Grain | Source |
| --- | --- | --- |
| `dim_date` | One row per calendar date (2015-2035) | `silver.calendar_date` |
| `dim_time_of_day` | One row per Halifax hour (0-23) | `generate_series(0, 23)` |
| `dim_sector` | One row per subsector | `silver.subsector`, `silver.sector` |
| `dim_source` | One row per data source | `silver.source`, `silver.party` |
| `dim_route` | One row per transit route | `silver.route`, `silver.asset`, `silver.location` |
| `dim_stop` | One row per transit stop | `silver.stop`, `silver.asset`, `silver.location` |
| `dim_route_segment_distance` | One row per `(route_asset_id, from_stop_asset_id, to_stop_asset_id)` | `silver.scheduled_stop_time`, `silver.stop_arrival`, `silver.location` |

### Facts (`models/facts/`)

| Model | Materialization | Grain |
| --- | --- | --- |
| `fact_stop_arrival` | Incremental (`delete+insert`, 2-day rolling lookback) | One observed stop arrival (`arrival_event_id`) |
| `fact_scheduled_trip_daily` | Incremental (`delete+insert`, 2-day rolling lookback) | One planned trip per service date |
| `fact_road_closure` | Table | One road or sidewalk closure (`closure_event_id`) |
| `fact_building_permit` | Table | One issued building permit (`permit_event_id`) |

## Data quality rules

Tests in `models/schema.yml` are tagged `GOLD-DQ-001` through `GOLD-DQ-012` covering primary key uniqueness and non-null checks, conformed dimension relationships, and domain code validation.

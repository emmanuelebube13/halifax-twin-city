-- =====================================================================
-- Halifax Digital Twin - Gate 2 / Card T16 SQL reconciliation
--
-- Purpose:
--   Read-only verification script that independently reconciles the
--   materialized gold.* Kimball star tables against silver.* and the
--   reference gold.*() SQL functions over the last 7 Halifax service days.
--
-- Usage:
--   psql -h localhost -p 5433 -U postgres -d halifax_twin -v ON_ERROR_STOP=1 -f database/gold/reconcile_gold.sql
-- =====================================================================

BEGIN READ ONLY;

-- ---------------------------------------------------------------------
-- 1. Row count parity: gold.fact_stop_arrival vs gold.observed_stop_arrival(day)
-- ---------------------------------------------------------------------
WITH bounds AS (
    SELECT ((now() AT TIME ZONE 'America/Halifax')::date - 7) AS from_day,
           ((now() AT TIME ZONE 'America/Halifax')::date - 1) AS to_day
),
fact_counts AS (
    SELECT f.service_date,
           count(*)::bigint AS gold_count
      FROM gold.fact_stop_arrival f, bounds b
     WHERE f.service_date BETWEEN b.from_day AND b.to_day
     GROUP BY f.service_date
),
ref_counts AS (
    SELECT d.day::date AS service_date,
           count(o.trip_event_id)::bigint AS ref_count
      FROM bounds b
     CROSS JOIN LATERAL generate_series(b.from_day, b.to_day, interval '1 day') AS d(day)
     CROSS JOIN LATERAL gold.observed_stop_arrival(d.day::date) AS o
     GROUP BY d.day::date
)
SELECT coalesce(fc.service_date, rc.service_date) AS service_date,
       coalesce(fc.gold_count, 0) AS gold_count,
       coalesce(rc.ref_count, 0)  AS ref_count,
       coalesce(fc.gold_count, 0) - coalesce(rc.ref_count, 0) AS diff
  FROM fact_counts fc
  FULL OUTER JOIN ref_counts rc USING (service_date)
 ORDER BY service_date;

-- ---------------------------------------------------------------------
-- 2. TRN-Q02 reconciliation: 7-day arrival_count and late_count
-- ---------------------------------------------------------------------
WITH bounds AS (
    SELECT ((now() AT TIME ZONE 'America/Halifax')::date - 7) AS from_day,
           ((now() AT TIME ZONE 'America/Halifax')::date - 1) AS to_day
),
fact_q02 AS (
    SELECT count(*)::bigint AS gold_arrival_count,
           count(*) FILTER (WHERE f.late_flag)::bigint AS gold_late_count
      FROM gold.fact_stop_arrival f, bounds b
     WHERE f.service_date BETWEEN b.from_day AND b.to_day
       AND f.reported_delay_seconds IS NOT NULL
),
ref_q02 AS (
    SELECT coalesce(sum(r.arrival_count), 0)::bigint AS ref_arrival_count,
           coalesce(sum(r.late_count), 0)::bigint    AS ref_late_count
      FROM bounds b
     CROSS JOIN LATERAL gold.route_lateness_by_hour(b.from_day, b.to_day, -60, 300) AS r
)
SELECT gold_arrival_count,
       ref_arrival_count,
       gold_arrival_count - ref_arrival_count AS arrival_diff,
       gold_late_count,
       ref_late_count,
       gold_late_count - ref_late_count AS late_diff
  FROM fact_q02, ref_q02;

-- ---------------------------------------------------------------------
-- 3. TRN-Q03 reconciliation: 7-day headways_judged and bunched_count
-- ---------------------------------------------------------------------
WITH bounds AS (
    SELECT ((now() AT TIME ZONE 'America/Halifax')::date - 7) AS from_day,
           ((now() AT TIME ZONE 'America/Halifax')::date - 1) AS to_day
),
fact_q03 AS (
    SELECT count(*)::bigint AS gold_headways_judged,
           count(*) FILTER (WHERE f.bunched_flag)::bigint AS gold_bunched_count
      FROM gold.fact_stop_arrival f, bounds b
     WHERE f.service_date BETWEEN b.from_day AND b.to_day
       AND f.headway_complete
       AND f.scheduled_headway_seconds > 0
),
ref_q03 AS (
    SELECT coalesce(sum(r.headways_judged), 0)::bigint AS ref_headways_judged,
           coalesce(sum(r.bunched_count), 0)::bigint   AS ref_bunched_count
      FROM bounds b
     CROSS JOIN LATERAL gold.bunching_by_route_hour(b.from_day, b.to_day, 0.25, 1.5) AS r
)
SELECT gold_headways_judged,
       ref_headways_judged,
       gold_headways_judged - ref_headways_judged AS headways_judged_diff,
       gold_bunched_count,
       ref_bunched_count,
       gold_bunched_count - ref_bunched_count AS bunched_diff
  FROM fact_q03, ref_q03;

-- ---------------------------------------------------------------------
-- 4. TRN-Q04 reconciliation: 7-day headways_observed and weighted excess_wait_seconds
-- ---------------------------------------------------------------------
WITH bounds AS (
    SELECT ((now() AT TIME ZONE 'America/Halifax')::date - 7) AS from_day,
           ((now() AT TIME ZONE 'America/Halifax')::date - 1) AS to_day
),
fact_per_stop AS (
    SELECT f.stop_asset_id,
           f.route_asset_id,
           f.direction_code,
           count(*)::bigint AS headways_observed,
           round(sum(f.actual_headway_seconds ^ 2) / (2 * sum(f.actual_headway_seconds))
                 - sum(f.scheduled_headway_seconds ^ 2) / (2 * sum(f.scheduled_headway_seconds)), 1) AS excess_wait_seconds
      FROM gold.fact_stop_arrival f, bounds b
     WHERE f.service_date BETWEEN b.from_day AND b.to_day
       AND f.headway_complete
       AND f.scheduled_headway_seconds > 0
       AND f.actual_headway_seconds > 0
     GROUP BY f.stop_asset_id, f.route_asset_id, f.direction_code
),
fact_q04 AS (
    SELECT coalesce(sum(headways_observed), 0)::bigint AS gold_headways_observed,
           coalesce(round((sum(excess_wait_seconds * headways_observed) / nullif(sum(headways_observed), 0))::numeric, 4), 0)
               AS gold_weighted_excess_wait_seconds
      FROM fact_per_stop
),
ref_q04 AS (
    SELECT coalesce(sum(r.headways_observed), 0)::bigint AS ref_headways_observed,
           coalesce(round((sum(r.excess_wait_seconds * r.headways_observed) / nullif(sum(r.headways_observed), 0))::numeric, 4), 0)
               AS ref_weighted_excess_wait_seconds
      FROM bounds b
     CROSS JOIN LATERAL gold.stop_wait_comparison(b.from_day, b.to_day) AS r
)
SELECT gold_headways_observed,
       ref_headways_observed,
       gold_headways_observed - ref_headways_observed AS headways_observed_diff,
       gold_weighted_excess_wait_seconds,
       ref_weighted_excess_wait_seconds,
       gold_weighted_excess_wait_seconds - ref_weighted_excess_wait_seconds AS weighted_excess_wait_diff
  FROM fact_q04, ref_q04;

-- ---------------------------------------------------------------------
-- 5. TRN-Q05 reconciliation: yesterday's status counts
-- ---------------------------------------------------------------------
WITH yesterday AS (
    SELECT ((now() AT TIME ZONE 'America/Halifax')::date - 1) AS day
),
fact_q05 AS (
    SELECT f.trip_status,
           count(*)::bigint AS gold_count
      FROM gold.fact_scheduled_trip_daily f, yesterday y
     WHERE f.service_date = y.day
       AND f.coverage_gap_seconds = 300
     GROUP BY f.trip_status
),
ref_q05 AS (
    SELECT r.trip_status,
           count(*)::bigint AS ref_count
      FROM yesterday y
     CROSS JOIN LATERAL gold.scheduled_trip_status(y.day, now(), 300) AS r
     GROUP BY r.trip_status
)
SELECT coalesce(f.trip_status, r.trip_status) AS trip_status,
       coalesce(f.gold_count, 0) AS gold_count,
       coalesce(r.ref_count, 0)  AS ref_count,
       coalesce(f.gold_count, 0) - coalesce(r.ref_count, 0) AS diff
  FROM fact_q05 f
  FULL OUTER JOIN ref_q05 r USING (trip_status)
 ORDER BY trip_status;

-- ---------------------------------------------------------------------
-- 6. Civic and housing reconciliation: road closures and building permits
-- ---------------------------------------------------------------------
WITH closure_cmp AS (
    SELECT (SELECT count(*)::bigint FROM gold.fact_road_closure) AS gold_count,
           (SELECT count(*)::bigint FROM silver.event WHERE event_type_code = 'Road Closure') AS silver_count
),
permit_cmp AS (
    SELECT (SELECT count(*)::bigint FROM gold.fact_building_permit) AS gold_count,
           (SELECT count(*)::bigint FROM silver.building_permit) AS silver_count,
           (SELECT coalesce(sum(units_created_count), 0)::bigint FROM gold.fact_building_permit) AS gold_units_created,
           (SELECT coalesce(sum(units_created_count), 0)::bigint FROM silver.building_permit) AS silver_units_created
)
SELECT 'road_closure_count' AS check_name,
       gold_count AS gold_value,
       silver_count AS silver_value,
       gold_count - silver_count AS diff
  FROM closure_cmp
UNION ALL
SELECT 'building_permit_count',
       gold_count,
       silver_count,
       gold_count - silver_count
  FROM permit_cmp
UNION ALL
SELECT 'building_permit_units_created',
       gold_units_created,
       silver_units_created,
       gold_units_created - silver_units_created
  FROM permit_cmp;

-- ---------------------------------------------------------------------
-- Gate 2 assertion: fail transaction if any reconciliation diff <> 0
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_from date := (now() AT TIME ZONE 'America/Halifax')::date - 7;
    v_to   date := (now() AT TIME ZONE 'America/Halifax')::date - 1;
    v_yest date := (now() AT TIME ZONE 'America/Halifax')::date - 1;
    v_diff numeric;
BEGIN
    -- Check 1: row count parity per service_date
    SELECT coalesce(sum(abs(coalesce(fc.c, 0) - coalesce(rc.c, 0))), 0)
      INTO v_diff
      FROM (
          SELECT service_date, count(*) AS c
            FROM gold.fact_stop_arrival
           WHERE service_date BETWEEN v_from AND v_to
           GROUP BY service_date
      ) fc
      FULL OUTER JOIN (
          SELECT d.day::date AS service_date, count(o.trip_event_id) AS c
            FROM generate_series(v_from, v_to, interval '1 day') AS d(day)
           CROSS JOIN LATERAL gold.observed_stop_arrival(d.day::date) AS o
           GROUP BY d.day::date
      ) rc USING (service_date);
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 1 - fact_stop_arrival row count parity]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 1 - fact_stop_arrival row count parity]: diff = 0';

    -- Check 2: TRN-Q02
    SELECT abs(fg.arr - rf.arr) + abs(fg.late - rf.late)
      INTO v_diff
      FROM (
          SELECT count(*) AS arr, count(*) FILTER (WHERE late_flag) AS late
            FROM gold.fact_stop_arrival
           WHERE service_date BETWEEN v_from AND v_to
             AND reported_delay_seconds IS NOT NULL
      ) fg,
      (
          SELECT coalesce(sum(arrival_count), 0) AS arr, coalesce(sum(late_count), 0) AS late
            FROM gold.route_lateness_by_hour(v_from, v_to, -60, 300)
      ) rf;
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 2 - TRN-Q02 lateness]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 2 - TRN-Q02 lateness]: diff = 0';

    -- Check 3: TRN-Q03
    SELECT abs(fg.judged - rf.judged) + abs(fg.bunched - rf.bunched)
      INTO v_diff
      FROM (
          SELECT count(*) AS judged, count(*) FILTER (WHERE bunched_flag) AS bunched
            FROM gold.fact_stop_arrival
           WHERE service_date BETWEEN v_from AND v_to
             AND headway_complete AND scheduled_headway_seconds > 0
      ) fg,
      (
          SELECT coalesce(sum(headways_judged), 0) AS judged, coalesce(sum(bunched_count), 0) AS bunched
            FROM gold.bunching_by_route_hour(v_from, v_to, 0.25, 1.5)
      ) rf;
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 3 - TRN-Q03 bunching]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 3 - TRN-Q03 bunching]: diff = 0';

    -- Check 4: TRN-Q04
    WITH fact_per_stop AS (
        SELECT count(*) AS headways_observed,
               round(sum(actual_headway_seconds ^ 2) / (2 * sum(actual_headway_seconds))
                     - sum(scheduled_headway_seconds ^ 2) / (2 * sum(scheduled_headway_seconds)), 1) AS excess_wait_seconds
          FROM gold.fact_stop_arrival
         WHERE service_date BETWEEN v_from AND v_to
           AND headway_complete
           AND scheduled_headway_seconds > 0
           AND actual_headway_seconds > 0
         GROUP BY stop_asset_id, route_asset_id, direction_code
    )
    SELECT abs(fg.obs - rf.obs) + abs(fg.ewt - rf.ewt)
      INTO v_diff
      FROM (
          SELECT coalesce(sum(headways_observed), 0) AS obs,
                 coalesce(round((sum(excess_wait_seconds * headways_observed) / nullif(sum(headways_observed), 0))::numeric, 4), 0) AS ewt
            FROM fact_per_stop
      ) fg,
      (
          SELECT coalesce(sum(headways_observed), 0) AS obs,
                 coalesce(round((sum(excess_wait_seconds * headways_observed) / nullif(sum(headways_observed), 0))::numeric, 4), 0) AS ewt
            FROM gold.stop_wait_comparison(v_from, v_to)
      ) rf;
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 4 - TRN-Q04 stop wait]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 4 - TRN-Q04 stop wait]: diff = 0';

    -- Check 5: TRN-Q05
    SELECT coalesce(sum(abs(coalesce(f.c, 0) - coalesce(r.c, 0))), 0)
      INTO v_diff
      FROM (
          SELECT trip_status, count(*) AS c
            FROM gold.fact_scheduled_trip_daily
           WHERE service_date = v_yest AND coverage_gap_seconds = 300
           GROUP BY trip_status
      ) f
      FULL OUTER JOIN (
          SELECT trip_status, count(*) AS c
            FROM gold.scheduled_trip_status(v_yest, now(), 300)
           GROUP BY trip_status
      ) r USING (trip_status);
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 5 - TRN-Q05 trip status]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 5 - TRN-Q05 trip status]: diff = 0';

    -- Check 6: Civic and housing
    SELECT abs((SELECT count(*) FROM gold.fact_road_closure)
               - (SELECT count(*) FROM silver.event WHERE event_type_code = 'Road Closure'))
         + abs((SELECT count(*) FROM gold.fact_building_permit)
               - (SELECT count(*) FROM silver.building_permit))
         + abs((SELECT coalesce(sum(units_created_count), 0) FROM gold.fact_building_permit)
               - (SELECT coalesce(sum(units_created_count), 0) FROM silver.building_permit))
      INTO v_diff;
    IF v_diff <> 0 THEN
        RAISE EXCEPTION 'Gate 2 FAIL [Check 6 - civic & housing]: total abs diff = %', v_diff;
    END IF;
    RAISE NOTICE 'Gate 2 PASS [Check 6 - civic & housing]: diff = 0';
END
$$;

ROLLBACK;

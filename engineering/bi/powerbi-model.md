# Learning Power BI on the Halifax Gold star

27 Nov 2026. A hands-on guide for the architect: you build the Power BI semantic model over the `gold.*` tables from Card T16 yourself, one concept at a time. Each step explains the idea, says what to do in Power BI Desktop, and ends with a check you can run to prove it worked.

Starting point: the 11 Gold tables are imported (Import storage mode), some columns are deleted, and Power BI has auto-detected relationships. Section 1 reads that model back to you.

Companion file: `measures.dax` (all the DAX measures, used in step 6).

Maps to: Microsoft PL-300 (Power BI Data Analyst), sections "Model the data" and "Create model calculations by using DAX".

---

## 1. Where the model is now (from the screenshot of 27 Nov 2026)

### What is right

- All 11 tables are in: 7 `dim_*` and 4 `fact_*`.
- Most fact-to-dimension lines are one-to-many (`1` on the dimension, `*` on the fact), which is what a star needs.
- `dim_time_of_day`, `dim_sector`, `dim_source` and `dim_route_segment_distance` still have all their columns.

### What needs fixing

| Problem | What you can see | Why it matters | Fixed in |
| --- | --- | --- | --- |
| `dim_date` has no relationships | No line touches `gold dim_date` | Auto-detect only links columns with the same name. `calendar_date` never matches `service_date`, `start_date` or `issue_date`, so no date slicer filters any fact | Step 3 |
| Dimensions are linked to each other | Lines from `dim_stop` and `dim_route` to `dim_sector` and `dim_source`, and from `dim_route_segment_distance` to `dim_route` | They create two roads from a dimension to the same fact. Power BI then has to switch some relationships off (the dotted lines) and may pick a road you did not mean | Step 3 |
| Dotted lines into `fact_stop_arrival` | Dotted lines from `dim_stop` and `dim_sector` | Dotted means inactive. One is correct (the previous stop); the others went inactive because of the ambiguity above | Step 3 |
| Table names start with `gold ` | `gold dim_stop`, `gold fact_stop_arrival` | Every DAX formula would need `'gold fact_stop_arrival'` in quotes | Step 2 |
| `dim_route_segment_distance` is joined on one of its three key columns | `route_asset_id` from segment to route | A segment is identified by route + from stop + to stop; joining on route alone is the wrong grain | Step 4 |

### Columns you deleted (as far as the screenshot shows)

Model view lists columns alphabetically, so a gap in the alphabet shows a deleted column. The lists scroll, so columns above or below the visible part cannot be read.

| Table | Deleted (visible gap) | Effect |
| --- | --- | --- |
| `dim_date` | `holiday_name`, `statutory_holiday_flag` | Fine. You cannot split by holiday, but no measure needs them. |
| `fact_scheduled_trip_daily` | `dw_refreshed_ts`, `route_short_name`, `source_trip_key` (probably `coverage_gap_seconds` too) | Fine, and a good instinct: `route_short_name` repeats `dim_route`, so slicing by `dim_route[route_short_name]` is the star way. |
| `fact_stop_arrival` | `dw_refreshed_ts` | The `Data as of` measure now uses the two tables that kept it (see step 6). |

Deleting columns you will not use is good practice in Import mode: every column costs memory and refresh time. The rule is to keep every key (anything ending `_id`, `_date`, `hour_of_day`) and every column a measure reads. The measures need these, so do not delete them:

| Table | Columns `measures.dax` reads |
| --- | --- |
| `fact_stop_arrival` | `reported_delay_seconds`, `on_time_flag`, `late_flag`, `early_flag`, `headway_complete`, `actual_headway_seconds`, `scheduled_headway_seconds`, `bunched_flag`, `bunched_then_long_gap_flag`, `segment_actual_seconds`, `segment_scheduled_seconds`, `stop_asset_id`, `prev_stop_asset_id`, `route_asset_id`, `direction_code`, `service_date`, `arrival_date` |
| `fact_scheduled_trip_daily` | `trip_status` |
| `fact_road_closure` | `in_effect_flag`, `near_bus_route_flag`, `planned_duration_days`, `event_start_ts`, `dw_refreshed_ts` |
| `fact_building_permit` | `units_created_count`, `units_removed_count`, `net_units_count`, `construction_value_amount`, `issue_to_completion_days`, `completion_date`, `dw_refreshed_ts` |
| `dim_route_segment_distance` | `route_path_metres` |

If you removed one of these, put it back: Transform data, select the table, and in Applied steps delete or edit the "Removed columns" step.

Check: in the Data pane, open each fact and tick off the columns above.

---

## 2. Rename the tables

**Concept: the model is an interface.** Table and column names are what report builders and DAX see. Short, consistent names make formulas readable: `fact_stop_arrival[late_flag]` rather than `'gold fact_stop_arrival'[late_flag]`.

Do: in Model view or the Data pane, double-click each table name and delete `gold ` (the word and the space). Renaming in the model does not touch the database; Power Query keeps reading `gold.fact_stop_arrival`.

Check: all 11 tables start with `dim_` or `fact_`.

---

## 3. Relationships: build a clean star

**Concepts.**

- **Star schema.** Facts are events you count or sum (an arrival, a permit). Dimensions describe them (which route, which day). Each dimension joins to the fact by one key. Filters flow from the dimension (the `1` side) to the fact (the `*` side), following the arrowhead on the line.
- **Cardinality.** Many-to-one (`*:1`): many arrivals per route, one row per route in `dim_route`. The `1` side's column must be unique, which the Gold tests (`GOLD-DQ-001`) already guarantee.
- **Cross-filter direction.** Single (one arrow) is the default and the safe choice. Both directions lets a fact filter a dimension, which brings ambiguity and slow visuals. Avoid it while learning.
- **Ambiguity.** If there are two routes from `dim_sector` to `fact_stop_arrival` (directly, and through `dim_stop`), Power BI keeps one active and makes the other dotted. Your filter may take the road you did not expect. The cure is a strict star: dimensions never join to dimensions.
- **Active and inactive.** Only one active relationship may exist between two tables. Extra ones (a second date on the same fact) stay inactive, and a measure turns one on with `USERELATIONSHIP`. This is called a role-playing dimension: `dim_date` plays "service day" and "arrival day".

### 3a. Delete the wrong relationships

Home > Manage relationships. Delete every row where both tables are dimensions:

- `dim_stop` to `dim_sector`
- `dim_stop` to `dim_source`
- `dim_route` to `dim_sector`
- `dim_route` to `dim_source`
- `dim_route_segment_distance` to `dim_route` (step 4 gives it the right key)

### 3b. Create the star

New relationship for each row below. From = fact column (many side), To = dimension column (one side), cardinality Many to one, cross-filter direction Single. Leave rows that already exist and are correct; tick or untick "Make this relationship active" to match the Active column.

| # | From (fact, many) | To (dimension, one) | Active |
| --- | --- | --- | --- |
| 1 | `fact_stop_arrival[service_date]` | `dim_date[calendar_date]` | Yes |
| 2 | `fact_stop_arrival[arrival_date]` | `dim_date[calendar_date]` | No |
| 3 | `fact_stop_arrival[hour_of_day]` | `dim_time_of_day[hour_of_day]` | Yes |
| 4 | `fact_stop_arrival[route_asset_id]` | `dim_route[route_asset_id]` | Yes |
| 5 | `fact_stop_arrival[stop_asset_id]` | `dim_stop[stop_asset_id]` | Yes |
| 6 | `fact_stop_arrival[prev_stop_asset_id]` | `dim_stop[stop_asset_id]` | No |
| 7 | `fact_stop_arrival[subsector_id]` | `dim_sector[subsector_id]` | Yes |
| 8 | `fact_stop_arrival[source_id]` | `dim_source[source_id]` | Yes |
| 9 | `fact_scheduled_trip_daily[service_date]` | `dim_date[calendar_date]` | Yes |
| 10 | `fact_scheduled_trip_daily[route_asset_id]` | `dim_route[route_asset_id]` | Yes |
| 11 | `fact_road_closure[start_date]` | `dim_date[calendar_date]` | Yes |
| 12 | `fact_road_closure[subsector_id]` | `dim_sector[subsector_id]` | Yes |
| 13 | `fact_road_closure[source_id]` | `dim_source[source_id]` | Yes |
| 14 | `fact_building_permit[issue_date]` | `dim_date[calendar_date]` | Yes |
| 15 | `fact_building_permit[completion_date]` | `dim_date[calendar_date]` | No |
| 16 | `fact_building_permit[subsector_id]` | `dim_sector[subsector_id]` | Yes |
| 17 | `fact_building_permit[source_id]` | `dim_source[source_id]` | Yes |

Row 18, the segment, comes in step 4.

If Power BI refuses a date relationship with a type mismatch, one side is Date/Time and the other Date. Fix it in Transform data by setting both to Date (step 5).

Not related, on purpose:

- `fact_scheduled_trip_daily` has no sector, source or hour key in Gold, so those slicers will not filter trip status visuals. Expected; it is in the bus matrix in `engineering/model/sttm-gold.md`.
- `fact_road_closure` to `dim_route`: closure-to-route impact is spatial (20 m) and already summarised in `near_bus_route_flag`.

Check: in Model view, `dim_date` now has five lines (three solid, two dotted). No line joins two `dim_` tables. The only dotted lines are rows 2, 6 and 15.

Exercise: put `dim_date[calendar_year]` in a slicer and `fact_building_permit` row count in a card. Change the year. Before step 3 the card ignored the slicer; now it follows it.

---

## 4. A three-column key: the segment table

**Concept: Power BI relationships use one column on each side.** When a table's key is several columns, you build a single combined key (a surrogate key) in Power Query on both tables.

Do: Home > Transform data.

In `dim_route_segment_distance`: Add column > Custom column, name `segment_key`:

```m
Text.From([route_asset_id]) & "|" & Text.From([from_stop_asset_id]) & "|" & Text.From([to_stop_asset_id])
```

In `fact_stop_arrival`: Add column > Custom column, name `segment_key`:

```m
if [prev_stop_asset_id] = null then null
else Text.From([route_asset_id]) & "|" & Text.From([prev_stop_asset_id]) & "|" & Text.From([stop_asset_id])
```

Set both new columns to type Text. Close & apply. Then add relationship 18:

| # | From (fact, many) | To (dimension, one) | Active |
| --- | --- | --- | --- |
| 18 | `fact_stop_arrival[segment_key]` | `dim_route_segment_distance[segment_key]` | Yes |

Check: a table visual with `dim_route_segment_distance[route_path_metres]` and the fact row count shows counts next to distances, not one total repeated on every row (a repeated total means the relationship is missing).

---

## 5. Data types, times and sort order

**Concept: Power Query shapes data before it lands; the model only describes it.** Types, time zones and new columns belong in Power Query. Formatting and sorting belong in the model.

### 5a. Types

In Transform data, check the type icon on each column header:

- Every `*_date` and `calendar_date`: Date (calendar icon), not Date/Time. Relationships only match equal types.
- Every `*_asset_id` and `hour_of_day`: Whole number.
- `*_flag` and `headway_complete`: True/False.

### 5b. Halifax time

`bi_reader` sets the session time zone to `America/Halifax`, so `timestamptz` columns arrive as Date/Time/Timezone with a -03:00 or -04:00 offset. Power BI would convert those to UTC on load. Select the `*_ts` columns you kept, then Transform > Date/Time/Timezone > Remove timezone and set the type to Date/Time. The clock time stays Halifax time.

### 5c. Sort a text column by a number

`month_short_name` sorts Apr, Aug, Dec unless told otherwise. In `dim_time_of_day`, add a custom column `service_period_sort` (Whole number):

```m
if [service_period_name] = "Morning rush" then 1
else if [service_period_name] = "Midday" then 2
else if [service_period_name] = "Afternoon rush" then 3
else if [service_period_name] = "Evening" then 4
else 5
```

Close & apply. Then in the Data pane select the column > Column tools > Sort by column:

| Table | Column | Sort by |
| --- | --- | --- |
| `dim_date` | `month_short_name` | `month_number` |
| `dim_date` | `day_of_week_name` | `day_of_week_iso` |
| `dim_time_of_day` | `hour_label` | `hour_of_day` |
| `dim_time_of_day` | `service_period_name` | `service_period_sort` |

### 5d. Mark the date table

Select `dim_date` > Table tools > Mark as date table > `calendar_date`. This switches off Power BI's hidden auto date tables and lets time-intelligence functions such as `SAMEPERIODLASTYEAR` work.

Check: a bar chart of `dim_time_of_day[service_period_name]` runs Morning rush, Midday, Afternoon rush, Evening, Overnight.

---

## 6. Measures: where the business rules live

**Concepts.**

- **Calculated column or measure.** A calculated column is computed once per row at refresh and stored. A measure is computed at query time for whatever the visual is filtering on. Percentages and averages must be measures: the on-time share of route 1 in March is not the average of each row's share.
- **Filter context.** Every cell in a visual runs the measure with the filters for that cell (route = 1, month = Mar). `CALCULATE` changes the filter context: `CALCULATE(COUNTROWS(fact_stop_arrival), fact_stop_arrival[late_flag] = TRUE())` adds "late only" on top of what the visual already filters.
- **Context transition.** Calling a measure inside an iterator (`ADDCOLUMNS`, `SUMX`) turns the current row into a filter. `Excess wait (s)` uses this to compute wait per stop, route and direction, then weight them, the same way `database/gold/reconcile_gold.sql` does.
- **`DIVIDE`** instead of `/`: returns blank, not an error, when the denominator is zero.
- **A measure table.** Keeping measures in one empty table keeps them off the fact tables and easy to find.

Do:

1. Home > Enter data > name the table `_Measures`, one column `x`, no rows > Load.
2. Open DAX query view (left rail). Paste all of `measures.dax`. Above the `DEFINE` line click "Update model: Add new measures". Then Run: the result is one row per route for the last 7 service days.
3. Hide `_Measures[x]`. With only measures visible, the table moves to the top of the Data pane.
4. Set formats in Measure tools: `%` measures Percentage, 1 decimal; `(min)`, `(s)`, `(days)`, `(km/h)` Decimal, 1 decimal; `Construction value` Currency, 0 decimals; counts Whole number with thousands separator.
5. Put measures into display folders (Properties pane) matching the comment headers in the file: Transit punctuality, Bunching, Rider wait, Trips run, Segment speed, Road closures, Housing supply, Provenance.

The measures, by question:

| Folder | Questions | Main measures |
| --- | --- | --- |
| Transit punctuality | TRN-Q02 | `On time %`, `Late %`, `Early %`, `Average delay (min)` |
| Bunching | TRN-Q03 | `Bunched %`, `Bunched then gap %` |
| Rider wait | TRN-Q04 | `Excess wait (min)`, `Expected wait recorded (s)`, `Expected wait planned (s)` |
| Trips run | TRN-Q05 | `Trips planned`, `Trips not run`, `Trips not run %` |
| Segment speed | TRN-Q11 | `Median segment speed (km/h)`, `Average speed (km/h)`, `Slow days %` |
| Road closures | PWK-Q13, PWK-Q16, TRN-Q09, TRN-Q25 | `Closures in effect`, `Closures near bus routes %`, `Median closure length (days)` |
| Housing supply | HRE-Q08, HRE-Q29, HRE-Q30 | `Net new units`, `Permits completed`, `Median days to completion`, `Net new units change %` |
| Provenance | All | `Data as of`, `Transit data through`, `Licence attribution` |

Exercises:

1. Matrix with `dim_time_of_day[service_period_name]` on rows and `On time %` and `Arrivals judged` as values. Which period is worst? Then add `dim_date[weekend_flag]` to columns.
2. Card with `Arrivals recorded`, then a second card with `Arrivals by arrival date`. Filter one day. They differ by the trips that ran past midnight: that is the inactive relationship at work.
3. Write your own measure in DAX query view: `Late arrivals peak` = late arrivals where `dim_time_of_day[peak_period_flag]` is true. Hint: `CALCULATE([Late arrivals], dim_time_of_day[peak_period_flag] = TRUE())`.

---

## 7. Prove the numbers: reconcile with PostgreSQL

**Concept: a model is only trusted once its numbers match an independent source.** This is the Gate 2 habit from Card T16.

Filter `dim_date[calendar_date]` to the same 7 service days in Power BI and in SQL, and compare:

| Power BI measure | PostgreSQL |
| --- | --- |
| `Arrivals judged`, `Late arrivals` | totals of `gold.route_lateness_by_hour` |
| `Headways judged`, `Bunched arrivals` | totals of `gold.bunching_by_route_hour` |
| `Headways observed`, `Excess wait (s)` | `gold.stop_wait_comparison(from, to)`, weighted by `headways_observed` |
| Trip status counts, yesterday | `gold.scheduled_trip_status(yesterday, now(), 300)` grouped by `trip_status` |
| `Permits issued`, `Units created` | `select count(*), sum(units_created_count) from gold.fact_building_permit` |

Expected: equal. `Excess wait (s)` may differ by under 0.05 s because the SQL function rounds each group to 0.1 s before weighting.

---

## 8. Tidy the model for report builders

**Concept: hide the plumbing.** Report builders should slice by dimension columns and use measures, not drag a raw "Sum of reported_delay_seconds".

- Hide every key on the fact tables: `*_asset_id`, `service_date`, `arrival_date`, `hour_of_day`, `subsector_id`, `source_id`, `segment_key`, `start_date`, `issue_date`, `completion_date`, and `dw_refreshed_ts`.
- Hide the raw numbers the measures already cover: `reported_delay_seconds`, `*_headway_seconds`, `segment_*_seconds`, `units_*`, `net_units_count`, `construction_value_amount`, `issue_to_completion_days`, `planned_duration_days`.
- Hide `dim_route_segment_distance[segment_key]` and `dim_time_of_day[service_period_sort]`.
- Set Summarization to "Don't summarize" on visible numbers that are labels: `stop_code`, `calendar_year`, `phase_number`, `week_of_year_number`.
- Data category Latitude and Longitude on the `centroid_*` columns so map visuals place points.

Check: in Report view, the Data pane shows dimension attributes and `_Measures`, and no sigma (sum) icon on a fact column.

---

## 9. House rules for every report page

- Source, as-of time and reliability tier visible on every page (definition of done in `AGENTS.md`): a footer with `Data as of`, `Transit data through`, `Licence attribution`, and a card on `dim_source[reliability_tier_code]`.
- Sentence case, no emoji, Halifax 24-hour time, dates as 27 Nov 2026 (format string `d mmm yyyy`), labels of at most three words.

## 10. Things to know

- `fact_road_closure[in_effect_flag]` is set when dbt last ran, not when the report is opened. Run `scripts\gold-refresh.ps1`, then Refresh in Power BI.
- Import mode reloads every table in full on each refresh. At current volumes that is quick. Incremental refresh needs a Pro or PPU workspace to publish, which costs money, so stop and ask before going that way (`AGENTS.md` rule 15).
- Connect as `halifax_bi` (read-only, `gold` only, 30 s statement timeout), never as `postgres`.

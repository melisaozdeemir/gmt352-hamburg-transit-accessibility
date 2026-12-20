-- Sample queries for the zone-based district table (run after 05_split_districts_into_zones.sql
-- and 04_generate_artificial_data.sql).
-- A "zone" is a piece of a Stadtteil cut by a 1 km grid; stadtteil_name links a zone to its Stadtteil.

-- ------------------------------------------------------------------
-- Q1: SDG 11.2.1 proxy. Share of area within reach of a stop, per zone, then rolled up per Stadtteil.
--     500 m for low-capacity stops (bus), 1,000 m for high-capacity stops (U-Bahn, S-Bahn, ferry).
--     For step-free coverage only, add "AND wheelchair_boarding = 1" to the tmp_stop_buf query.
-- ------------------------------------------------------------------
DROP TABLE IF EXISTS tmp_zone_utm, tmp_stop_buf, tmp_zone_cov;

CREATE TEMP TABLE tmp_zone_utm AS
SELECT district_id, stadtteil_name, cell_x, cell_y, ST_Transform(geom, 25832) AS geom
FROM district;
CREATE INDEX ON tmp_zone_utm USING GIST (geom);

CREATE TEMP TABLE tmp_stop_buf AS
SELECT ST_Buffer(ST_Transform(geom, 25832),
                 CASE WHEN stop_type IN ('UBAHN','SBAHN','FERRY') THEN 1000 ELSE 500 END) AS geom
FROM stop
WHERE geom && (SELECT ST_Expand(ST_Extent(geom), 0.02) FROM district);
CREATE INDEX ON tmp_stop_buf USING GIST (geom);
ANALYZE tmp_zone_utm;
ANALYZE tmp_stop_buf;

CREATE TEMP TABLE tmp_zone_cov AS
SELECT z.district_id, z.stadtteil_name, z.cell_x, z.cell_y,
       ST_Area(z.geom) AS zone_m2,
       COALESCE(ST_Area(ST_Intersection(z.geom, ST_UnaryUnion(ST_Collect(b.geom)))), 0) AS covered_m2
FROM tmp_zone_utm z
LEFT JOIN tmp_stop_buf b ON ST_Intersects(z.geom, b.geom)
GROUP BY z.district_id, z.stadtteil_name, z.cell_x, z.cell_y, z.geom;

-- Q1a: coverage per Stadtteil (area-weighted over its zones)
SELECT stadtteil_name AS name,
       COUNT(*) AS zones,
       ROUND((100 * LEAST(SUM(covered_m2) / NULLIF(SUM(zone_m2), 0), 1))::numeric, 1) AS pct_area_covered
FROM tmp_zone_cov
GROUP BY stadtteil_name
ORDER BY pct_area_covered, name;

-- Q1b: the 10 least covered zones of at least 0.5 km2 (hotspots inside the Stadtteile)
SELECT stadtteil_name AS name, cell_x, cell_y,
       ROUND((zone_m2 / 1000000.0)::numeric, 2) AS zone_km2,
       ROUND((100 * LEAST(covered_m2 / NULLIF(zone_m2, 0), 1))::numeric, 1) AS pct_area_covered
FROM tmp_zone_cov
WHERE zone_m2 >= 500000
ORDER BY pct_area_covered, zone_m2 DESC
LIMIT 10;

-- ------------------------------------------------------------------
-- Q2: Top 10 stops by average delay (at least 2 records)
-- ------------------------------------------------------------------
SELECT s.name, ROUND(AVG(dr.delay_min), 2) AS avg_delay, COUNT(*) AS n
FROM delay_record dr JOIN stop s USING (stop_id)
GROUP BY s.stop_id, s.name
HAVING COUNT(*) >= 2
ORDER BY avg_delay DESC
LIMIT 10;

-- ------------------------------------------------------------------
-- Q3: Stops per Stadtteil by confirmed step-free access; unknown status counted separately
-- ------------------------------------------------------------------
SELECT d.stadtteil_name AS name,
       COUNT(*) FILTER (WHERE s.wheelchair_boarding = 1) AS step_free_confirmed,
       COUNT(*) FILTER (WHERE s.wheelchair_boarding = 2) AS not_accessible,
       COUNT(*) FILTER (WHERE s.wheelchair_boarding = 0) AS unknown_status,
       COUNT(s.stop_id) AS total_stops
FROM district d LEFT JOIN stop s USING (district_id)
GROUP BY d.stadtteil_name
ORDER BY not_accessible DESC, unknown_status DESC;

-- ------------------------------------------------------------------
-- Q4: Peak vs off-peak average delay
-- ------------------------------------------------------------------
SELECT CASE WHEN record_time BETWEEN '07:00' AND '09:00'
              OR record_time BETWEEN '16:00' AND '19:00' THEN 'PEAK' ELSE 'OFF-PEAK' END AS period,
       ROUND(AVG(delay_min), 2) AS avg_delay,
       COUNT(*) AS n
FROM delay_record
GROUP BY 1;

-- ------------------------------------------------------------------
-- Q5: Stops with faulty or under-repair facilities and their average delay
-- ------------------------------------------------------------------
WITH stop_delay AS (
    SELECT stop_id, AVG(delay_min) AS avg_delay
    FROM delay_record
    GROUP BY stop_id
)
SELECT s.name,
       COUNT(*) AS faulty_facilities,
       ROUND(sd.avg_delay, 2) AS avg_delay
FROM facility_status f
JOIN stop s USING (stop_id)
LEFT JOIN stop_delay sd USING (stop_id)
WHERE f.status IN ('FAULTY', 'UNDER_REPAIR')
GROUP BY s.stop_id, s.name, sd.avg_delay
ORDER BY faulty_facilities DESC, avg_delay DESC NULLS LAST;

-- ------------------------------------------------------------------
-- Q6: Ten Stadtteile with the lowest stop density (stops per km2)
-- ------------------------------------------------------------------
SELECT a.stadtteil_name AS name,
       ROUND((COALESCE(c.n, 0)::numeric / NULLIF(a.km2, 0)), 2) AS stops_per_km2
FROM (SELECT stadtteil_name, SUM(area_km2) AS km2 FROM district GROUP BY stadtteil_name) a
LEFT JOIN (SELECT d.stadtteil_name, COUNT(*) AS n
           FROM stop s JOIN district d USING (district_id)
           GROUP BY d.stadtteil_name) c USING (stadtteil_name)
ORDER BY stops_per_km2 NULLS FIRST, name
LIMIT 10;

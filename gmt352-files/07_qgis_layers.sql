-- Layers for QGIS. Run AFTER 05_split_districts_into_zones.sql and 04_generate_artificial_data.sql:
--     psql -d hamburg -f 07_qgis_layers.sql
-- Creates two tables that QGIS can load directly from PostGIS:
--   zone_coverage     one row per 1 km zone, with the share of its area within reach of a stop (Q1)
--   station_facilities one row per rail stop with a facility record, with the number of faulty facilities (Q5)

DROP TABLE IF EXISTS zone_coverage, station_facilities;
DROP TABLE IF EXISTS tmp_zone_utm, tmp_stop_buf;

CREATE TEMP TABLE tmp_zone_utm AS
SELECT district_id, stadtteil_name, ST_Transform(geom, 25832) AS geom FROM district;
CREATE INDEX ON tmp_zone_utm USING GIST (geom);

CREATE TEMP TABLE tmp_stop_buf AS
SELECT ST_Buffer(ST_Transform(geom, 25832),
                 CASE WHEN stop_type IN ('UBAHN','SBAHN','FERRY') THEN 1000 ELSE 500 END) AS geom
FROM stop
WHERE geom && (SELECT ST_Expand(ST_Extent(geom), 0.02) FROM district);
CREATE INDEX ON tmp_stop_buf USING GIST (geom);
ANALYZE tmp_zone_utm;
ANALYZE tmp_stop_buf;

CREATE TABLE zone_coverage AS
SELECT z.district_id, z.stadtteil_name,
       ROUND((ST_Area(z.geom) / 1000000.0)::numeric, 3) AS zone_km2,
       ROUND((100 * LEAST(
           COALESCE(ST_Area(ST_Intersection(z.geom, ST_UnaryUnion(ST_Collect(b.geom)))), 0)
           / NULLIF(ST_Area(z.geom), 0), 1))::numeric, 1) AS pct_covered,
       ST_Transform(z.geom, 4326)::geometry(Geometry, 4326) AS geom
FROM tmp_zone_utm z
LEFT JOIN tmp_stop_buf b ON ST_Intersects(z.geom, b.geom)
GROUP BY z.district_id, z.stadtteil_name, z.geom;
ALTER TABLE zone_coverage ADD PRIMARY KEY (district_id);
CREATE INDEX ON zone_coverage USING GIST (geom);

CREATE TABLE station_facilities AS
SELECT s.stop_id, s.name, s.stop_type,
       COUNT(*) AS facilities,
       COUNT(*) FILTER (WHERE f.status <> 'OPERATIONAL') AS faulty_facilities,
       s.geom
FROM facility_status f JOIN stop s USING (stop_id)
GROUP BY s.stop_id, s.name, s.stop_type, s.geom;
ALTER TABLE station_facilities ADD PRIMARY KEY (stop_id);
CREATE INDEX ON station_facilities USING GIST (geom);

SELECT COUNT(*) AS zones, MIN(pct_covered) AS min_pct, MAX(pct_covered) AS max_pct FROM zone_coverage;
SELECT COUNT(*) AS stations, SUM(CASE WHEN faulty_facilities = 2 THEN 1 ELSE 0 END) AS both_out FROM station_facilities;

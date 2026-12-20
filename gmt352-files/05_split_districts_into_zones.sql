-- Split the 104 Hamburg Stadtteile into zones by intersecting them with a 1 km x 1 km grid.
-- Each zone (Stadtteil x grid cell) becomes one row of the district table, so the table grows
-- from 104 rows to roughly one to two thousand rows. The boundaries stay real: every zone is a piece of an
-- official Stadtteil polygon. Pieces smaller than 0.02 km2 (20,000 m2) are dropped as slivers.
--
-- Run AFTER 02_load_districts.sql and 03_load_gtfs.py. Needs no extra data and no special PostGIS version.
-- To redo from scratch (the script refuses to run twice):
--     UPDATE stop SET district_id = NULL;  DELETE FROM district;
--     then run 02_load_districts.sql again, then this script.

BEGIN;

ALTER TABLE district ADD COLUMN IF NOT EXISTS stadtteil_name VARCHAR(100);
ALTER TABLE district ADD COLUMN IF NOT EXISTS cell_x INTEGER;   -- grid cell, km easting (EPSG:25832)
ALTER TABLE district ADD COLUMN IF NOT EXISTS cell_y INTEGER;   -- grid cell, km northing (EPSG:25832)

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM district WHERE stadtteil_name IS NOT NULL) THEN
        RAISE EXCEPTION 'district is already split into zones (see the redo note at the top of this file)';
    END IF;
    IF (SELECT count(*) FROM district) <> 104 THEN
        RAISE EXCEPTION 'expected the 104 Stadtteile in district, found %', (SELECT count(*) FROM district);
    END IF;
END $$;

-- The original Stadtteile in a metric CRS (EPSG:25832, ETRS89 / UTM 32N)
CREATE TEMP TABLE tmp_stadtteil ON COMMIT DROP AS
SELECT name, ST_Transform(geom, 25832) AS geom
FROM district;
CREATE INDEX ON tmp_stadtteil USING GIST (geom);

-- 1 km grid covering all Stadtteile (built with generate_series, so no ST_SquareGrid is needed)
CREATE TEMP TABLE tmp_grid ON COMMIT DROP AS
SELECT gx, gy,
       ST_MakeEnvelope(gx * 1000, gy * 1000, gx * 1000 + 1000, gy * 1000 + 1000, 25832) AS geom
FROM (SELECT floor(ST_XMin(e) / 1000)::int AS x0, ceil(ST_XMax(e) / 1000)::int AS x1,
             floor(ST_YMin(e) / 1000)::int AS y0, ceil(ST_YMax(e) / 1000)::int AS y1
      FROM (SELECT ST_Extent(geom) AS e FROM tmp_stadtteil) q) b
CROSS JOIN generate_series(b.x0, b.x1 - 1) AS gx
CROSS JOIN generate_series(b.y0, b.y1 - 1) AS gy;
CREATE INDEX ON tmp_grid USING GIST (geom);

-- Stops point at districts, so clear the link, replace the rows, and relink below
UPDATE stop SET district_id = NULL;
DELETE FROM district;
SELECT setval(pg_get_serial_sequence('district', 'district_id'), 1, false);

INSERT INTO district (name, stadtteil_name, cell_x, cell_y, population, area_km2, geom)
SELECT s.name || ' (' || g.gx || '/' || g.gy || ')',
       s.name,
       g.gx,
       g.gy,
       NULL,                                                   -- population is only known per Stadtteil
       ROUND((ST_Area(p.geom) / 1000000.0)::numeric, 3),
       ST_Multi(ST_Transform(p.geom, 4326))
FROM tmp_stadtteil s
JOIN tmp_grid g ON ST_Intersects(s.geom, g.geom)
CROSS JOIN LATERAL (
    SELECT ST_CollectionExtract(ST_MakeValid(ST_Intersection(s.geom, g.geom)), 3) AS geom
) p
WHERE ST_Area(p.geom) >= 20000;

CREATE INDEX IF NOT EXISTS idx_district_stadtteil ON district (stadtteil_name);
ANALYZE district;

-- Link every stop to the zone it lies in (stops outside Hamburg stay NULL)
UPDATE stop s
SET district_id = d.district_id
FROM district d
WHERE ST_Intersects(s.geom, d.geom);

-- Checks (run before COMMIT; if something looks wrong, type ROLLBACK instead and tell me)
SELECT count(*) AS zones,
       count(DISTINCT stadtteil_name) AS stadtteile,            -- expect 104
       ROUND(sum(area_km2)::numeric, 1) AS total_km2            -- expect about 754 (slightly below 754.6)
FROM district;
SELECT name AS stadtteil_without_zone FROM tmp_stadtteil
WHERE name NOT IN (SELECT stadtteil_name FROM district);        -- expect no rows
SELECT count(*) AS stops_in_zones FROM stop WHERE district_id IS NOT NULL;   -- expect about 4,960

COMMIT;

-- Artificial data. Run AFTER the district and GTFS data are loaded.
-- Re-running replaces the existing delay and facility records.
--
-- Design: lifts and escalators exist at rail stations, so facility records are placed on 125 U-Bahn/S-Bahn
-- stops inside Hamburg's districts (one elevator and one escalator each = 250 rows). The 250 delay records are
-- placed on trips that serve the same stops, so delay and facility data overlap and can be compared.

TRUNCATE delay_record, facility_status RESTART IDENTITY;

DROP TABLE IF EXISTS tmp_stations, tmp_fac;

CREATE TEMP TABLE tmp_stations AS
SELECT stop_id
FROM stop
WHERE stop_type IN ('UBAHN','SBAHN') AND district_id IS NOT NULL
ORDER BY random()
LIMIT 125;

-- Random values are computed once per row here, so every column below uses the same draw.
CREATE TEMP TABLE tmp_fac AS
SELECT s.stop_id, f.n, random() AS r_status, random() AS r_day
FROM tmp_stations s
CROSS JOIN generate_series(1, 2) AS f(n);

INSERT INTO facility_status (stop_id, facility_type, status, outage_start, outage_end)
SELECT stop_id,
       CASE WHEN n = 1 THEN 'ELEVATOR' ELSE 'ESCALATOR' END,
       CASE WHEN r_status < 0.60 THEN 'OPERATIONAL'
            WHEN r_status < 0.85 THEN 'FAULTY'
            ELSE 'UNDER_REPAIR' END,
       CASE WHEN r_status < 0.60 THEN NULL
            ELSE TIMESTAMP '2026-11-01' + (r_day * 25) * INTERVAL '1 day' END,
       NULL
FROM tmp_fac;

INSERT INTO delay_record (trip_id, stop_id, record_date, record_time, delay_min, cause)
SELECT st.trip_id,
       st.stop_id,
       DATE '2026-11-01' + floor(random()*30)::INT,
       TIME '05:00' + (random()*18 * INTERVAL '1 hour'),
       ROUND((random()*random()*20)::NUMERIC, 1),   -- skewed toward short delays
       (ARRAY['TRAFFIC','TECHNICAL','WEATHER','CROWDING','ACCIDENT','OTHER'])[1 + floor(random()*6)::INT]
FROM (SELECT trip_id, stop_id
      FROM stop_time
      WHERE stop_id IN (SELECT stop_id FROM tmp_stations)
      ORDER BY random()
      LIMIT 250) st;

-- Checks
SELECT count(*) AS delay_rows FROM delay_record;
SELECT status, count(*) FROM facility_status GROUP BY status ORDER BY status;
SELECT count(DISTINCT stop_id) AS stations_with_facilities FROM facility_status;

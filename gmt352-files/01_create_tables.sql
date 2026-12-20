-- GMT 352 Final Project: Hamburg Public Transport Delays and Accessibility
-- PostgreSQL + PostGIS
-- SDG 11.2.1: proportion of population with convenient access to public transport
--
-- Real data      : district, stop, route, trip, stop_time (HVV GTFS + district boundaries/population)
-- Artificial data: delay_record, facility_status (generated below, flagged is_synthetic = TRUE)
-- Projected CRS used for distances: EPSG:25832 (ETRS89 / UTM zone 32N), suitable for Hamburg.

CREATE EXTENSION IF NOT EXISTS postgis;

DROP TABLE IF EXISTS delay_record, facility_status, stop_time, trip, route, stop, district CASCADE;

-- 1) District = zone: a piece of a Stadtteil cut by a 1 km grid -- real boundaries (ALKIS) split into zones
CREATE TABLE district (
    district_id   SERIAL PRIMARY KEY,
    name          VARCHAR(100) NOT NULL,
    population    INTEGER CHECK (population >= 0),
    area_km2      NUMERIC(8,3),
    geom          GEOMETRY(MultiPolygon, 4326) NOT NULL,
    stadtteil_name VARCHAR(100),   -- the Stadtteil a zone belongs to (filled by 05_split_districts_into_zones.sql)
    cell_x        INTEGER,         -- 1 km grid cell, km easting (EPSG:25832)
    cell_y        INTEGER          -- 1 km grid cell, km northing (EPSG:25832)
);
CREATE INDEX idx_district_geom ON district USING GIST (geom);

-- 2) Stop -- real data: GTFS stops.txt
CREATE TABLE stop (
    stop_id               VARCHAR(60) PRIMARY KEY,   -- GTFS stop_id
    name                  VARCHAR(150) NOT NULL,
    stop_type             VARCHAR(10) CHECK (stop_type IN ('BUS','UBAHN','SBAHN','FERRY','OTHER')),
    wheelchair_boarding   SMALLINT DEFAULT 0 CHECK (wheelchair_boarding IN (0,1,2)), -- GTFS: 0 unknown, 1 yes, 2 no
    has_elevator          BOOLEAN DEFAULT FALSE,     -- not part of GTFS; added from other sources
    district_id           INTEGER REFERENCES district(district_id),
    geom                  GEOMETRY(Point, 4326) NOT NULL
);
CREATE INDEX idx_stop_geom ON stop USING GIST (geom);

-- 3) Route -- real data: GTFS routes.txt
CREATE TABLE route (
    route_id     VARCHAR(60) PRIMARY KEY,
    short_name   VARCHAR(20),
    long_name    VARCHAR(200),
    route_type   INTEGER,          -- GTFS route_type
    operator     VARCHAR(100)
);

-- 4) Trip -- real data: GTFS trips.txt
CREATE TABLE trip (
    trip_id        VARCHAR(80) PRIMARY KEY,
    route_id       VARCHAR(60) NOT NULL REFERENCES route(route_id),
    service_id     VARCHAR(50),
    direction_id   SMALLINT CHECK (direction_id IN (0,1)),
    headsign       VARCHAR(150)
);

-- 5) StopTime -- real data: GTFS stop_times.txt (resolves Trip <-> Stop M:N)
CREATE TABLE stop_time (
    trip_id          VARCHAR(80) REFERENCES trip(trip_id),
    stop_sequence    INTEGER,
    stop_id          VARCHAR(60) NOT NULL REFERENCES stop(stop_id),
    arrival_time     INTERVAL,   -- GTFS times can exceed 24:00:00
    departure_time   INTERVAL,
    PRIMARY KEY (trip_id, stop_sequence)
);
CREATE INDEX idx_stop_time_stop ON stop_time (stop_id);

-- 6) DelayRecord -- ARTIFICIAL (>= 200 rows)
CREATE TABLE delay_record (
    delay_id      SERIAL PRIMARY KEY,
    trip_id       VARCHAR(80) NOT NULL REFERENCES trip(trip_id),
    stop_id       VARCHAR(60) NOT NULL REFERENCES stop(stop_id),
    record_date   DATE NOT NULL,
    record_time   TIME NOT NULL,
    delay_min     NUMERIC(5,1) NOT NULL CHECK (delay_min >= 0),
    cause         VARCHAR(30) CHECK (cause IN ('TRAFFIC','TECHNICAL','WEATHER','CROWDING','ACCIDENT','OTHER')),
    is_synthetic  BOOLEAN NOT NULL DEFAULT TRUE
);
CREATE INDEX idx_delay_stop ON delay_record (stop_id);

-- 7) FacilityStatus -- ARTIFICIAL (>= 200 rows)
CREATE TABLE facility_status (
    facility_id     SERIAL PRIMARY KEY,
    stop_id         VARCHAR(60) NOT NULL REFERENCES stop(stop_id),
    facility_type   VARCHAR(20) CHECK (facility_type IN ('ELEVATOR','ESCALATOR','RAMP')),
    status          VARCHAR(20) NOT NULL CHECK (status IN ('OPERATIONAL','FAULTY','UNDER_REPAIR')),
    outage_start    TIMESTAMP,
    outage_end      TIMESTAMP,
    is_synthetic    BOOLEAN NOT NULL DEFAULT TRUE,
    CHECK (outage_end IS NULL OR outage_end >= outage_start)
);
CREATE INDEX idx_facility_stop ON facility_status (stop_id);

COMMENT ON TABLE delay_record    IS 'ARTIFICIAL data generated for demonstration; not real HVV performance.';
COMMENT ON TABLE facility_status IS 'ARTIFICIAL data generated for demonstration; not real HVV facility status.';


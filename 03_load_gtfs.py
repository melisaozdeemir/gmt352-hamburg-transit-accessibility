#!/usr/bin/env python3
"""Load an HVV GTFS feed into the schema created by 01_create_tables.sql.

Usage:
    pip install "psycopg[binary]"
    python 03_load_gtfs.py --dsn "dbname=hamburg user=postgres" --gtfs-dir ./hvv_gtfs

Run order:
    1. psql -d hamburg -f 01_create_tables.sql
    2. psql -d hamburg -f 02_load_districts.sql
    3. python 03_load_gtfs.py ...   (loads the GTFS tables and assigns stops to districts)
    4. then 04_generate_artificial_data.sql, 05_split_districts_into_zones.sql, 06_queries.sql

The script reads the header of each GTFS file, so extra columns in the HVV feed do not matter.
It stages every file as text first, then inserts into the real tables, skipping rows that
break a foreign key (for example stop times of a trip that is missing from trips.txt).
"""
import argparse
import csv
import sys
from pathlib import Path

GTFS_FILES = {
    "stops": "stops.txt",
    "routes": "routes.txt",
    "trips": "trips.txt",
    "stop_times": "stop_times.txt",
}


def read_header(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        return [h.strip() for h in next(csv.reader(f))]


def col(cols, name, expr=None, default="NULL"):
    """SQL for an optional GTFS column: trimmed, empty string -> NULL, or a default if the column is absent."""
    if name not in cols:
        return default
    base = f'NULLIF(btrim("{name}"), \'\')'
    return expr.format(base) if expr else base


def build_queries(cols):
    """Return the INSERT/UPDATE statements for the staged GTFS tables (pure function, no database needed)."""
    s, r, t, st = cols["stops"], cols["routes"], cols["trips"], cols["stop_times"]
    q = {}

    q["stops"] = f"""
        INSERT INTO stop (stop_id, name, stop_type, wheelchair_boarding, geom)
        SELECT btrim(stg.stop_id),
               left(COALESCE({col(s, 'stop_name')}, '(unnamed)'), 150),
               'OTHER',
               {col(s, 'wheelchair_boarding', "CASE WHEN {0} IN ('1','2') THEN {0}::smallint ELSE 0 END", "0")},
               ST_SetSRID(ST_MakePoint(NULLIF(btrim(stg.stop_lon), '')::float8,
                                       NULLIF(btrim(stg.stop_lat), '')::float8), 4326)
        FROM stg_stops stg
        WHERE NULLIF(btrim(stg.stop_lat), '') IS NOT NULL
          AND NULLIF(btrim(stg.stop_lon), '') IS NOT NULL
        ON CONFLICT (stop_id) DO NOTHING
    """

    q["routes"] = f"""
        INSERT INTO route (route_id, short_name, long_name, route_type, operator)
        SELECT btrim(route_id),
               left({col(r, 'route_short_name')}, 20),
               left({col(r, 'route_long_name')}, 200),
               {col(r, 'route_type', '{0}::int')},
               left({col(r, 'agency_id')}, 100)
        FROM stg_routes
        ON CONFLICT (route_id) DO NOTHING
    """

    q["trips"] = f"""
        INSERT INTO trip (trip_id, route_id, service_id, direction_id, headsign)
        SELECT btrim(stg.trip_id),
               r.route_id,
               {col(t, 'service_id')},
               {col(t, 'direction_id', "CASE WHEN {0} IN ('0','1') THEN {0}::smallint END")},
               left({col(t, 'trip_headsign')}, 150)
        FROM stg_trips stg
        JOIN route r ON r.route_id = btrim(stg.route_id)
        ON CONFLICT (trip_id) DO NOTHING
    """

    q["stop_times"] = f"""
        INSERT INTO stop_time (trip_id, stop_sequence, stop_id, arrival_time, departure_time)
        SELECT tr.trip_id,
               btrim(stg.stop_sequence)::int,
               s.stop_id,
               {col(st, 'arrival_time', '{0}::interval')},
               {col(st, 'departure_time', '{0}::interval')}
        FROM stg_stop_times stg
        JOIN trip tr ON tr.trip_id = btrim(stg.trip_id)
        JOIN stop s  ON s.stop_id  = btrim(stg.stop_id)
        ON CONFLICT (trip_id, stop_sequence) DO NOTHING
    """

    # Highest-capacity mode serving a stop decides its type. Basic and extended GTFS route types are both handled.
    # Note: all rail (route_type 2 or 100-199) is labelled SBAHN in this schema, including regional rail.
    q["stop_type"] = """
        WITH modes AS (
            SELECT DISTINCT st.stop_id,
                   CASE WHEN r.route_type = 1 OR r.route_type BETWEEN 400 AND 499 THEN 'UBAHN'
                        WHEN r.route_type = 2 OR r.route_type BETWEEN 100 AND 199 THEN 'SBAHN'
                        WHEN r.route_type = 4 OR r.route_type BETWEEN 1000 AND 1299 THEN 'FERRY'
                        ELSE 'BUS' END AS t
            FROM stop_time st
            JOIN trip tr  ON tr.trip_id = st.trip_id
            JOIN route r  ON r.route_id = tr.route_id
        )
        UPDATE stop s
        SET stop_type = (SELECT m.t FROM modes m
                         WHERE m.stop_id = s.stop_id
                         ORDER BY CASE m.t WHEN 'UBAHN' THEN 1 WHEN 'SBAHN' THEN 2 WHEN 'FERRY' THEN 3 ELSE 4 END
                         LIMIT 1)
        WHERE EXISTS (SELECT 1 FROM modes m WHERE m.stop_id = s.stop_id)
    """
    return q


def stage(cur, sql, path, table):
    cols = read_header(path)
    cur.execute(
        sql.SQL("CREATE TEMP TABLE {} ({}) ON COMMIT DROP").format(
            sql.Identifier(table),
            sql.SQL(", ").join(sql.SQL("{} text").format(sql.Identifier(c)) for c in cols),
        )
    )
    copy_sql = sql.SQL("COPY {} FROM STDIN WITH (FORMAT csv, HEADER true)").format(sql.Identifier(table))
    with open(path, "rb") as f, cur.copy(copy_sql) as cp:
        while chunk := f.read(1 << 20):
            cp.write(chunk)
    return cols


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dsn", required=True, help='e.g. "dbname=hamburg user=postgres host=localhost"')
    ap.add_argument("--gtfs-dir", required=True, type=Path, help="folder with stops.txt, routes.txt, trips.txt, stop_times.txt")
    args = ap.parse_args()

    missing = [n for n in GTFS_FILES.values() if not (args.gtfs_dir / n).exists()]
    if missing:
        sys.exit(f"Missing files in {args.gtfs_dir}: {', '.join(missing)}")

    import psycopg
    from psycopg import sql

    with psycopg.connect(args.dsn) as conn, conn.cursor() as cur:
        cols = {}
        for key, fname in GTFS_FILES.items():
            print(f"Staging {fname} ...", flush=True)
            cols[key] = set(stage(cur, sql, args.gtfs_dir / fname, f"stg_{key}"))
        q = build_queries(cols)
        for key in ("stops", "routes", "trips", "stop_times", "stop_type"):
            print(f"Loading {key} ...", flush=True)
            cur.execute(q[key])
        print("Assigning stops to districts ...", flush=True)
        cur.execute("UPDATE stop s SET district_id = d.district_id FROM district d WHERE ST_Within(s.geom, d.geom)")
        conn.commit()
        cur.execute("ANALYZE")
        print("\nRow counts (copy these into the report, Section 9):")
        for table in ("district", "stop", "route", "trip", "stop_time"):
            cur.execute(sql.SQL("SELECT count(*) FROM {}").format(sql.Identifier(table)))
            print(f"  {table:<10} {cur.fetchone()[0]:>12,}")
        cur.execute("SELECT count(*) FROM stop WHERE district_id IS NULL")
        print(f"  stops outside every district: {cur.fetchone()[0]:,}")


if __name__ == "__main__":
    main()

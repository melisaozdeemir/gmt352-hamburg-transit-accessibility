# Hamburg Public Transport Delays and Accessibility

**GMT 352 Geographical Information Systems, Complex Engineering Final Project**
Hacettepe University, Department of Geomatics Engineering
Student: MELİSA ÖZDEMİR , 2230674049 · Instructor: Dr. Berk Anbaroğlu

A PostgreSQL/PostGIS database that links the real HVV (Hamburg) GTFS timetable to Hamburg's districts, delay records and facility (lift and escalator) status. It supports **UN SDG 11, target 11.2 / indicator 11.2.1** (access to public transport) and adds reliability and step-free accessibility questions that the indicator alone does not cover.

> The delay records and facility-status records are **artificial** (250 rows each). Results from queries Q2, Q4 and Q5 only demonstrate the design and say nothing about HVV's real performance.

## Repository contents

| File | Purpose |
| --- | --- |
| `01_create_tables.sql` | Creates the seven tables (`district`, `stop`, `route`, `trip`, `stop_time`, `delay_record`, `facility_status`) with keys, `CHECK` constraints and spatial indexes. **Drops existing tables.** |
| `02_load_districts.sql` | Inserts the 104 official Hamburg Stadtteile (ALKIS boundaries, converted to EPSG:4326). The geometries are embedded, so no GDAL or gpkg file is needed. |
| `03_load_gtfs.py` | Loads the HVV GTFS files into `stop`, `route`, `trip`, `stop_time`, derives `stop_type` and assigns districts. |
| `04_generate_artificial_data.sql` | Generates 250 facility-status and 250 delay records on real rail stops and trips. |
| `05_split_districts_into_zones.sql` | Cuts the 104 Stadtteile with a 1 km grid into 1,455 zones, so the `district` table has more than 200 rows. |
| `06_queries.sql` | The six sample queries (Q1 to Q6). |
| `07_qgis_layers.sql` | Creates the tables `zone_coverage` and `station_facilities` that QGIS loads directly from PostGIS. |
| `make_map.py`, `q1a.csv` | Draws the coverage map of Q1 (`q1_coverage_map.png`) from the Stadtteil polygons and the Q1a result. |
| `maps/qgis_coverage_facilities_map.png` | QGIS map built from the PostGIS tables of `07_qgis_layers.sql`: coverage per 1 km zone and rail stops by number of faulty facilities. |
| `q1_coverage_map.png` | Map of the share of each Stadtteil within reach of a stop. |
| `diagrams/` | ER, use-case, class and state-machine diagrams. |
| `report.pdf` | Final report. |

## Requirements

- PostgreSQL 13 or newer with the PostGIS extension
- Python 3 with `psycopg` (`pip install "psycopg[binary]"`)
- The HVV GTFS feed (see Data sources)

## How to run

Run the steps in this order. Replace `hamburg` with your database name.

```bash
createdb hamburg
psql -d hamburg -c "CREATE EXTENSION postgis;"

psql -d hamburg -f 01_create_tables.sql
psql -d hamburg -f 02_load_districts.sql
python 03_load_gtfs.py --dsn "dbname=hamburg user=$USER host=localhost" --gtfs-dir ./hvv_gtfs
psql -d hamburg -f 04_generate_artificial_data.sql
psql -d hamburg -f 05_split_districts_into_zones.sql
psql -d hamburg -P pager=off -f 06_queries.sql > results.txt
```

Optional: create the QGIS layers with `psql -d hamburg -f 07_qgis_layers.sql`, then add them in QGIS via Layer, Add Layer, Add PostGIS Layers.

Optional: draw the Q1 map as an image (needs the Stadtteil file `ilsinirlari.gpkg` from the district download and `pip install shapely matplotlib pandas`).

```bash
python make_map.py ilsinirlari.gpkg q1a.csv q1_coverage_map.png
```

`05_split_districts_into_zones.sql` refuses to run twice. To redo it, run `UPDATE stop SET district_id = NULL; DELETE FROM district;` and repeat the district loading and splitting steps.

## Resulting data

| Table | Source | Rows |
| --- | --- | --- |
| district | Real (Stadtteil polygons cut by a 1 km grid) | 1,455 |
| stop | Real (GTFS) | 17,603 |
| route | Real (GTFS) | 872 |
| trip | Real (GTFS) | 118,251 |
| stop_time | Real (GTFS) | 2,520,591 |
| delay_record | Artificial | 250 |
| facility_status | Artificial | 250 |

## Sample queries

| # | Question |
| --- | --- |
| Q1 | Share of each Stadtteil covered by stop buffers (500 m for bus, 1,000 m for rail and ferry), plus the least covered zones |
| Q2 | Ten stops with the highest average delay |
| Q3 | Step-free, not accessible and unknown stops per Stadtteil |
| Q4 | Average delay at peak versus off-peak |
| Q5 | Stops with faulty or under-repair facilities and their average delay |
| Q6 | Ten Stadtteile with the lowest stop density |

## Data sources and licences

- **HVV timetable (GTFS):** Hamburger Verkehrsverbund GmbH, published under the Datenlizenz Deutschland, Namensnennung 2.0 (dl-de/by-2-0). Attribution: "Hamburger Verkehrsverbund GmbH". The feed used here is the MobilityDatabase mirror dated 20 July 2026. The GTFS files are not included in this repository because of their size.
- **District boundaries:** Hamburg Stadtteile (ALKIS administrative boundaries), see the licence on the download page.
- **Reference paper:** Nieland, Goletz, Krajzewicz and Palacios Lopez (2025), *Introducing PtAC: an open source tool to assess SDG 11.2 using open data*, Transportation Research Interdisciplinary Perspectives 32, 101516, https://doi.org/10.1016/j.trip.2025.101516

## Limitations

- Delay and facility records are artificial.
- Coverage is an area share using straight-line buffers and assumes even density inside a Stadtteil. Population is not loaded.
- The GTFS feed never marks a stop as not accessible, so unknown and not accessible cannot be told apart.
- The 1 km zones are artificial units created to reach 200 rows. Slivers under 0.02 km² were dropped.

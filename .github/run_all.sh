#!/usr/bin/env bash
# Runs every SQL script on a real SQL Server 2022 container and saves the output in results/.
set -euo pipefail
S="docker exec -i sql /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P $SA_PASSWORD -C -I -b -W -w 4000"
mkdir -p results
for i in $(seq 1 60); do $S -Q "SELECT 1" >/dev/null 2>&1 && break; sleep 2; done
$S -Q "SET NOCOUNT ON; SELECT @@VERSION" | tee results/00_sql_server_version.txt
run() { echo "== $1"; $S -s "|" -i "/sql/$1.sql" > "results/$1.txt" 2>&1 || { cat "results/$1.txt"; exit 1; }; }
run 00_reset; run 01_setup; run 02_source_tables
echo "== import"; $S -s "|" -d OlistDW_Project -Q "SET NOCOUNT ON; EXEC etl.usp_ImportSource @DataPath = N'/data/'" | tee results/03_import_source.txt
for f in 04_dimensions_facts 05_batch_preparation 06_etl_procedures 07_reporting_views 08_test_procedures \
         09_run_batches 10_olap_queries 11_track_I_queries 12_track_I_update_test 13_test_summary; do run $f; done
rm -f results/0[0124567]_*.txt results/08_*.txt; $S -Q "SET NOCOUNT ON; SELECT @@VERSION" > results/00_sql_server_version.txt
csv() { $S -s "," -d OlistDW_Project -Q "SET NOCOUNT ON; $2" | sed '2d' > "results/$1.csv"; }
csv test_results "SELECT Stage, TestName, Expected, Actual, Result FROM etl.TestResults ORDER BY TestID"
csv load_log "SELECT RunID, BatchID, AttemptNo, Status, FactInserted, FactUpdated, RowsRejected, Message FROM etl.LoadLog ORDER BY RunID"
csv batch_manifest_lab "SELECT BatchID, RecordType, SourceKey, Operation, ChangeSeq, EffectiveTime, KeyValues FROM stg.vwBatchManifest WHERE IsTestData = 1 ORDER BY BatchID, RecordType, SourceKey"
csv batch_manifest_summary "SELECT BatchID, RecordType, Operation, IsTestData, COUNT(*) AS RowsStaged FROM stg.vwBatchManifest GROUP BY BatchID, RecordType, Operation, IsTestData ORDER BY BatchID, RecordType, IsTestData"
csv freight_by_region_month "SELECT * FROM mart.vwFreightByRegion WHERE IsTestData = 0 ORDER BY DeliveryState, MonthStartDate"
csv freight_by_category_band "SELECT * FROM mart.vwFreightByCategory WHERE IsTestData = 0 ORDER BY Category, BandOrder"
cat results/13_test_summary.txt

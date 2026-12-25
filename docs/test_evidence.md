# Test evidence

**Result: 143 of 143 checks passed** on SQL Server 2022 (Developer Edition, Linux container, 25 December 2026). The LAB values below were expected from the project brief, and the run returned exactly the same values.

| After | LAB rows | Sales | Freight | Seller versions | Payments |
|---|---:|---:|---:|---:|---:|
| B1 | 1 | 100 | 10 | 1 | 110 |
| B2 | 2 | 300 | 30 | 2 | 330 |
| B3 | 3 | 610 | 60 | 2 | 670 |
| Replay B3 | 3 | 610 | 60 | 2 | 670 |
| X1 | 3 | 610 | 75 | 2 | 685 |
| Replay X1 | 3 | 610 | 75 | 2 | 685 |

| Evidence | File |
|---|---|
| Every expected and actual value with PASS or FAIL | `results/test_results.csv` |
| B1, B2, B3 and replay outputs, seller and category rows before and after | `results/09_run_batches.txt` |
| X1, its replay, November 2017 summary before and after | `results/12_track_I_update_test.txt` |
| Run history: failed attempt, retry, skipped and forced replays | `results/load_log.csv` |
| LAB manifest and staged row counts | `results/batch_manifest_lab.csv`, `results/batch_manifest_summary.csv` |

**What is checked after each batch:** source delivered items, sales and freight equal `FactSales`; `FactFreightMonth` equals `FactSales`; no duplicate source pairs; no orphan rows; one current row per seller; no overlapping seller periods; every fact uses the seller version valid at purchase; star and snowflake agree for every category.

**Also checked:** a simulated failure in B2 leaves no rows behind; the late November 2017 order uses the SP version; LAB sales by purchase-time state are SP 410 and RJ 200.

## Run history

| Run | Batch | Status | Inserted | Updated | Note |
|---:|---|---|---:|---:|---|
| 1 | B1 | Succeeded | 49,557 | 0 | 49,556 real rows + 1 LAB row |
| 2 | B2 | Failed | 0 | 0 | Simulated failure, rolled back |
| 3 | B2 | Succeeded | 46,220 | 0 | Retry |
| 4 | B3 | Succeeded | 14,106 | 1 | Late order inserted, old order corrected |
| 5 | B3 | Skipped | 0 | 0 | Normal replay |
| 6 | B3 | Succeeded | 0 | 0 | Forced replay |
| 7 | X1 | Succeeded | 0 | 1 | Freight correction |
| 8 | X1 | Skipped | 0 | 0 | Normal replay |
| 9 | X1 | Succeeded | 0 | 0 | Forced replay |

## Seller version before and after B2

| Moment | SellerKey | State | OriginalSellerState | ValidFrom | ValidTo | IsCurrent |
|---|---:|---|---|---|---|---:|
| Before | 1785 | SP | SP | 2017-01-01 | 9999-12-31 | 1 |
| After | 1785 | SP | SP | 2017-01-01 | 2018-01-01 | 0 |
| After | 2726 | RJ | SP | 2018-01-01 | 9999-12-31 | 1 |

## Not covered

The source files contained no duplicate keys or invalid amounts in the selected period, so no row was rejected. The rejection rules are written in `etl.usp_ValidateBatch`, but this run did not exercise them.

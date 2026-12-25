# Olist Data Warehouse: Team 9, Track I (Freight charges)

Business Intelligence course project. A SQL Server data warehouse built from the Olist Brazilian e-commerce data, with full and incremental loads, SCD Types 0, 1 and 2, OLAP queries, and a monthly freight summary for Track I.

| | |
|---|---|
| **Submitted by** | زياد مصطفى حسن سلطان (Ziad Mostafa) |
| **Academic number** | 200303 |
| **Team number** | 9 |
| **Track** | I. Freight charges |
| **Team members** | عمار سلامة السيد، احمد ابراهيم علي ابراهيم منصور، زياد مصطفى حسن سلطان، سيف الدين طاهر صلاح حسن |

**Business question:** where, and for which products, is the freight charged to customers large compared with the merchandise value?

## What is in the repository

| Path | Content |
|---|---|
| `sql/00` to `sql/13` | Numbered scripts, run in this order |
| `docs/design.md` | Architecture, star and snowflake diagrams, source-to-target mapping, SCD and data-quality choices |
| `docs/data_dictionary.md` | Every warehouse table: grain, keys, columns, measures |
| `docs/report.md` | Short report with load results, OLAP and the three Track I answers |
| `docs/test_evidence.md` | Expected results and where the actual outputs are |
| `results/` | Outputs written by a real SQL Server 2022 run |

## How to run it in SSMS

Needs SQL Server 2019 or later (any edition) and SSMS.

1. Download the eight CSV files of the [Olist dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) into `C:\olist`. The raw files are not stored here.
2. If you use another folder, change the path in `sql/03_import_source.sql`. The SQL Server service account must be able to read it.
3. Run the scripts from `00` to `13` in order.

| Script | Does |
|---|---|
| `00_reset` | Drops the database (documented full reset) |
| `01_setup` | Database, schemas, batch control, logs |
| `02_source_tables`, `03_import_source` | Text copies of the CSV files |
| `04_dimensions_facts` | Dimensions, `FactSales`, `FactFreightMonth`, snowflake tables |
| `05_batch_preparation` | Staging tables, LAB records, batch manifest |
| `06_etl_procedures` | Validation, SCD, fact loads, reconciliation, `etl.usp_RunBatch` |
| `07_reporting_views` | Data mart views |
| `08_test_procedures` | Expected-versus-actual checks |
| `09_run_batches` | B1, failed B2, B2 retry, B3, replay of B3 |
| `10_olap_queries` | Roll-up, drill-down, slice, dice, pivot, star versus snowflake |
| `11_track_I_queries` | The three Track I questions |
| `12_track_I_update_test` | X1 freight correction and its replay |
| `13_test_summary` | All test results; raises an error if one failed |

**Reset:** run `00`, then everything again from `01`. The batches recreate the same input every time.

The GitHub Actions workflow in `.github/workflows` runs the same scripts on a SQL Server 2022 container and saves the outputs in `results/`.

## Demonstration in five commands

```sql
EXEC etl.usp_RunBatch 'B1';
EXEC etl.usp_RunBatch 'B2';
EXEC etl.usp_RunBatch 'B3';
EXEC etl.usp_RunBatch 'B3';                       -- replay: logged as Skipped, nothing changes
EXEC etl.usp_RunBatch 'B3', @ForceReprocess = 1;  -- really processed again: 0 inserted, 0 updated
```

## Data credit

Brazilian E-Commerce Public Dataset by **Olist**, licence CC BY-NC-SA 4.0. The automatic run downloads the copy that Olist publishes at [olist/work-at-olist-data](https://github.com/olist/work-at-olist-data) (accessed 25 December 2026, commit `d9e4980`).

Records whose ID starts with `LAB_` are fictional test rows. They carry `IsTestData = 1` and are excluded from every business result.

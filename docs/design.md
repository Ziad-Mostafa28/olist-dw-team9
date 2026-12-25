# Design document

## 1. Fundamentals

| | Operational database (OLTP) | Data warehouse (OLAP) |
|---|---|---|
| Example here | `src.orders`, `src.order_items` | `dw.FactSales` and its dimensions |
| Purpose | Record each order as it happens | Answer questions over many orders |
| Shape | Many narrow related tables | Few facts joined directly to dimensions |
| History | Usually the latest value only | Seller versions kept with effective dates |

The warehouse is also a database. The difference is its purpose and model. The `src` tables are static extracts from an operational source, not a live system.

## 2. Architecture

```mermaid
flowchart LR
  CSV[8 Olist CSV files] --> SRC[src<br/>unchanged text copy]
  SRC --> STG[stg<br/>records per batch]
  LAB[LAB test records] --> STG
  STG --> ETL{ETL<br/>validate, SCD, keys}
  ETL --> DW[dw<br/>dimensions and facts]
  ETL --> SF[sf<br/>snowflake variation]
  DW --> MART[mart<br/>reporting views]
  ETL -.-> LOG[etl<br/>batches, logs, rejects, tests]
```

| Schema | Role |
|---|---|
| `src` | Text copy of the CSV files. Never edited. |
| `stg` | Records received in each batch, with `BatchID`, `Operation`, `ChangeSeq`, `ReceivedAt`, `RejectReason`. |
| `dw` | Five dimensions, `FactSales`, `FactFreightMonth`. |
| `sf` | Small snowflake alternative for product and category. |
| `mart` | Views used by reports. They read `dw` only. |
| `etl` | Batch status, run log, step log, rejected rows, attribute changes, test results. |

## 3. Star schema

```mermaid
erDiagram
  DimDate ||--o{ FactSales : PurchaseDateKey
  DimProduct ||--o{ FactSales : ProductKey
  DimCustomer ||--o{ FactSales : CustomerKey
  DimSeller ||--o{ FactSales : SellerKey
  DimDeliveryLocation ||--o{ FactSales : DeliveryLocationKey
  DimProduct ||--o{ FactFreightMonth : ProductKey
  DimDeliveryLocation ||--o{ FactFreightMonth : DeliveryLocationKey
  DimDate ||--o{ FactFreightMonth : MonthStartDateKey
  FactSales {
    varchar OrderID
    int OrderItemID
    decimal ItemSalesAmount
    decimal FreightAmount
    int Quantity
    bit IsTestData
  }
  FactFreightMonth {
    decimal FreightAmount
    decimal ItemSalesAmount
    int ItemCount
    int DistinctOrderCount
    bit IsTestData
  }
  DimProduct {
    int ProductKey PK
    varchar ProductID
    varchar CategoryCode
    varchar CategoryLabelEN
    int WeightG
  }
  DimSeller {
    int SellerKey PK
    varchar SellerID
    varchar State
    varchar OriginalSellerState
    datetime2 ValidFrom
    datetime2 ValidTo
    bit IsCurrent
  }
  DimCustomer {
    int CustomerKey PK
    varchar BusinessCustomerID
  }
  DimDeliveryLocation {
    int DeliveryLocationKey PK
    varchar City
    varchar State
  }
  DimDate {
    int DateKey PK
    date DateValue
    date MonthStartDate
  }
```

## 4. Snowflake variation

```mermaid
erDiagram
  sf_DimCategory ||--o{ sf_DimProduct : CategoryKey
  sf_DimProduct ||--o{ sf_vwSales : ProductKey
  sf_DimCategory {
    int CategoryKey PK
    varchar CategoryCode
    varchar CategoryLabelEN
  }
  sf_DimProduct {
    int ProductKey PK
    varchar ProductID
    int CategoryKey FK
  }
```

`sf.DimProduct` **reuses** the `ProductKey` values of `dw.DimProduct`. The other dimensions are shared, and `sf.vwSales` exposes the same fact rows.

| | Star | Snowflake |
|---|---|---|
| Joins for category sales | Fact to product | Fact to product to category |
| Category label | Repeated on every product | Stored once |
| Correcting a label | Updates every product of the category | Updates one row |

Both models return the same sales per category (tested after every batch). No speed difference is claimed because none was measured.

## 5. Source-to-target mapping

| Target | Source | Rule |
|---|---|---|
| `FactSales.ItemSalesAmount` | `order_items.price` | `DECIMAL(18,2)` |
| `FactSales.FreightAmount` | `order_items.freight_value` | `DECIMAL(18,2)` |
| `FactSales.Quantity` | constant 1 | `order_item_id` is a sequence, not a quantity |
| `FactSales.PurchaseDateKey` | `orders.order_purchase_timestamp` | Date as YYYYMMDD |
| `FactSales.CustomerKey` | `orders.customer_id` | To `customers.customer_unique_id`, then `DimCustomer` |
| `FactSales.DeliveryLocationKey` | `customers.customer_city`, `customer_state` | The row of that order's `customer_id`; trimmed, city lower case, state upper case |
| `FactSales.SellerKey` | `order_items.seller_id` | Version where `ValidFrom <= purchase < ValidTo` |
| `DimProduct.CategoryLabelEN` | `category_translation` | If there is no translation, the original code is kept |
| `DimSeller.City`, `State` | `sellers` | Trimmed and case-normalized; other spelling differences stay as recorded |
| `FactFreightMonth` | `dw.FactSales` | Sums per product, location, month and test flag |

Payments and reviews are imported, staged and validated. They are not joined to item rows, because their row counts differ and the join would multiply amounts. Track I needs no payment or review fact.

## 6. Loads

`etl.usp_RunBatch` runs one batch: prepare staging, validate, load dimensions, load `FactSales`, refresh `FactFreightMonth`, reconcile, commit.

- **One transaction.** An error rolls back every target change. The run stays in `etl.LoadLog` as `Failed`, and the batch can be run again.
- **Order.** A batch is refused if an earlier one has not succeeded.
- **Replay.** A successful batch is skipped. `@ForceReprocess = 1` processes the latest batch again to prove that it adds nothing.
- **Late rows and corrections.** Rows are matched on (`OrderID`, `OrderItemID`). A new pair is inserted whatever its purchase date. An existing pair with new amounts is updated and keeps its keys.
- **Track I refresh.** Only the product, location, month and test partitions touched by the batch are deleted and rebuilt from `FactSales`, so a correction replaces the old total.

| Batch | Real purchases | LAB changes |
|---|---|---|
| B1 | 2017 | First LAB order, seller, product, customer |
| B2 | Jan to Jun 2018 | Second order; Type 0, 1 and 2 changes |
| B3 | Jul to Aug 2018 | Late 2017 order; price correction of the first order |
| X1 | none | Freight of `LAB_ORDER_03` from 30 to 45 |

`stg.vwBatchManifest` lists every staged record with its operation, change sequence and effective time.

## 7. Slowly changing dimensions

| Type | Attribute | Behaviour |
|---|---|---|
| 0 | `DimSeller.OriginalSellerState` | First value kept. Attempts are written to `etl.AttributeChangeLog` and ignored. |
| 1 | `DimProduct.CategoryLabelEN` | Overwritten; `ProductKey` does not change, so old sales show the new label. |
| 2 | `DimSeller.City`, `State` | Old row closed at the effective date, new row inserted with a new `SellerKey`. |

`ValidFrom` is inclusive and `ValidTo` is exclusive. `LoadedAt` and `BatchID` are kept apart from these business dates. B1 sellers start on 2017-01-01; a seller first seen later starts at its earliest purchase in that batch.

Olist does not publish seller relocations. The LAB relocation is simulated.

## 8. Missing and invalid data

| Case | Decision |
|---|---|
| Repeated source key in one batch | First row kept, the others go to `etl.RejectedRows` |
| Item without an accepted order, or without a valid price or freight | Rejected with a reason |
| Order not delivered | Kept in staging, excluded from `FactSales`, counted in `etl.LoadStepLog` |
| Product without a category | Label `Unknown`; the sale is kept |
| Missing or zero weight | Band `Unknown weight` |
| Missing dimension member | Key 0. The load stops if a date, customer or seller cannot be resolved |

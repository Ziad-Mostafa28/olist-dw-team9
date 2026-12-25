# Data dictionary

Key `0` is the unknown member in every dimension. All amounts are in Brazilian reais (BRL).

## dw.FactSales
**Grain:** one item in a delivered order. **Unique source pair:** (`OrderID`, `OrderItemID`).

| Column | Meaning |
|---|---|
| `SalesKey` | Surrogate key |
| `OrderID`, `OrderItemID` | Source identifiers. Count orders with `COUNT(DISTINCT OrderID)` |
| `PurchaseDateKey`, `ProductKey`, `CustomerKey`, `SellerKey`, `DeliveryLocationKey` | Dimension keys. `SellerKey` is the version valid at purchase |
| `PurchaseTimestamp` | Exact purchase time, used for the seller version lookup |
| `ItemSalesAmount` | Item price, without freight. Additive |
| `FreightAmount` | Freight charged for the item. Additive. Not the real shipping cost |
| `Quantity` | Always 1. Additive |
| `IsTestData` | 1 = fictional LAB row |
| `InsertedBatchID`, `LastChangedBatchID`, `LoadedAt`, `UpdatedAt` | Load audit |

## dw.FactFreightMonth (Track I)
**Grain:** one product, delivery location, purchase month and `IsTestData` value. These four columns are the primary key.

| Column | Meaning |
|---|---|
| `ProductKey`, `DeliveryLocationKey` | Dimension keys |
| `MonthStartDateKey` | First day of the month, for example 20171101 |
| `FreightAmount`, `ItemSalesAmount`, `ItemCount` | Sums from `FactSales`. Additive |
| `DistinctOrderCount` | Valid only at this grain. Do not add it across products |
| `LastBatchID`, `RefreshedAt` | Load audit |

The freight ratio is not stored. It is always `SUM(FreightAmount) / SUM(ItemSalesAmount)` at the level of the report.

## Dimensions

| Table | One row per | Business key | Other columns |
|---|---|---|---|
| `dw.DimDate` | Calendar date, 2016 to 2020 | `DateValue` | `Day`, `Month`, `Quarter`, `Year`, `MonthStartDate` |
| `dw.DimProduct` | Product | `ProductID` | `CategoryCode`, `CategoryLabelEN` (Type 1), `WeightG`, `LengthCm`, `HeightCm`, `WidthCm` |
| `dw.DimCustomer` | Person | `BusinessCustomerID` = `customer_unique_id` | |
| `dw.DimSeller` | **Version** of a seller | `SellerID` + `ValidFrom` | `City`, `State` (Type 2), `OriginalSellerState` (Type 0), `ValidTo`, `IsCurrent` |
| `dw.DimDeliveryLocation` | City and state pair | `City` + `State` | |
| `sf.DimCategory` | Category | `CategoryCode` | `CategoryLabelEN` |
| `sf.DimProduct` | Product | `ProductID` | `CategoryKey`, weight and dimensions |

To count sellers use `COUNT(DISTINCT SellerID)`, because `SellerKey` counts versions.

## Views

| View | Level | Use |
|---|---|---|
| `mart.vwSalesDetail` | Item | OLAP queries |
| `mart.vwProductWeightBand` | Product | Weight bands: up to 0.5, 0.5 to 2, 2 to 5, 5 to 10, over 10 kg |
| `mart.vwFreightByRegion` | State, month, `IsTestData` | Track I view 1 |
| `mart.vwFreightByCategory` | Category, weight band, `IsTestData` | Track I view 2. `OrderCount` cannot be added across rows |
| `sf.vwSales` | Item | Snowflake version of the sales rows |

## Control tables

| Table | Content |
|---|---|
| `etl.Batch` | Batch order, date range, status, last success |
| `etl.LoadLog` | One row per run: attempt, times, status, inserted, updated, rejected, error |
| `etl.LoadStepLog` | Row counts of each step |
| `etl.RejectedRows` | Quarantined records and reasons |
| `etl.AttributeChangeLog` | Type 0, 1 and 2 changes with old and new values |
| `etl.TestResults` | Expected and actual value of every test |

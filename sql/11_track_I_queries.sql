/* 11 - TRACK I BUSINESS QUERIES. Ratio = SUM(freight) / SUM(sales); never an average of row ratios.
   Freight is the charge recorded for the customer, not the real logistics cost and not profit. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
PRINT '--- Q1. Where is freight a large share of merchandise sales? (Jan 2017 - Aug 2018)';
SELECT DeliveryState, SUM(FreightAmount) AS FreightBRL, SUM(ItemSalesAmount) AS SalesBRL, SUM(ItemCount) AS Items, SUM(OrderCount) AS Orders,
       CAST(100.0 * SUM(FreightAmount) / NULLIF(SUM(ItemSalesAmount), 0) AS DECIMAL(6,2)) AS FreightPctOfSales,
       CAST(SUM(FreightAmount) / NULLIF(SUM(ItemCount), 0) AS DECIMAL(9,2)) AS FreightPerItem
FROM mart.vwFreightByRegion WHERE IsTestData = 0
GROUP BY DeliveryState ORDER BY FreightPctOfSales DESC;

PRINT '--- Q2a. Freight by product-weight band';
SELECT BandOrder, WeightBand, SUM(FreightAmount) AS FreightBRL, SUM(ItemSalesAmount) AS SalesBRL, SUM(ItemCount) AS Items,
       CAST(100.0 * SUM(FreightAmount) / NULLIF(SUM(ItemSalesAmount), 0) AS DECIMAL(6,2)) AS FreightPctOfSales,
       CAST(SUM(FreightAmount) / NULLIF(SUM(ItemCount), 0) AS DECIMAL(9,2)) AS FreightPerItem
FROM mart.vwFreightByCategory WHERE IsTestData = 0
GROUP BY BandOrder, WeightBand ORDER BY BandOrder;

PRINT '--- Q2b. Freight by category (categories with at least 500 items)';
SELECT Category, SUM(FreightAmount) AS FreightBRL, SUM(ItemSalesAmount) AS SalesBRL, SUM(ItemCount) AS Items,
       CAST(100.0 * SUM(FreightAmount) / NULLIF(SUM(ItemSalesAmount), 0) AS DECIMAL(6,2)) AS FreightPctOfSales,
       CAST(SUM(FreightAmount) / NULLIF(SUM(ItemCount), 0) AS DECIMAL(9,2)) AS FreightPerItem
FROM mart.vwFreightByCategory WHERE IsTestData = 0
GROUP BY Category HAVING SUM(ItemCount) >= 500 ORDER BY FreightPctOfSales DESC;

PRINT '--- Q3. Largest change in the ratio: Jan-Aug 2017 versus Jan-Aug 2018 (matching months)';
WITH p AS (
    SELECT DeliveryState,
           SUM(CASE WHEN YEAR(MonthStartDate) = 2017 THEN FreightAmount END) AS F17, SUM(CASE WHEN YEAR(MonthStartDate) = 2017 THEN ItemSalesAmount END) AS S17,
           SUM(CASE WHEN YEAR(MonthStartDate) = 2018 THEN FreightAmount END) AS F18, SUM(CASE WHEN YEAR(MonthStartDate) = 2018 THEN ItemSalesAmount END) AS S18,
           SUM(CASE WHEN YEAR(MonthStartDate) = 2017 THEN ItemCount ELSE 0 END) AS Items2017, SUM(CASE WHEN YEAR(MonthStartDate) = 2018 THEN ItemCount ELSE 0 END) AS Items2018
    FROM mart.vwFreightByRegion WHERE IsTestData = 0 AND MONTH(MonthStartDate) <= 8 GROUP BY DeliveryState)
SELECT DeliveryState, Items2017, Items2018,
       CAST(100.0 * F17 / NULLIF(S17, 0) AS DECIMAL(6,2)) AS Pct2017, CAST(100.0 * F18 / NULLIF(S18, 0) AS DECIMAL(6,2)) AS Pct2018,
       CAST(100.0 * F18 / NULLIF(S18, 0) - 100.0 * F17 / NULLIF(S17, 0) AS DECIMAL(6,2)) AS ChangeInPoints,
       CASE WHEN Items2017 < 100 OR Items2018 < 100 THEN 'Small sample' ELSE '' END AS Caution
FROM p ORDER BY ABS(100.0 * F18 / NULLIF(S18, 0) - 100.0 * F17 / NULLIF(S17, 0)) DESC;
GO

/* 07 - DATA MART VIEWS. IsTestData stays visible; every business query filters IsTestData = 0. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE VIEW mart.vwSalesDetail AS
SELECT f.OrderID, f.OrderItemID, d.DateValue AS PurchaseDate, d.[Year], d.[Quarter], d.[Month], d.MonthStartDate,
       p.CategoryCode, p.CategoryLabelEN AS Category, l.City AS DeliveryCity, l.[State] AS DeliveryState,
       s.SellerID, s.[State] AS SellerState, c.BusinessCustomerID,
       f.ItemSalesAmount, f.FreightAmount, f.Quantity, f.IsTestData
FROM dw.FactSales f
JOIN dw.DimDate d             ON d.DateKey = f.PurchaseDateKey
JOIN dw.DimProduct p          ON p.ProductKey = f.ProductKey
JOIN dw.DimDeliveryLocation l ON l.DeliveryLocationKey = f.DeliveryLocationKey
JOIN dw.DimSeller s           ON s.SellerKey = f.SellerKey
JOIN dw.DimCustomer c         ON c.CustomerKey = f.CustomerKey;
GO
CREATE VIEW mart.vwProductWeightBand AS
SELECT ProductKey, CategoryLabelEN AS Category, WeightG,
       CASE WHEN WeightG IS NULL OR WeightG <= 0 THEN 0 WHEN WeightG <= 500 THEN 1 WHEN WeightG <= 2000 THEN 2
            WHEN WeightG <= 5000 THEN 3 WHEN WeightG <= 10000 THEN 4 ELSE 5 END AS BandOrder,
       CASE WHEN WeightG IS NULL OR WeightG <= 0 THEN 'Unknown weight' WHEN WeightG <= 500 THEN 'Up to 0.5 kg'
            WHEN WeightG <= 2000 THEN '0.5 to 2 kg' WHEN WeightG <= 5000 THEN '2 to 5 kg'
            WHEN WeightG <= 10000 THEN '5 to 10 kg' ELSE 'Over 10 kg' END AS WeightBand
FROM dw.DimProduct;
GO
/* TRACK I view 1: delivery state x month. Money and items come from the stored summary.
   Orders are recounted from FactSales, because product-level distinct counts cannot be added. */
CREATE VIEW mart.vwFreightByRegion AS
WITH m AS (
    SELECT l.[State], d.DateValue AS MonthStartDate, f.IsTestData,
           SUM(f.FreightAmount) AS FreightAmount, SUM(f.ItemSalesAmount) AS ItemSalesAmount, SUM(f.ItemCount) AS ItemCount
    FROM dw.FactFreightMonth f
    JOIN dw.DimDeliveryLocation l ON l.DeliveryLocationKey = f.DeliveryLocationKey
    JOIN dw.DimDate d ON d.DateKey = f.MonthStartDateKey
    GROUP BY l.[State], d.DateValue, f.IsTestData),
o AS (
    SELECT l.[State], d.MonthStartDate, f.IsTestData, COUNT(DISTINCT f.OrderID) AS OrderCount
    FROM dw.FactSales f
    JOIN dw.DimDeliveryLocation l ON l.DeliveryLocationKey = f.DeliveryLocationKey
    JOIN dw.DimDate d ON d.DateKey = f.PurchaseDateKey
    GROUP BY l.[State], d.MonthStartDate, f.IsTestData)
SELECT m.[State] AS DeliveryState, m.MonthStartDate, m.IsTestData, m.FreightAmount, m.ItemSalesAmount, m.ItemCount, o.OrderCount,
       CAST(m.FreightAmount / NULLIF(m.ItemSalesAmount, 0) AS DECIMAL(9,4)) AS FreightToSalesRatio
FROM m JOIN o ON o.[State] = m.[State] AND o.MonthStartDate = m.MonthStartDate AND o.IsTestData = m.IsTestData;
GO
/* TRACK I view 2: category x product-weight band, whole reporting period. */
CREATE VIEW mart.vwFreightByCategory AS
WITH m AS (
    SELECT w.Category, w.BandOrder, w.WeightBand, f.IsTestData,
           SUM(f.FreightAmount) AS FreightAmount, SUM(f.ItemSalesAmount) AS ItemSalesAmount, SUM(f.ItemCount) AS ItemCount
    FROM dw.FactFreightMonth f JOIN mart.vwProductWeightBand w ON w.ProductKey = f.ProductKey
    GROUP BY w.Category, w.BandOrder, w.WeightBand, f.IsTestData),
o AS (
    SELECT w.Category, w.BandOrder, f.IsTestData, COUNT(DISTINCT f.OrderID) AS OrderCount
    FROM dw.FactSales f JOIN mart.vwProductWeightBand w ON w.ProductKey = f.ProductKey
    GROUP BY w.Category, w.BandOrder, f.IsTestData)
SELECT m.Category, m.BandOrder, m.WeightBand, m.IsTestData, m.FreightAmount, m.ItemSalesAmount, m.ItemCount, o.OrderCount,
       CAST(m.FreightAmount / NULLIF(m.ItemSalesAmount, 0) AS DECIMAL(9,4)) AS FreightToSalesRatio,
       CAST(m.FreightAmount / NULLIF(m.ItemCount, 0) AS DECIMAL(18,2)) AS AvgFreightPerItem
FROM m JOIN o ON o.Category = m.Category AND o.BandOrder = m.BandOrder AND o.IsTestData = m.IsTestData;
GO

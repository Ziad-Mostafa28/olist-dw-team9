/* 10 - OLAP: roll-up, drill-down, slice, dice, pivot + star versus snowflake. Real data only (IsTestData = 0). */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
PRINT '--- ROLL-UP: month -> quarter -> year -> grand total. GROUPING_ID separates subtotals from real NULLs.';
SELECT CASE GROUPING_ID([Year],[Quarter],[Month]) WHEN 0 THEN 'Month' WHEN 1 THEN 'Quarter subtotal' WHEN 3 THEN 'Year subtotal' ELSE 'Grand total' END AS RowLevel,
       [Year], [Quarter], [Month], SUM(ItemSalesAmount) AS SalesBRL, SUM(FreightAmount) AS FreightBRL,
       COUNT(DISTINCT OrderID) AS Orders
FROM mart.vwSalesDetail WHERE IsTestData = 0
GROUP BY ROLLUP ([Year],[Quarter],[Month])
ORDER BY GROUPING([Year]), [Year], GROUPING([Quarter]), [Quarter], GROUPING([Month]), [Month];

PRINT '--- DRILL-DOWN step 1: yearly totals';
SELECT [Year], SUM(ItemSalesAmount) AS SalesBRL, COUNT(DISTINCT OrderID) AS Orders
FROM mart.vwSalesDetail WHERE IsTestData = 0 GROUP BY [Year] ORDER BY [Year];
PRINT '--- DRILL-DOWN step 2: quarters and months of 2017 (ReconciledYearTotal must equal step 1)';
SELECT [Quarter], [Month], SUM(ItemSalesAmount) AS SalesBRL, COUNT(DISTINCT OrderID) AS Orders,
       SUM(SUM(ItemSalesAmount)) OVER (PARTITION BY [Quarter]) AS QuarterTotal,
       SUM(SUM(ItemSalesAmount)) OVER () AS ReconciledYearTotal
FROM mart.vwSalesDetail WHERE IsTestData = 0 AND [Year] = 2017 GROUP BY [Quarter],[Month] ORDER BY [Quarter],[Month];

PRINT '--- SLICE: one year (2018), top 10 delivery states';
SELECT TOP (10) DeliveryState, SUM(ItemSalesAmount) AS SalesBRL, SUM(FreightAmount) AS FreightBRL, SUM(Quantity) AS Items
FROM mart.vwSalesDetail WHERE IsTestData = 0 AND [Year] = 2018 GROUP BY DeliveryState ORDER BY SalesBRL DESC;

PRINT '--- DICE: May-Aug 2018, three categories, three delivery states';
SELECT [Month], Category, DeliveryState, SUM(ItemSalesAmount) AS SalesBRL, SUM(FreightAmount) AS FreightBRL
FROM mart.vwSalesDetail
WHERE IsTestData = 0 AND [Year] = 2018 AND [Month] BETWEEN 5 AND 8
  AND Category IN ('health_beauty','watches_gifts','bed_bath_table') AND DeliveryState IN ('SP','RJ','MG')
GROUP BY [Month], Category, DeliveryState ORDER BY [Month], Category, DeliveryState;

PRINT '--- PIVOT: 2017 sales, categories as rows and months as columns (top 10 categories of 2017)';
SELECT Category, [1] AS Jan,[2] AS Feb,[3] AS Mar,[4] AS Apr,[5] AS May,[6] AS Jun,[7] AS Jul,[8] AS Aug,[9] AS Sep,[10] AS Oct,[11] AS Nov,[12] AS [Dec]
FROM (SELECT Category, [Month], ItemSalesAmount FROM mart.vwSalesDetail
      WHERE IsTestData = 0 AND [Year] = 2017 AND Category IN
        (SELECT TOP (10) Category FROM mart.vwSalesDetail WHERE IsTestData = 0 AND [Year] = 2017 GROUP BY Category ORDER BY SUM(ItemSalesAmount) DESC)) s
PIVOT (SUM(ItemSalesAmount) FOR [Month] IN ([1],[2],[3],[4],[5],[6],[7],[8],[9],[10],[11],[12])) p
ORDER BY Category;

PRINT '--- STAR versus SNOWFLAKE: same category-sales question, one extra join in the snowflake';
SELECT TOP (10) st.Category, st.SalesBRL AS StarSales, sn.SalesBRL AS SnowflakeSales, st.SalesBRL - sn.SalesBRL AS Difference
FROM (SELECT p.CategoryLabelEN AS Category, SUM(f.ItemSalesAmount) AS SalesBRL
      FROM dw.FactSales f JOIN dw.DimProduct p ON p.ProductKey = f.ProductKey WHERE f.IsTestData = 0 GROUP BY p.CategoryLabelEN) st
JOIN (SELECT c.CategoryLabelEN AS Category, SUM(f.ItemSalesAmount) AS SalesBRL
      FROM sf.vwSales f JOIN sf.DimProduct p ON p.ProductKey = f.ProductKey JOIN sf.DimCategory c ON c.CategoryKey = p.CategoryKey
      WHERE f.IsTestData = 0 GROUP BY c.CategoryLabelEN) sn ON sn.Category = st.Category
ORDER BY st.SalesBRL DESC;
GO

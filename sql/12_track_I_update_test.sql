/* 12 - TRACK I UPDATE TEST: X1 raises LAB_ORDER_03 freight from 30 to 45, then X1 is replayed. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
SELECT 'Before X1' AS Moment, d.DateValue AS MonthStart, f.FreightAmount, f.ItemSalesAmount, f.ItemCount, f.DistinctOrderCount, f.LastBatchID
FROM dw.FactFreightMonth f JOIN dw.DimDate d ON d.DateKey = f.MonthStartDateKey WHERE f.IsTestData = 1 ORDER BY d.DateValue;
EXEC etl.usp_RunBatch 'X1';
SELECT 'After X1' AS Moment, d.DateValue AS MonthStart, f.FreightAmount, f.ItemSalesAmount, f.ItemCount, f.DistinctOrderCount, f.LastBatchID
FROM dw.FactFreightMonth f JOIN dw.DimDate d ON d.DateKey = f.MonthStartDateKey WHERE f.IsTestData = 1 ORDER BY d.DateValue;
EXEC etl.usp_TestLab 'X1', 3, 610, 75, 2, 685;
EXEC etl.usp_TestIntegrity 'X1';
GO
CREATE OR ALTER PROCEDURE etl.usp_TestNovember @Stage VARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @f DECIMAL(18,2), @s DECIMAL(18,2), @i INT;
    SELECT @f = SUM(FreightAmount), @s = SUM(ItemSalesAmount), @i = SUM(ItemCount)
    FROM dw.FactFreightMonth WHERE IsTestData = 1 AND MonthStartDateKey = 20171101;
    EXEC etl.usp_Check @Stage, 'November 2017 LAB freight (30 + 15)', '45.00', @f;
    EXEC etl.usp_Check @Stage, 'November 2017 LAB sales unchanged', '300.00', @s;
    EXEC etl.usp_Check @Stage, 'November 2017 LAB items unchanged', '1', @i;
END;
GO
EXEC etl.usp_TestNovember 'X1';
EXEC etl.usp_RunBatch 'X1';
EXEC etl.usp_RunBatch 'X1', @ForceReprocess = 1;
EXEC etl.usp_TestLab 'Replay X1', 3, 610, 75, 2, 685;
EXEC etl.usp_TestIntegrity 'Replay X1';
EXEC etl.usp_TestNovember 'Replay X1';
GO

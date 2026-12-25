/* 09 - RUN B1, B2, B3 AND REPLAY, with a before/after picture of every SCD change. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
PRINT '===== B1 initial load =====';
EXEC etl.usp_RunBatch 'B1';
EXEC etl.usp_TestLab 'B1', 1, 100, 10, 1, 110;
EXEC etl.usp_TestIntegrity 'B1';
SELECT 'Before B2' AS Moment, SellerKey, SellerID, City, [State], OriginalSellerState, ValidFrom, ValidTo, IsCurrent FROM dw.DimSeller WHERE SellerID = 'LAB_SELLER_01';
SELECT 'Before B2' AS Moment, ProductKey, ProductID, CategoryCode, CategoryLabelEN FROM dw.DimProduct WHERE CategoryCode = 'lab_training';
GO
DROP TABLE IF EXISTS etl.TestSnapshot;
SELECT (SELECT ProductKey FROM dw.DimProduct WHERE ProductID = 'LAB_PRODUCT_01') AS LabProductKey,
       (SELECT SellerKey FROM dw.FactSales WHERE OrderID = 'LAB_ORDER_01') AS LabOrder1SellerKey,
       COUNT(*) AS FactRows, SUM(ItemSalesAmount) AS Sales INTO etl.TestSnapshot FROM dw.FactSales;
GO
PRINT '===== B2 first attempt fails on purpose and must leave nothing behind =====';
BEGIN TRY
    EXEC etl.usp_RunBatch 'B2', @SimulateFailure = 1;
END TRY
BEGIN CATCH
    PRINT 'Expected error: ' + ERROR_MESSAGE();
END CATCH;
DECLARE @e INT, @a INT;
SELECT @e = FactRows FROM etl.TestSnapshot; SELECT @a = COUNT(*) FROM dw.FactSales;
EXEC etl.usp_Check 'B2 failed attempt', 'FactSales rows unchanged after rollback', @e, @a;
SELECT @a = COUNT(*) FROM stg.vwBatchManifest WHERE BatchID = 'B2';
EXEC etl.usp_Check 'B2 failed attempt', 'No B2 rows left in staging', 0, @a;
GO
PRINT '===== B2 retry =====';
EXEC etl.usp_RunBatch 'B2';
EXEC etl.usp_TestLab 'B2', 2, 300, 30, 2, 330;
EXEC etl.usp_TestIntegrity 'B2';
SELECT 'After B2' AS Moment, SellerKey, SellerID, City, [State], OriginalSellerState, ValidFrom, ValidTo, IsCurrent FROM dw.DimSeller WHERE SellerID = 'LAB_SELLER_01' ORDER BY ValidFrom;
SELECT 'After B2' AS Moment, ProductKey, ProductID, CategoryCode, CategoryLabelEN FROM dw.DimProduct WHERE CategoryCode = 'lab_training' ORDER BY ProductID;
SELECT BatchID, Entity, BusinessKey, Attribute, SCDType, OldValue, NewValue, ActionTaken FROM etl.AttributeChangeLog ORDER BY ChangeID;

DECLARE @x INT, @y INT, @t VARCHAR(50);
SELECT @x = LabProductKey, @y = LabOrder1SellerKey FROM etl.TestSnapshot;
DECLARE @k INT; SELECT @k = ProductKey FROM dw.DimProduct WHERE ProductID = 'LAB_PRODUCT_01';
EXEC etl.usp_Check 'B2', 'Type 1: ProductKey preserved', @x, @k;
SELECT @t = MIN(CategoryLabelEN) FROM dw.DimProduct WHERE CategoryCode = 'lab_training' HAVING MIN(CategoryLabelEN) = MAX(CategoryLabelEN);
EXEC etl.usp_Check 'B2', 'Type 1: star label corrected', 'Training', @t;
SELECT @t = CategoryLabelEN FROM sf.DimCategory WHERE CategoryCode = 'lab_training';
EXEC etl.usp_Check 'B2', 'Type 1: snowflake label corrected', 'Training', @t;
SELECT @k = COUNT(*) FROM dw.DimSeller WHERE SellerID = 'LAB_SELLER_01' AND OriginalSellerState = 'SP';
EXEC etl.usp_Check 'B2', 'Type 0: versions that keep original state SP', 2, @k;
SELECT @k = COUNT(*) FROM etl.AttributeChangeLog WHERE BusinessKey = 'LAB_SELLER_01' AND SCDType = 0;
EXEC etl.usp_Check 'B2', 'Type 0: ignored attempt logged', 1, @k;
SELECT @k = SellerKey FROM dw.FactSales WHERE OrderID = 'LAB_ORDER_01';
EXEC etl.usp_Check 'B2', 'Type 2: old fact keeps its SellerKey', @y, @k;
SELECT @t = s.[State] FROM dw.FactSales f JOIN dw.DimSeller s ON s.SellerKey = f.SellerKey WHERE f.OrderID = 'LAB_ORDER_02';
EXEC etl.usp_Check 'B2', 'Type 2: Feb 2018 order uses the RJ version', 'RJ', @t;
GO
PRINT '===== B3: late order + correction of an old order =====';
EXEC etl.usp_RunBatch 'B3';
EXEC etl.usp_TestLab 'B3', 3, 610, 60, 2, 670;
EXEC etl.usp_TestIntegrity 'B3';
DECLARE @t VARCHAR(50), @m DECIMAL(18,2);
SELECT @t = s.[State] FROM dw.FactSales f JOIN dw.DimSeller s ON s.SellerKey = f.SellerKey WHERE f.OrderID = 'LAB_ORDER_03';
EXEC etl.usp_Check 'B3', 'Late Nov 2017 order uses the SP version', 'SP', @t;
SELECT @m = SUM(ItemSalesAmount) FROM mart.vwSalesDetail WHERE IsTestData = 1 AND SellerState = 'SP';
EXEC etl.usp_Check 'B3', 'LAB sales by purchase-time state: SP', '410.00', @m;
SELECT @m = SUM(ItemSalesAmount) FROM mart.vwSalesDetail WHERE IsTestData = 1 AND SellerState = 'RJ';
EXEC etl.usp_Check 'B3', 'LAB sales by purchase-time state: RJ', '200.00', @m;
SELECT f.OrderID, f.PurchaseTimestamp, f.ItemSalesAmount, f.FreightAmount, f.SellerKey, s.[State] AS SellerStateAtPurchase, f.InsertedBatchID, f.LastChangedBatchID
FROM dw.FactSales f JOIN dw.DimSeller s ON s.SellerKey = f.SellerKey WHERE f.IsTestData = 1 ORDER BY f.OrderID;
GO
PRINT '===== Replay B3: (1) normal call is a no-op, (2) forced call really processes the batch again =====';
DECLARE @rows INT, @vers INT, @track INT, @s DECIMAL(18,2), @f DECIMAL(18,2), @a INT, @m DECIMAL(18,2);
SELECT @rows = COUNT(*), @s = SUM(ItemSalesAmount), @f = SUM(FreightAmount) FROM dw.FactSales;
SELECT @vers = COUNT(*) FROM dw.DimSeller; SELECT @track = COUNT(*) FROM dw.FactFreightMonth;
EXEC etl.usp_RunBatch 'B3';
EXEC etl.usp_RunBatch 'B3', @ForceReprocess = 1;
EXEC etl.usp_TestLab 'Replay B3', 3, 610, 60, 2, 670;
EXEC etl.usp_TestIntegrity 'Replay B3';
SELECT @a = COUNT(*) FROM dw.FactSales;            EXEC etl.usp_Check 'Replay B3', 'All FactSales rows unchanged', @rows, @a;
SELECT @m = SUM(ItemSalesAmount) FROM dw.FactSales; EXEC etl.usp_Check 'Replay B3', 'All sales unchanged', @s, @m;
SELECT @m = SUM(FreightAmount) FROM dw.FactSales;   EXEC etl.usp_Check 'Replay B3', 'All freight unchanged', @f, @m;
SELECT @a = COUNT(*) FROM dw.DimSeller;            EXEC etl.usp_Check 'Replay B3', 'All seller versions unchanged', @vers, @a;
SELECT @a = COUNT(*) FROM dw.FactFreightMonth;     EXEC etl.usp_Check 'Replay B3', 'FactFreightMonth rows unchanged', @track, @a;
GO
SELECT RunID, BatchID, AttemptNo, Status, FactInserted, FactUpdated, RowsRejected, Message FROM etl.LoadLog ORDER BY RunID;
SELECT RunID, StepName, RowsRead, RowsInserted, RowsUpdated, RowsRejected, Note FROM etl.LoadStepLog ORDER BY StepID;
GO

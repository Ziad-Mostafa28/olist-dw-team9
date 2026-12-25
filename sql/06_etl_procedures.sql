/* 06 - ETL PROCEDURES
   etl.usp_RunBatch is the only entry point: prepare -> validate -> dimensions -> facts -> Track I -> reconcile,
   all inside one transaction. A failure rolls everything back and the batch can simply be run again. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE PROCEDURE etl.usp_ValidateBatch @BatchID VARCHAR(10), @RunID INT
AS
BEGIN
    SET NOCOUNT ON;
    /* Documented duplicate rule: an 'insert' repeated in the same batch (ChangeSeq > 1) is quarantined, first row kept.
       Explicit 'update' rows are ordered changes, so they are never treated as duplicates. */
    UPDATE stg.Orders SET RejectReason = CASE
            WHEN Operation = 'insert' AND ChangeSeq > 1 THEN 'Duplicate source key'
            WHEN CustomerID IS NULL THEN 'Missing customer_id'
            WHEN TRY_CONVERT(DATETIME2(0), PurchaseTS) IS NULL THEN 'Missing or invalid purchase timestamp' END
    WHERE BatchID = @BatchID;

    UPDATE stg.Customers SET RejectReason = CASE
            WHEN Operation = 'insert' AND ChangeSeq > 1 THEN 'Duplicate source key'
            WHEN CustomerUniqueID IS NULL THEN 'Missing customer_unique_id' END
    WHERE BatchID = @BatchID;

    UPDATE stg.Products       SET RejectReason = CASE WHEN Operation = 'insert' AND ChangeSeq > 1 THEN 'Duplicate source key' END WHERE BatchID = @BatchID;
    UPDATE stg.CategoryLabels SET RejectReason = CASE WHEN Operation = 'insert' AND ChangeSeq > 1 THEN 'Duplicate source key'
                                                      WHEN LabelEN IS NULL THEN 'Missing English label' END WHERE BatchID = @BatchID;
    UPDATE stg.Sellers        SET RejectReason = CASE WHEN Operation = 'insert' AND ChangeSeq > 1 THEN 'Duplicate source key' END WHERE BatchID = @BatchID;

    /* Orders must be validated first: an item needs an accepted parent, possibly from an earlier batch. */
    UPDATE i SET RejectReason = CASE
            WHEN i.Operation = 'insert' AND i.ChangeSeq > 1 THEN 'Duplicate source key'
            WHEN TRY_CONVERT(INT, i.OrderItemID) IS NULL THEN 'Invalid order_item_id'
            WHEN NOT EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = i.OrderID AND o.RejectReason IS NULL) THEN 'No accepted parent order'
            WHEN TRY_CONVERT(DECIMAL(18,2), i.Price) IS NULL OR TRY_CONVERT(DECIMAL(18,2), i.Price) < 0 THEN 'Missing or invalid price'
            WHEN TRY_CONVERT(DECIMAL(18,2), i.Freight) IS NULL OR TRY_CONVERT(DECIMAL(18,2), i.Freight) < 0 THEN 'Missing or invalid freight' END
    FROM stg.OrderItems i WHERE i.BatchID = @BatchID;

    UPDATE p SET RejectReason = CASE
            WHEN p.Operation = 'insert' AND p.ChangeSeq > 1 THEN 'Duplicate source key'
            WHEN NOT EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = p.OrderID AND o.RejectReason IS NULL) THEN 'No accepted parent order'
            WHEN TRY_CONVERT(DECIMAL(18,2), p.PaymentValue) IS NULL THEN 'Missing or invalid payment value' END
    FROM stg.Payments p WHERE p.BatchID = @BatchID;

    UPDATE r SET RejectReason = CASE
            WHEN r.Operation = 'insert' AND r.ChangeSeq > 1 THEN 'Duplicate source key'
            WHEN NOT EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = r.OrderID AND o.RejectReason IS NULL) THEN 'No accepted parent order'
            WHEN TRY_CONVERT(INT, r.Score) IS NULL OR TRY_CONVERT(INT, r.Score) NOT BETWEEN 1 AND 5 THEN 'Invalid review score' END
    FROM stg.Reviews r WHERE r.BatchID = @BatchID;

    INSERT INTO etl.RejectedRows (RunID, BatchID, RecordType, SourceKey, ChangeSeq, Reason)
    SELECT @RunID, BatchID, 'order', OrderID, ChangeSeq, RejectReason FROM stg.Orders WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'customer', CustomerID, ChangeSeq, RejectReason FROM stg.Customers WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'product', ProductID, ChangeSeq, RejectReason FROM stg.Products WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'category_label', CategoryCode, ChangeSeq, RejectReason FROM stg.CategoryLabels WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'seller', SellerID, ChangeSeq, RejectReason FROM stg.Sellers WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'order_item', OrderID + '|' + OrderItemID, ChangeSeq, RejectReason FROM stg.OrderItems WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'payment', OrderID + '|' + PaymentSequential, ChangeSeq, RejectReason FROM stg.Payments WHERE BatchID = @BatchID AND RejectReason IS NOT NULL
    UNION ALL SELECT @RunID, BatchID, 'review', ReviewID + '|' + OrderID, ChangeSeq, RejectReason FROM stg.Reviews WHERE BatchID = @BatchID AND RejectReason IS NOT NULL;
    DECLARE @rej INT = @@ROWCOUNT, @read INT;
    SELECT @read = COUNT(*) FROM stg.vwBatchManifest WHERE BatchID = @BatchID;
    EXEC etl.usp_LogStep @RunID, 'Validate staging', @read, NULL, NULL, @rej, 'All staged record types';
END;
GO
CREATE PROCEDURE etl.usp_LoadDimensions @BatchID VARCHAR(10), @RunID INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @read INT, @ins INT, @upd INT;

    /* ----- DimCustomer: one row per customer_unique_id ----- */
    SELECT @read = COUNT(*) FROM stg.Customers WHERE BatchID = @BatchID AND RejectReason IS NULL;
    INSERT INTO dw.DimCustomer (BusinessCustomerID, BatchID)
    SELECT DISTINCT s.CustomerUniqueID, @BatchID FROM stg.Customers s
    WHERE s.BatchID = @BatchID AND s.RejectReason IS NULL
      AND NOT EXISTS (SELECT 1 FROM dw.DimCustomer d WHERE d.BusinessCustomerID = s.CustomerUniqueID);
    SET @ins = @@ROWCOUNT;
    EXEC etl.usp_LogStep @RunID, 'DimCustomer', @read, @ins, 0, NULL, NULL;

    /* ----- DimDeliveryLocation: normalized (city, state) pairs ----- */
    INSERT INTO dw.DimDeliveryLocation (City, [State], BatchID)
    SELECT DISTINCT LOWER(LTRIM(RTRIM(s.City))), UPPER(LTRIM(RTRIM(s.[State]))), @BatchID FROM stg.Customers s
    WHERE s.BatchID = @BatchID AND s.RejectReason IS NULL AND s.City IS NOT NULL AND s.[State] IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dw.DimDeliveryLocation d
                      WHERE d.City = LOWER(LTRIM(RTRIM(s.City))) AND d.[State] = UPPER(LTRIM(RTRIM(s.[State]))));
    SET @ins = @@ROWCOUNT;
    EXEC etl.usp_LogStep @RunID, 'DimDeliveryLocation', @read, @ins, 0, NULL, NULL;

    /* ----- DimProduct: insert new members, then Type 1 label overwrite ----- */
    SELECT CategoryCode, LabelEN INTO #Label FROM (
        SELECT CategoryCode, LabelEN, ROW_NUMBER() OVER (PARTITION BY CategoryCode ORDER BY ChangeSeq DESC) AS rn
        FROM stg.CategoryLabels WHERE BatchID = @BatchID AND RejectReason IS NULL) x WHERE rn = 1;

    SELECT @read = COUNT(*) FROM stg.Products WHERE BatchID = @BatchID AND RejectReason IS NULL;
    INSERT INTO dw.DimProduct (ProductID, CategoryCode, CategoryLabelEN, WeightG, LengthCm, HeightCm, WidthCm, BatchID)
    SELECT p.ProductID, ISNULL(p.CategoryCode, 'unknown'),
           CASE WHEN p.CategoryCode IS NULL THEN 'Unknown' ELSE ISNULL(l.LabelEN, p.CategoryCode) END,  -- no translation: keep the code
           TRY_CONVERT(INT, p.WeightG), TRY_CONVERT(INT, p.LengthCm), TRY_CONVERT(INT, p.HeightCm), TRY_CONVERT(INT, p.WidthCm), @BatchID
    FROM stg.Products p LEFT JOIN #Label l ON l.CategoryCode = p.CategoryCode
    WHERE p.BatchID = @BatchID AND p.RejectReason IS NULL
      AND NOT EXISTS (SELECT 1 FROM dw.DimProduct d WHERE d.ProductID = p.ProductID);
    SET @ins = @@ROWCOUNT;

    INSERT INTO etl.AttributeChangeLog (RunID, BatchID, Entity, BusinessKey, Attribute, SCDType, OldValue, NewValue, ActionTaken)
    SELECT DISTINCT @RunID, @BatchID, 'Category', d.CategoryCode, 'CategoryLabelEN', 1, d.CategoryLabelEN, l.LabelEN, 'Overwritten in place'
    FROM dw.DimProduct d JOIN #Label l ON l.CategoryCode = d.CategoryCode WHERE d.CategoryLabelEN <> l.LabelEN;

    UPDATE d SET CategoryLabelEN = l.LabelEN, UpdatedAt = SYSUTCDATETIME()
    FROM dw.DimProduct d JOIN #Label l ON l.CategoryCode = d.CategoryCode
    WHERE d.CategoryLabelEN <> l.LabelEN;
    SET @upd = @@ROWCOUNT;
    EXEC etl.usp_LogStep @RunID, 'DimProduct (Type 1 label)', @read, @ins, @upd, NULL, NULL;

    /* ----- Snowflake copy: the label is corrected in ONE sf.DimCategory row ----- */
    INSERT INTO sf.DimCategory (CategoryCode, CategoryLabelEN)
    SELECT DISTINCT d.CategoryCode, ISNULL(l.LabelEN, d.CategoryCode)
    FROM dw.DimProduct d LEFT JOIN #Label l ON l.CategoryCode = d.CategoryCode
    WHERE NOT EXISTS (SELECT 1 FROM sf.DimCategory c WHERE c.CategoryCode = d.CategoryCode);
    SET @ins = @@ROWCOUNT;
    UPDATE c SET CategoryLabelEN = l.LabelEN
    FROM sf.DimCategory c JOIN #Label l ON l.CategoryCode = c.CategoryCode WHERE c.CategoryLabelEN <> l.LabelEN;
    SET @upd = @@ROWCOUNT;
    INSERT INTO sf.DimProduct (ProductKey, ProductID, CategoryKey, WeightG, LengthCm, HeightCm, WidthCm)
    SELECT d.ProductKey, d.ProductID, c.CategoryKey, d.WeightG, d.LengthCm, d.HeightCm, d.WidthCm
    FROM dw.DimProduct d JOIN sf.DimCategory c ON c.CategoryCode = d.CategoryCode
    WHERE NOT EXISTS (SELECT 1 FROM sf.DimProduct s WHERE s.ProductKey = d.ProductKey);
    EXEC etl.usp_LogStep @RunID, 'Snowflake category', NULL, @ins, @upd, NULL, NULL;

    /* ----- DimSeller: Type 0 OriginalSellerState, Type 2 City/State -----
       Changes are applied one ChangeSeq at a time, so several moves in one batch would also work. */
    DECLARE @seq INT = 1, @max INT, @tIns INT = 0, @tUpd INT = 0;
    SELECT @max = ISNULL(MAX(ChangeSeq), 0), @read = COUNT(*) FROM stg.Sellers WHERE BatchID = @BatchID AND RejectReason IS NULL;
    WHILE @seq <= @max
    BEGIN
        DROP TABLE IF EXISTS #S;
        SELECT SellerID, ISNULL(LOWER(LTRIM(RTRIM(City))), 'unknown') AS City, ISNULL(UPPER(LTRIM(RTRIM([State]))), 'NA') AS [State],
               ISNULL(UPPER(LTRIM(RTRIM(OriginalSellerState))), 'NA') AS OriginalSellerState, EffectiveFrom
        INTO #S FROM stg.Sellers WHERE BatchID = @BatchID AND ChangeSeq = @seq AND RejectReason IS NULL;

        /* Type 0: an attempt to change the original state is logged and ignored. */
        INSERT INTO etl.AttributeChangeLog (RunID, BatchID, Entity, BusinessKey, Attribute, SCDType, OldValue, NewValue, ActionTaken)
        SELECT @RunID, @BatchID, 'Seller', d.SellerID, 'OriginalSellerState', 0, d.OriginalSellerState, s.OriginalSellerState, 'Ignored, original value kept'
        FROM #S s JOIN dw.DimSeller d ON d.SellerID = s.SellerID AND d.IsCurrent = 1
        WHERE d.OriginalSellerState <> s.OriginalSellerState
          AND NOT EXISTS (SELECT 1 FROM etl.AttributeChangeLog a WHERE a.BatchID = @BatchID AND a.Entity = 'Seller'
                          AND a.BusinessKey = d.SellerID AND a.Attribute = 'OriginalSellerState' AND a.SCDType = 0);

        /* Type 2: which current rows really changed? */
        DROP TABLE IF EXISTS #Chg;
        SELECT d.SellerKey, d.SellerID, s.City, s.[State], d.OriginalSellerState, s.EffectiveFrom,
               d.City + '/' + d.[State] AS OldValue, d.ValidFrom
        INTO #Chg FROM #S s JOIN dw.DimSeller d ON d.SellerID = s.SellerID AND d.IsCurrent = 1
        WHERE d.City <> s.City OR d.[State] <> s.[State];

        IF EXISTS (SELECT 1 FROM #Chg WHERE EffectiveFrom <= ValidFrom)
            THROW 50020, 'Seller change is effective on or before the current version start. Resolve it manually.', 1;

        UPDATE d SET ValidTo = c.EffectiveFrom, IsCurrent = 0
        FROM dw.DimSeller d JOIN #Chg c ON c.SellerKey = d.SellerKey;
        SET @tUpd += @@ROWCOUNT;

        INSERT INTO dw.DimSeller (SellerID, City, [State], OriginalSellerState, ValidFrom, ValidTo, IsCurrent, BatchID)
        SELECT SellerID, City, [State], OriginalSellerState, EffectiveFrom, '9999-12-31', 1, @BatchID FROM #Chg;
        SET @tIns += @@ROWCOUNT;

        INSERT INTO etl.AttributeChangeLog (RunID, BatchID, Entity, BusinessKey, Attribute, SCDType, OldValue, NewValue, ActionTaken)
        SELECT @RunID, @BatchID, 'Seller', SellerID, 'City/State', 2, OldValue, City + '/' + [State], 'Old version expired, new version added' FROM #Chg;

        /* New sellers */
        INSERT INTO dw.DimSeller (SellerID, City, [State], OriginalSellerState, ValidFrom, ValidTo, IsCurrent, BatchID)
        SELECT s.SellerID, s.City, s.[State], s.OriginalSellerState, s.EffectiveFrom, '9999-12-31', 1, @BatchID
        FROM #S s WHERE NOT EXISTS (SELECT 1 FROM dw.DimSeller d WHERE d.SellerID = s.SellerID);
        SET @tIns += @@ROWCOUNT;
        SET @seq += 1;
    END;
    EXEC etl.usp_LogStep @RunID, 'DimSeller (Type 0/2)', @read, @tIns, @tUpd, NULL, 'Updated = expired versions';
END;
GO
CREATE PROCEDURE etl.usp_LoadFactSales @BatchID VARCHAR(10), @RunID INT
AS
BEGIN
    SET NOCOUNT ON;
    /* Latest accepted change per item in this batch, delivered orders only. */
    SELECT x.OrderID, x.OrderItemID, x.ProductID, x.SellerID, x.Price, x.Freight, x.IsTestData, o.CustomerID, o.PurchaseTimestamp
    INTO #Item
    FROM (SELECT OrderID, TRY_CONVERT(INT, OrderItemID) AS OrderItemID, ProductID, SellerID,
                 TRY_CONVERT(DECIMAL(18,2), Price) AS Price, TRY_CONVERT(DECIMAL(18,2), Freight) AS Freight, IsTestData,
                 ROW_NUMBER() OVER (PARTITION BY OrderID, OrderItemID ORDER BY ChangeSeq DESC) AS rn
          FROM stg.OrderItems WHERE BatchID = @BatchID AND RejectReason IS NULL) x
    JOIN stg.vwOrderCurrent o ON o.OrderID = x.OrderID
    WHERE x.rn = 1 AND o.OrderStatus = 'delivered';

    DECLARE @read INT, @staged INT, @ins INT, @upd INT, @note VARCHAR(300);
    SELECT @read = COUNT(*) FROM #Item;
    SELECT @staged = COUNT(*) FROM stg.OrderItems WHERE BatchID = @BatchID AND RejectReason IS NULL;
    SET @note = CONCAT('Accepted items of orders that are not delivered (excluded): ', @staged - @read);

    /* Existing source pair with a changed amount: update amounts only, all dimension keys stay. */
    UPDATE f SET ItemSalesAmount = i.Price, FreightAmount = i.Freight, LastChangedBatchID = @BatchID, UpdatedAt = SYSUTCDATETIME()
    FROM dw.FactSales f JOIN #Item i ON i.OrderID = f.OrderID AND i.OrderItemID = f.OrderItemID
    WHERE f.ItemSalesAmount <> i.Price OR f.FreightAmount <> i.Freight;
    SET @upd = @@ROWCOUNT;

    /* New source pair: look up surrogate keys. The seller version is the one valid at purchase time. */
    INSERT INTO dw.FactSales (OrderID, OrderItemID, PurchaseDateKey, ProductKey, CustomerKey, SellerKey, DeliveryLocationKey,
                              PurchaseTimestamp, ItemSalesAmount, FreightAmount, Quantity, IsTestData, InsertedBatchID, LastChangedBatchID)
    SELECT i.OrderID, i.OrderItemID, ISNULL(d.DateKey, 0), ISNULL(p.ProductKey, 0), ISNULL(c.CustomerKey, 0), ISNULL(s.SellerKey, 0),
           ISNULL(l.DeliveryLocationKey, 0), i.PurchaseTimestamp, i.Price, i.Freight, 1, i.IsTestData, @BatchID, @BatchID
    FROM #Item i
    LEFT JOIN dw.DimDate d              ON d.DateValue = CAST(i.PurchaseTimestamp AS DATE)
    LEFT JOIN dw.DimProduct p           ON p.ProductID = i.ProductID
    LEFT JOIN stg.vwCustomerCurrent sc  ON sc.CustomerID = i.CustomerID
    LEFT JOIN dw.DimCustomer c          ON c.BusinessCustomerID = sc.CustomerUniqueID
    LEFT JOIN dw.DimDeliveryLocation l  ON l.City = sc.City AND l.[State] = sc.[State]
    LEFT JOIN dw.DimSeller s            ON s.SellerID = i.SellerID AND s.ValidFrom <= i.PurchaseTimestamp AND i.PurchaseTimestamp < s.ValidTo
    WHERE NOT EXISTS (SELECT 1 FROM dw.FactSales f WHERE f.OrderID = i.OrderID AND f.OrderItemID = i.OrderItemID);
    SET @ins = @@ROWCOUNT;

    EXEC etl.usp_LogStep @RunID, 'FactSales', @read, @ins, @upd, NULL, @note;
    UPDATE etl.LoadLog SET FactInserted = @ins, FactUpdated = @upd WHERE RunID = @RunID;
END;
GO
CREATE PROCEDURE etl.usp_LoadFactFreightMonth @BatchID VARCHAR(10), @RunID INT
AS
BEGIN
    /* TRACK I. Rebuild only the product/location/month/test partitions touched by this batch.
       Delete + re-aggregate from FactSales, so a correction replaces the old total and is never added on top. */
    SET NOCOUNT ON;
    DECLARE @part INT, @del INT, @ins INT;
    SELECT DISTINCT f.ProductKey, f.DeliveryLocationKey, d.MonthStartDate, f.IsTestData
    INTO #Part
    FROM dw.FactSales f JOIN dw.DimDate d ON d.DateKey = f.PurchaseDateKey
    WHERE f.LastChangedBatchID = @BatchID;
    SET @part = @@ROWCOUNT;

    DELETE m FROM dw.FactFreightMonth m
    JOIN dw.DimDate md ON md.DateKey = m.MonthStartDateKey
    JOIN #Part p ON p.ProductKey = m.ProductKey AND p.DeliveryLocationKey = m.DeliveryLocationKey
                AND p.MonthStartDate = md.DateValue AND p.IsTestData = m.IsTestData;
    SET @del = @@ROWCOUNT;

    INSERT INTO dw.FactFreightMonth (ProductKey, DeliveryLocationKey, MonthStartDateKey, IsTestData,
                                     FreightAmount, ItemSalesAmount, ItemCount, DistinctOrderCount, LastBatchID)
    SELECT f.ProductKey, f.DeliveryLocationKey, md.DateKey, f.IsTestData,
           SUM(f.FreightAmount), SUM(f.ItemSalesAmount), SUM(f.Quantity), COUNT(DISTINCT f.OrderID), @BatchID
    FROM dw.FactSales f
    JOIN dw.DimDate d  ON d.DateKey = f.PurchaseDateKey
    JOIN dw.DimDate md ON md.DateValue = d.MonthStartDate
    JOIN #Part p ON p.ProductKey = f.ProductKey AND p.DeliveryLocationKey = f.DeliveryLocationKey
                AND p.MonthStartDate = d.MonthStartDate AND p.IsTestData = f.IsTestData
    GROUP BY f.ProductKey, f.DeliveryLocationKey, md.DateKey, f.IsTestData;
    SET @ins = @@ROWCOUNT;
    EXEC etl.usp_LogStep @RunID, 'FactFreightMonth (Track I)', @part, @ins, @del, NULL, 'Read = affected partitions, Updated = old partitions replaced';
END;
GO
CREATE PROCEDURE etl.usp_ReconcileBatch @BatchID VARCHAR(10), @RunID INT
AS
BEGIN
    /* Stops the batch (and rolls it back) when the warehouse does not agree with staging. */
    SET NOCOUNT ON;
    DECLARE @bad INT;
    SELECT @bad = COUNT(*)
    FROM (SELECT OrderID, TRY_CONVERT(INT, OrderItemID) AS OrderItemID, TRY_CONVERT(DECIMAL(18,2), Price) AS Price,
                 TRY_CONVERT(DECIMAL(18,2), Freight) AS Freight,
                 ROW_NUMBER() OVER (PARTITION BY OrderID, OrderItemID ORDER BY ChangeSeq DESC) AS rn
          FROM stg.OrderItems WHERE BatchID = @BatchID AND RejectReason IS NULL) i
    JOIN stg.vwOrderCurrent o ON o.OrderID = i.OrderID AND o.OrderStatus = 'delivered'
    LEFT JOIN dw.FactSales f  ON f.OrderID = i.OrderID AND f.OrderItemID = i.OrderItemID
    WHERE i.rn = 1 AND (f.SalesKey IS NULL OR f.ItemSalesAmount <> i.Price OR f.FreightAmount <> i.Freight);
    IF @bad > 0 THROW 50030, 'Reconciliation failed: staged delivered items differ from FactSales.', 1;

    IF EXISTS (SELECT 1 FROM dw.FactSales WHERE PurchaseDateKey = 0 OR SellerKey = 0 OR CustomerKey = 0)
        THROW 50031, 'Reconciliation failed: a fact row has an unresolved date, seller or customer.', 1;

    IF EXISTS (SELECT 1
               FROM (SELECT SUM(FreightAmount) AS F, SUM(ItemSalesAmount) AS S, SUM(Quantity)  AS Q FROM dw.FactSales) a
               CROSS JOIN (SELECT SUM(FreightAmount) AS F, SUM(ItemSalesAmount) AS S, SUM(ItemCount) AS Q FROM dw.FactFreightMonth) b
               WHERE a.F <> b.F OR a.S <> b.S OR a.Q <> b.Q)
        THROW 50032, 'Reconciliation failed: FactFreightMonth differs from FactSales.', 1;
    EXEC etl.usp_LogStep @RunID, 'Reconcile', NULL, NULL, NULL, NULL, 'Staging = FactSales = FactFreightMonth';
END;
GO
CREATE PROCEDURE etl.usp_RunBatch
    @BatchID VARCHAR(10),
    @ForceReprocess  BIT = 0,   -- 1 = really process the latest successful batch again (idempotency proof)
    @SimulateFailure BIT = 0    -- 1 = raise an error just before commit (rollback proof)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Seq INT, @Status VARCHAR(10), @RunID INT, @Attempt INT, @Err VARCHAR(2000);
    SELECT @Seq = BatchSeq, @Status = Status FROM etl.Batch WHERE BatchID = @BatchID;
    IF @Seq IS NULL THROW 50001, 'Unknown BatchID.', 1;
    IF EXISTS (SELECT 1 FROM etl.Batch WHERE BatchSeq < @Seq AND Status <> 'Succeeded')
        THROW 50002, 'An earlier batch has not succeeded yet. Run batches in order.', 1;
    IF @ForceReprocess = 1 AND EXISTS (SELECT 1 FROM etl.Batch WHERE BatchSeq > @Seq AND Status = 'Succeeded')
        THROW 50003, 'Only the latest successful batch may be reprocessed.', 1;

    SELECT @Attempt = COUNT(*) + 1 FROM etl.LoadLog WHERE BatchID = @BatchID;
    IF @Status = 'Succeeded' AND @ForceReprocess = 0
    BEGIN
        INSERT INTO etl.LoadLog (BatchID, AttemptNo, EndedAt, Status, FactInserted, FactUpdated, RowsRejected, Message)
        VALUES (@BatchID, @Attempt, SYSUTCDATETIME(), 'Skipped', 0, 0, 0, 'Already processed: safe no-op');
        RETURN;
    END;

    INSERT INTO etl.LoadLog (BatchID, AttemptNo, Status) VALUES (@BatchID, @Attempt, 'Running');
    SET @RunID = SCOPE_IDENTITY();
    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC etl.usp_PrepareBatch @BatchID;
        EXEC etl.usp_ValidateBatch @BatchID, @RunID;
        EXEC etl.usp_LoadDimensions @BatchID, @RunID;
        EXEC etl.usp_LoadFactSales @BatchID, @RunID;
        EXEC etl.usp_LoadFactFreightMonth @BatchID, @RunID;
        EXEC etl.usp_ReconcileBatch @BatchID, @RunID;
        IF @SimulateFailure = 1 THROW 50010, 'Simulated failure before commit.', 1;
        UPDATE etl.LoadLog SET Status = 'Succeeded', EndedAt = SYSUTCDATETIME(),
               RowsRejected = (SELECT COUNT(*) FROM etl.RejectedRows WHERE RunID = @RunID),
               Message = CASE WHEN @ForceReprocess = 1 THEN 'Forced replay' END
        WHERE RunID = @RunID;
        UPDATE etl.Batch SET Status = 'Succeeded', LastSuccessAt = SYSUTCDATETIME() WHERE BatchID = @BatchID;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        SET @Err = LEFT(ERROR_MESSAGE(), 2000);
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        UPDATE etl.LoadLog SET Status = 'Failed', EndedAt = SYSUTCDATETIME(), FactInserted = 0, FactUpdated = 0, Message = @Err WHERE RunID = @RunID;
        UPDATE etl.Batch SET Status = 'Failed' WHERE BatchID = @BatchID AND Status <> 'Succeeded';
        THROW;
    END CATCH;
END;
GO

/* 08 - TEST PROCEDURES: expected versus actual, stored in etl.TestResults. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE PROCEDURE etl.usp_TestLab
    @Stage VARCHAR(30), @Rows INT, @Sales DECIMAL(18,2), @Freight DECIMAL(18,2), @Versions INT, @Payments DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @r INT, @s DECIMAL(18,2), @f DECIMAL(18,2), @v INT, @p DECIMAL(18,2), @ms DECIMAL(18,2), @mf DECIMAL(18,2), @mi INT;
    SELECT @r = COUNT(*), @s = ISNULL(SUM(ItemSalesAmount),0), @f = ISNULL(SUM(FreightAmount),0) FROM dw.FactSales WHERE IsTestData = 1;
    SELECT @v = COUNT(*) FROM dw.DimSeller WHERE SellerID = 'LAB_SELLER_01';
    SELECT @p = ISNULL(SUM(PaymentValue),0) FROM stg.vwPaymentCurrent WHERE IsTestData = 1;
    SELECT @ms = ISNULL(SUM(ItemSalesAmount),0), @mf = ISNULL(SUM(FreightAmount),0), @mi = ISNULL(SUM(ItemCount),0) FROM dw.FactFreightMonth WHERE IsTestData = 1;
    EXEC etl.usp_Check @Stage, 'LAB FactSales rows', @Rows, @r;
    EXEC etl.usp_Check @Stage, 'LAB sales (BRL)', @Sales, @s;
    EXEC etl.usp_Check @Stage, 'LAB freight (BRL)', @Freight, @f;
    EXEC etl.usp_Check @Stage, 'LAB seller versions', @Versions, @v;
    EXEC etl.usp_Check @Stage, 'LAB payments (BRL)', @Payments, @p;
    EXEC etl.usp_Check @Stage, 'LAB FactFreightMonth sales', @Sales, @ms;
    EXEC etl.usp_Check @Stage, 'LAB FactFreightMonth freight', @Freight, @mf;
    EXEC etl.usp_Check @Stage, 'LAB FactFreightMonth items', @Rows, @mi;
END;
GO
CREATE PROCEDURE etl.usp_TestIntegrity @Stage VARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @a INT, @b INT, @x DECIMAL(18,2), @y DECIMAL(18,2);

    /* Source delivered population for the batches processed so far, compared with FactSales. */
    DECLARE @From DATETIME2(0), @To DATETIME2(0), @fr1 DECIMAL(18,2), @fr2 DECIMAL(18,2);
    SELECT @From = MIN(RangeStart), @To = MAX(RangeEnd) FROM etl.Batch WHERE Status = 'Succeeded';
    SELECT @a = COUNT(*), @x = SUM(TRY_CONVERT(DECIMAL(18,2), i.price)),
           @fr1 = SUM(TRY_CONVERT(DECIMAL(18,2), REPLACE(i.freight_value, CHAR(13), '')))
    FROM src.order_items i JOIN src.orders o ON o.order_id = i.order_id
    WHERE o.order_status = 'delivered' AND TRY_CONVERT(DATETIME2(0), o.order_purchase_timestamp) >= @From
      AND TRY_CONVERT(DATETIME2(0), o.order_purchase_timestamp) < @To;
    SELECT @b = COUNT(*), @y = SUM(ItemSalesAmount), @fr2 = SUM(FreightAmount) FROM dw.FactSales WHERE IsTestData = 0;
    EXEC etl.usp_Check @Stage, 'Real data: source delivered items = FactSales rows', @a, @b;
    EXEC etl.usp_Check @Stage, 'Real data: source sales = FactSales sales', @x, @y;
    EXEC etl.usp_Check @Stage, 'Real data: source freight = FactSales freight', @fr1, @fr2;

    SELECT @x = SUM(FreightAmount), @y = SUM(ItemSalesAmount), @a = SUM(ItemCount) FROM dw.FactFreightMonth WHERE IsTestData = 0;
    EXEC etl.usp_Check @Stage, 'Real data: FactFreightMonth freight = FactSales freight', @fr2, @x;
    EXEC etl.usp_Check @Stage, 'Real data: FactFreightMonth items = FactSales rows', @b, @a;

    SELECT @a = COUNT(*) FROM (SELECT OrderID, OrderItemID FROM dw.FactSales GROUP BY OrderID, OrderItemID HAVING COUNT(*) > 1) q;
    EXEC etl.usp_Check @Stage, 'Duplicate source pairs in FactSales', 0, @a;

    SELECT @a = COUNT(*) FROM dw.FactSales f
    LEFT JOIN dw.DimDate d ON d.DateKey = f.PurchaseDateKey
    LEFT JOIN dw.DimProduct p ON p.ProductKey = f.ProductKey
    LEFT JOIN dw.DimCustomer c ON c.CustomerKey = f.CustomerKey
    LEFT JOIN dw.DimSeller s ON s.SellerKey = f.SellerKey
    LEFT JOIN dw.DimDeliveryLocation l ON l.DeliveryLocationKey = f.DeliveryLocationKey
    WHERE d.DateKey IS NULL OR p.ProductKey IS NULL OR c.CustomerKey IS NULL OR s.SellerKey IS NULL OR l.DeliveryLocationKey IS NULL;
    EXEC etl.usp_Check @Stage, 'Orphan fact rows', 0, @a;

    SELECT @a = COUNT(*) FROM dw.FactSales WHERE PurchaseDateKey = 0 OR ProductKey = 0 OR CustomerKey = 0 OR SellerKey = 0 OR DeliveryLocationKey = 0;
    EXEC etl.usp_Check @Stage, 'Fact rows using an unknown member', 0, @a;

    SELECT @a = COUNT(*) FROM (SELECT SellerID FROM dw.DimSeller GROUP BY SellerID HAVING SUM(CAST(IsCurrent AS INT)) <> 1) q;
    EXEC etl.usp_Check @Stage, 'Sellers without exactly one current row', 0, @a;

    SELECT @a = COUNT(*) FROM dw.DimSeller a JOIN dw.DimSeller b
        ON a.SellerID = b.SellerID AND a.SellerKey < b.SellerKey AND a.ValidFrom < b.ValidTo AND b.ValidFrom < a.ValidTo;
    EXEC etl.usp_Check @Stage, 'Overlapping seller periods', 0, @a;

    SELECT @a = COUNT(*) FROM dw.FactSales f JOIN dw.DimSeller s ON s.SellerKey = f.SellerKey
    WHERE NOT (s.ValidFrom <= f.PurchaseTimestamp AND f.PurchaseTimestamp < s.ValidTo);
    EXEC etl.usp_Check @Stage, 'Facts linked to a seller version not valid at purchase', 0, @a;

    /* Star and snowflake must give the same sales for every category. */
    SELECT @a = COUNT(*) FROM (
        SELECT p.CategoryLabelEN AS L, SUM(f.ItemSalesAmount) AS S FROM dw.FactSales f JOIN dw.DimProduct p ON p.ProductKey = f.ProductKey GROUP BY p.CategoryLabelEN) st
    FULL JOIN (
        SELECT c.CategoryLabelEN AS L, SUM(v.ItemSalesAmount) AS S FROM sf.vwSales v JOIN sf.DimCategory c ON c.CategoryKey = v.CategoryKey GROUP BY c.CategoryLabelEN) sn
        ON sn.L = st.L
    WHERE st.L IS NULL OR sn.L IS NULL OR st.S <> sn.S;
    EXEC etl.usp_Check @Stage, 'Categories where star and snowflake disagree', 0, @a;
END;
GO

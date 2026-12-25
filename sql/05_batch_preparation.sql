/* 05 - STAGING + BATCH PREPARATION
   Rebuilds the same input for a batch every time: real rows from src plus the LAB rows of the brief.
   Business values stay text in stg; validation converts them. RejectReason is filled by etl.usp_ValidateBatch. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE TABLE stg.Orders (
    BatchID VARCHAR(10) NOT NULL, OrderID VARCHAR(64) NOT NULL, ChangeSeq INT NOT NULL, Operation VARCHAR(10) NOT NULL,
    CustomerID VARCHAR(64), OrderStatus VARCHAR(30), PurchaseTS VARCHAR(40), ApprovedTS VARCHAR(40),
    CarrierTS VARCHAR(40), DeliveredTS VARCHAR(40), EstimatedTS VARCHAR(40), IsTestData BIT NOT NULL,
    RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Orders PRIMARY KEY (OrderID, BatchID, ChangeSeq));
CREATE TABLE stg.OrderItems (
    BatchID VARCHAR(10) NOT NULL, OrderID VARCHAR(64) NOT NULL, OrderItemID VARCHAR(20) NOT NULL, ChangeSeq INT NOT NULL,
    Operation VARCHAR(10) NOT NULL, ProductID VARCHAR(64), SellerID VARCHAR(64), ShippingLimitTS VARCHAR(40),
    Price VARCHAR(40), Freight VARCHAR(40), IsTestData BIT NOT NULL,
    RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_OrderItems PRIMARY KEY (OrderID, OrderItemID, BatchID, ChangeSeq));
CREATE TABLE stg.Customers (
    BatchID VARCHAR(10) NOT NULL, CustomerID VARCHAR(64) NOT NULL, ChangeSeq INT NOT NULL, Operation VARCHAR(10) NOT NULL,
    CustomerUniqueID VARCHAR(64), City VARCHAR(200), [State] VARCHAR(20), IsTestData BIT NOT NULL,
    RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Customers PRIMARY KEY (CustomerID, BatchID, ChangeSeq));
CREATE TABLE stg.Products (
    BatchID VARCHAR(10) NOT NULL, ProductID VARCHAR(64) NOT NULL, ChangeSeq INT NOT NULL, Operation VARCHAR(10) NOT NULL,
    CategoryCode VARCHAR(100), WeightG VARCHAR(20), LengthCm VARCHAR(20), HeightCm VARCHAR(20), WidthCm VARCHAR(20),
    IsTestData BIT NOT NULL, RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Products PRIMARY KEY (ProductID, BatchID, ChangeSeq));
CREATE TABLE stg.CategoryLabels (
    BatchID VARCHAR(10) NOT NULL, CategoryCode VARCHAR(100) NOT NULL, ChangeSeq INT NOT NULL, Operation VARCHAR(10) NOT NULL,
    LabelEN VARCHAR(100), IsTestData BIT NOT NULL, RejectReason VARCHAR(200) NULL,
    ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_CategoryLabels PRIMARY KEY (CategoryCode, BatchID, ChangeSeq));
CREATE TABLE stg.Sellers (
    BatchID VARCHAR(10) NOT NULL, SellerID VARCHAR(64) NOT NULL, ChangeSeq INT NOT NULL, Operation VARCHAR(10) NOT NULL,
    City VARCHAR(200), [State] VARCHAR(20), OriginalSellerState VARCHAR(20), EffectiveFrom DATETIME2(0) NOT NULL,
    IsTestData BIT NOT NULL, RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Sellers PRIMARY KEY (SellerID, BatchID, ChangeSeq));
CREATE TABLE stg.Payments (
    BatchID VARCHAR(10) NOT NULL, OrderID VARCHAR(64) NOT NULL, PaymentSequential VARCHAR(20) NOT NULL, ChangeSeq INT NOT NULL,
    Operation VARCHAR(10) NOT NULL, PaymentType VARCHAR(30), Installments VARCHAR(20), PaymentValue VARCHAR(40),
    IsTestData BIT NOT NULL, RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Payments PRIMARY KEY (OrderID, PaymentSequential, BatchID, ChangeSeq));
CREATE TABLE stg.Reviews (
    BatchID VARCHAR(10) NOT NULL, ReviewID VARCHAR(64) NOT NULL, OrderID VARCHAR(64) NOT NULL, ChangeSeq INT NOT NULL,
    Operation VARCHAR(10) NOT NULL, Score VARCHAR(20), CreatedTS VARCHAR(40), AnsweredTS VARCHAR(40),
    IsTestData BIT NOT NULL, RejectReason VARCHAR(200) NULL, ReceivedAt DATETIME2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_stg_Reviews PRIMARY KEY (ReviewID, OrderID, BatchID, ChangeSeq));
GO
/* Batch manifest: every staged record with its operation, change sequence and effective time. */
CREATE VIEW stg.vwBatchManifest AS
SELECT BatchID, 'order' AS RecordType, OrderID AS SourceKey, Operation, ChangeSeq, TRY_CONVERT(DATETIME2(0), PurchaseTS) AS EffectiveTime,
       CAST('status=' + ISNULL(OrderStatus,'') AS VARCHAR(400)) AS KeyValues, IsTestData FROM stg.Orders
UNION ALL SELECT BatchID, 'order_item', OrderID + '|' + OrderItemID, Operation, ChangeSeq, NULL,
       'price=' + ISNULL(Price,'') + '; freight=' + ISNULL(Freight,'') + '; product=' + ISNULL(ProductID,''), IsTestData FROM stg.OrderItems
UNION ALL SELECT BatchID, 'customer', CustomerID, Operation, ChangeSeq, NULL,
       'unique_id=' + ISNULL(CustomerUniqueID,'') + '; ' + ISNULL(City,'') + '/' + ISNULL([State],''), IsTestData FROM stg.Customers
UNION ALL SELECT BatchID, 'product', ProductID, Operation, ChangeSeq, NULL,
       'category=' + ISNULL(CategoryCode,'') + '; weight_g=' + ISNULL(WeightG,''), IsTestData FROM stg.Products
UNION ALL SELECT BatchID, 'category_label', CategoryCode, Operation, ChangeSeq, NULL, 'label=' + ISNULL(LabelEN,''), IsTestData FROM stg.CategoryLabels
UNION ALL SELECT BatchID, 'seller', SellerID, Operation, ChangeSeq, EffectiveFrom,
       ISNULL(City,'') + '/' + ISNULL([State],'') + '; original_state=' + ISNULL(OriginalSellerState,''), IsTestData FROM stg.Sellers
UNION ALL SELECT BatchID, 'payment', OrderID + '|' + PaymentSequential, Operation, ChangeSeq, NULL,
       'type=' + ISNULL(PaymentType,'') + '; value=' + ISNULL(PaymentValue,''), IsTestData FROM stg.Payments
UNION ALL SELECT BatchID, 'review', ReviewID + '|' + OrderID, Operation, ChangeSeq, TRY_CONVERT(DATETIME2(0), CreatedTS),
       'score=' + ISNULL(Score,''), IsTestData FROM stg.Reviews;
GO
CREATE PROCEDURE etl.usp_PrepareBatch @BatchID VARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @From DATETIME2(0), @To DATETIME2(0);
    SELECT @From = RangeStart, @To = RangeEnd FROM etl.Batch WHERE BatchID = @BatchID;

    DELETE FROM stg.Orders         WHERE BatchID = @BatchID;
    DELETE FROM stg.OrderItems     WHERE BatchID = @BatchID;
    DELETE FROM stg.Customers      WHERE BatchID = @BatchID;
    DELETE FROM stg.Products       WHERE BatchID = @BatchID;
    DELETE FROM stg.CategoryLabels WHERE BatchID = @BatchID;
    DELETE FROM stg.Sellers        WHERE BatchID = @BatchID;
    DELETE FROM stg.Payments       WHERE BatchID = @BatchID;
    DELETE FROM stg.Reviews        WHERE BatchID = @BatchID;

    /* ---------- real Olist rows: half-open purchase range ----------
       ChangeSeq = ROW_NUMBER per source key, so a duplicated source key is kept visible (ChangeSeq 2, 3...). */
    IF @From IS NOT NULL
    BEGIN
        INSERT INTO stg.Orders (BatchID, OrderID, ChangeSeq, Operation, CustomerID, OrderStatus, PurchaseTS, ApprovedTS, CarrierTS, DeliveredTS, EstimatedTS, IsTestData)
        SELECT @BatchID, order_id, ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY order_purchase_timestamp), 'insert',
               customer_id, order_status, order_purchase_timestamp, order_approved_at, order_delivered_carrier_date,
               order_delivered_customer_date, REPLACE(order_estimated_delivery_date, CHAR(13), ''), 0
        FROM src.orders
        WHERE TRY_CONVERT(DATETIME2(0), order_purchase_timestamp) >= @From
          AND TRY_CONVERT(DATETIME2(0), order_purchase_timestamp) <  @To;

        INSERT INTO stg.OrderItems (BatchID, OrderID, OrderItemID, ChangeSeq, Operation, ProductID, SellerID, ShippingLimitTS, Price, Freight, IsTestData)
        SELECT @BatchID, i.order_id, i.order_item_id, ROW_NUMBER() OVER (PARTITION BY i.order_id, i.order_item_id ORDER BY i.product_id), 'insert',
               i.product_id, i.seller_id, i.shipping_limit_date, i.price, REPLACE(i.freight_value, CHAR(13), ''), 0
        FROM src.order_items i
        WHERE EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = i.order_id AND o.BatchID = @BatchID);

        INSERT INTO stg.Customers (BatchID, CustomerID, ChangeSeq, Operation, CustomerUniqueID, City, [State], IsTestData)
        SELECT @BatchID, c.customer_id, ROW_NUMBER() OVER (PARTITION BY c.customer_id ORDER BY c.customer_unique_id), 'insert',
               c.customer_unique_id, c.customer_city, REPLACE(c.customer_state, CHAR(13), ''), 0
        FROM src.customers c
        WHERE EXISTS (SELECT 1 FROM stg.Orders o WHERE o.CustomerID = c.customer_id AND o.BatchID = @BatchID);

        INSERT INTO stg.Products (BatchID, ProductID, ChangeSeq, Operation, CategoryCode, WeightG, LengthCm, HeightCm, WidthCm, IsTestData)
        SELECT @BatchID, p.product_id, ROW_NUMBER() OVER (PARTITION BY p.product_id ORDER BY p.product_category_name), 'insert',
               p.product_category_name, p.product_weight_g, p.product_length_cm, p.product_height_cm,
               REPLACE(p.product_width_cm, CHAR(13), ''), 0
        FROM src.products p
        WHERE EXISTS (SELECT 1 FROM stg.OrderItems i WHERE i.ProductID = p.product_id AND i.BatchID = @BatchID);

        INSERT INTO stg.CategoryLabels (BatchID, CategoryCode, ChangeSeq, Operation, LabelEN, IsTestData)
        SELECT @BatchID, t.product_category_name, ROW_NUMBER() OVER (PARTITION BY t.product_category_name ORDER BY t.product_category_name_english), 'insert',
               REPLACE(t.product_category_name_english, CHAR(13), ''), 0
        FROM src.category_translation t
        WHERE EXISTS (SELECT 1 FROM stg.Products p WHERE p.CategoryCode = t.product_category_name AND p.BatchID = @BatchID);

        /* B1 sellers start on 2017-01-01 (teaching baseline). A seller first seen later starts at the
           earliest purchase that references it in the incoming batch. */
        INSERT INTO stg.Sellers (BatchID, SellerID, ChangeSeq, Operation, City, [State], OriginalSellerState, EffectiveFrom, IsTestData)
        SELECT @BatchID, s.seller_id, ROW_NUMBER() OVER (PARTITION BY s.seller_id ORDER BY s.seller_city), 'insert',
               s.seller_city, REPLACE(s.seller_state, CHAR(13), ''), REPLACE(s.seller_state, CHAR(13), ''),
               CASE WHEN @BatchID = 'B1' THEN @From ELSE x.FirstPurchase END, 0
        FROM src.sellers s
        JOIN (SELECT i.SellerID, MIN(TRY_CONVERT(DATETIME2(0), o.PurchaseTS)) AS FirstPurchase
              FROM stg.OrderItems i
              JOIN stg.Orders o ON o.OrderID = i.OrderID AND o.BatchID = i.BatchID
              WHERE i.BatchID = @BatchID
              GROUP BY i.SellerID) x ON x.SellerID = s.seller_id;

        INSERT INTO stg.Payments (BatchID, OrderID, PaymentSequential, ChangeSeq, Operation, PaymentType, Installments, PaymentValue, IsTestData)
        SELECT @BatchID, p.order_id, p.payment_sequential, ROW_NUMBER() OVER (PARTITION BY p.order_id, p.payment_sequential ORDER BY p.payment_type), 'insert',
               p.payment_type, p.payment_installments, REPLACE(p.payment_value, CHAR(13), ''), 0
        FROM src.order_payments p
        WHERE EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = p.order_id AND o.BatchID = @BatchID);

        INSERT INTO stg.Reviews (BatchID, ReviewID, OrderID, ChangeSeq, Operation, Score, CreatedTS, AnsweredTS, IsTestData)
        SELECT @BatchID, r.review_id, r.order_id, ROW_NUMBER() OVER (PARTITION BY r.review_id, r.order_id ORDER BY r.review_answer_timestamp), 'insert',
               r.review_score, r.review_creation_date, REPLACE(r.review_answer_timestamp, CHAR(13), ''), 0
        FROM src.order_reviews r
        WHERE EXISTS (SELECT 1 FROM stg.Orders o WHERE o.OrderID = r.order_id AND o.BatchID = @BatchID);
    END;

    /* ---------- fictional LAB rows (page 8 of the brief), IsTestData = 1 ---------- */
    DECLARE @L TABLE (BatchID VARCHAR(10), N CHAR(2), Purchase DATETIME2(0), ProductID VARCHAR(64),
                      Price DECIMAL(18,2), Freight DECIMAL(18,2), Score INT, EstDays INT);
    INSERT INTO @L VALUES
        ('B1', '01', '2017-06-10 10:00:00', 'LAB_PRODUCT_01', 100, 10, 4, 6),
        ('B2', '02', '2018-02-10 10:00:00', 'LAB_PRODUCT_02', 200, 20, 2, 4),
        ('B3', '03', '2017-11-10 10:00:00', 'LAB_PRODUCT_01', 300, 30, 5, 6);

    INSERT INTO stg.Orders (BatchID, OrderID, ChangeSeq, Operation, CustomerID, OrderStatus, PurchaseTS, ApprovedTS, CarrierTS, DeliveredTS, EstimatedTS, IsTestData)
    SELECT BatchID, 'LAB_ORDER_' + N, 1, 'insert', 'LAB_CUST_' + N, 'delivered',
           CONVERT(VARCHAR(19), Purchase, 120), CONVERT(VARCHAR(19), DATEADD(HOUR, 1, Purchase), 120),
           CONVERT(VARCHAR(19), DATEADD(DAY, 1, Purchase), 120), CONVERT(VARCHAR(19), DATEADD(DAY, 5, Purchase), 120),
           CONVERT(VARCHAR(19), DATEADD(DAY, EstDays, Purchase), 120), 1
    FROM @L WHERE BatchID = @BatchID;

    INSERT INTO stg.OrderItems (BatchID, OrderID, OrderItemID, ChangeSeq, Operation, ProductID, SellerID, Price, Freight, IsTestData)
    SELECT BatchID, 'LAB_ORDER_' + N, '1', 1, 'insert', ProductID, 'LAB_SELLER_01',
           CAST(Price AS VARCHAR(40)), CAST(Freight AS VARCHAR(40)), 1
    FROM @L WHERE BatchID = @BatchID;

    INSERT INTO stg.Customers (BatchID, CustomerID, ChangeSeq, Operation, CustomerUniqueID, City, [State], IsTestData)
    SELECT BatchID, 'LAB_CUST_' + N, 1, 'insert', 'LAB_CUSTOMER_01', 'sao paulo', 'SP', 1 FROM @L WHERE BatchID = @BatchID;

    INSERT INTO stg.Payments (BatchID, OrderID, PaymentSequential, ChangeSeq, Operation, PaymentType, Installments, PaymentValue, IsTestData)
    SELECT BatchID, 'LAB_ORDER_' + N, '1', 1, 'insert', 'credit_card', '1', CAST(Price + Freight AS VARCHAR(40)), 1 FROM @L WHERE BatchID = @BatchID;

    INSERT INTO stg.Reviews (BatchID, ReviewID, OrderID, ChangeSeq, Operation, Score, CreatedTS, AnsweredTS, IsTestData)
    SELECT BatchID, 'LAB_REVIEW_' + N, 'LAB_ORDER_' + N, 1, 'insert', CAST(Score AS VARCHAR(20)),
           CONVERT(VARCHAR(19), DATEADD(DAY, 6, Purchase), 120), CONVERT(VARCHAR(19), DATEADD(DAY, 6, Purchase), 120), 1
    FROM @L WHERE BatchID = @BatchID;

    IF @BatchID = 'B1'
    BEGIN
        INSERT INTO stg.Products (BatchID, ProductID, ChangeSeq, Operation, CategoryCode, WeightG, LengthCm, HeightCm, WidthCm, IsTestData)
        VALUES ('B1', 'LAB_PRODUCT_01', 1, 'insert', 'lab_training', '1000', '10', '10', '10', 1);
        INSERT INTO stg.CategoryLabels (BatchID, CategoryCode, ChangeSeq, Operation, LabelEN, IsTestData)
        VALUES ('B1', 'lab_training', 1, 'insert', 'Traning', 1);          -- misspelled on purpose
        INSERT INTO stg.Sellers (BatchID, SellerID, ChangeSeq, Operation, City, [State], OriginalSellerState, EffectiveFrom, IsTestData)
        VALUES ('B1', 'LAB_SELLER_01', 1, 'insert', 'sao paulo', 'SP', 'SP', '2017-01-01', 1);
    END;
    IF @BatchID = 'B2'
    BEGIN
        INSERT INTO stg.Products (BatchID, ProductID, ChangeSeq, Operation, CategoryCode, WeightG, LengthCm, HeightCm, WidthCm, IsTestData)
        VALUES ('B2', 'LAB_PRODUCT_02', 1, 'insert', 'lab_training', '2000', '10', '10', '10', 1);
        INSERT INTO stg.CategoryLabels (BatchID, CategoryCode, ChangeSeq, Operation, LabelEN, IsTestData)
        VALUES ('B2', 'lab_training', 1, 'update', 'Training', 1);         -- Type 1 correction
        INSERT INTO stg.Sellers (BatchID, SellerID, ChangeSeq, Operation, City, [State], OriginalSellerState, EffectiveFrom, IsTestData)
        VALUES ('B2', 'LAB_SELLER_01', 1, 'update', 'rio de janeiro', 'RJ', 'RJ', '2018-01-01', 1);  -- Type 2 + Type 0 attempt
    END;
    IF @BatchID = 'B3'
    BEGIN   -- correction of an order that was loaded in B1
        INSERT INTO stg.OrderItems (BatchID, OrderID, OrderItemID, ChangeSeq, Operation, ProductID, SellerID, Price, Freight, IsTestData)
        VALUES ('B3', 'LAB_ORDER_01', '1', 1, 'update', 'LAB_PRODUCT_01', 'LAB_SELLER_01', '110.00', '10.00', 1);
        INSERT INTO stg.Payments (BatchID, OrderID, PaymentSequential, ChangeSeq, Operation, PaymentType, Installments, PaymentValue, IsTestData)
        VALUES ('B3', 'LAB_ORDER_01', '1', 1, 'update', 'credit_card', '1', '120.00', 1);
    END;
    IF @BatchID = 'X1'
    BEGIN   -- Track I test
        INSERT INTO stg.OrderItems (BatchID, OrderID, OrderItemID, ChangeSeq, Operation, ProductID, SellerID, Price, Freight, IsTestData)
        VALUES ('X1', 'LAB_ORDER_03', '1', 1, 'update', 'LAB_PRODUCT_01', 'LAB_SELLER_01', '300.00', '45.00', 1);
        INSERT INTO stg.Payments (BatchID, OrderID, PaymentSequential, ChangeSeq, Operation, PaymentType, Installments, PaymentValue, IsTestData)
        VALUES ('X1', 'LAB_ORDER_03', '1', 1, 'update', 'credit_card', '1', '345.00', 1);
    END;
END;
GO
/* Latest accepted version of each order, order-customer and payment across all received batches. */
CREATE VIEW stg.vwOrderCurrent AS
SELECT OrderID, CustomerID, OrderStatus, PurchaseTimestamp FROM (
    SELECT o.OrderID, o.CustomerID, o.OrderStatus, TRY_CONVERT(DATETIME2(0), o.PurchaseTS) AS PurchaseTimestamp,
           ROW_NUMBER() OVER (PARTITION BY o.OrderID ORDER BY b.BatchSeq DESC, o.ChangeSeq DESC) AS rn
    FROM stg.Orders o JOIN etl.Batch b ON b.BatchID = o.BatchID
    WHERE o.RejectReason IS NULL) x
WHERE rn = 1;
GO
CREATE VIEW stg.vwCustomerCurrent AS
SELECT CustomerID, CustomerUniqueID, City, [State] FROM (
    SELECT c.CustomerID, c.CustomerUniqueID, LOWER(LTRIM(RTRIM(c.City))) AS City, UPPER(LTRIM(RTRIM(c.[State]))) AS [State],
           ROW_NUMBER() OVER (PARTITION BY c.CustomerID ORDER BY b.BatchSeq DESC, c.ChangeSeq DESC) AS rn
    FROM stg.Customers c JOIN etl.Batch b ON b.BatchID = c.BatchID
    WHERE c.RejectReason IS NULL) x
WHERE rn = 1;
GO
CREATE VIEW stg.vwPaymentCurrent AS
SELECT OrderID, PaymentSequential, PaymentType, PaymentValue, IsTestData FROM (
    SELECT p.OrderID, p.PaymentSequential, p.PaymentType, TRY_CONVERT(DECIMAL(18,2), p.PaymentValue) AS PaymentValue, p.IsTestData,
           ROW_NUMBER() OVER (PARTITION BY p.OrderID, p.PaymentSequential ORDER BY b.BatchSeq DESC, p.ChangeSeq DESC) AS rn
    FROM stg.Payments p JOIN etl.Batch b ON b.BatchID = p.BatchID
    WHERE p.RejectReason IS NULL) x
WHERE rn = 1;
GO

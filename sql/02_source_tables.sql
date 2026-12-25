/* 02 - SOURCE: text copies of the eight CSV files and the import procedure.
   Everything is text here; types are converted later, so the import never alters a value. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE TABLE src.customers (
    customer_id VARCHAR(64), customer_unique_id VARCHAR(64), customer_zip_code_prefix VARCHAR(20),
    customer_city VARCHAR(200), customer_state VARCHAR(20));
CREATE TABLE src.orders (
    order_id VARCHAR(64), customer_id VARCHAR(64), order_status VARCHAR(30),
    order_purchase_timestamp VARCHAR(40), order_approved_at VARCHAR(40),
    order_delivered_carrier_date VARCHAR(40), order_delivered_customer_date VARCHAR(40),
    order_estimated_delivery_date VARCHAR(40));
CREATE TABLE src.order_items (
    order_id VARCHAR(64), order_item_id VARCHAR(20), product_id VARCHAR(64), seller_id VARCHAR(64),
    shipping_limit_date VARCHAR(40), price VARCHAR(40), freight_value VARCHAR(40));
CREATE TABLE src.products (
    product_id VARCHAR(64), product_category_name VARCHAR(100), product_name_lenght VARCHAR(20),
    product_description_lenght VARCHAR(20), product_photos_qty VARCHAR(20), product_weight_g VARCHAR(20),
    product_length_cm VARCHAR(20), product_height_cm VARCHAR(20), product_width_cm VARCHAR(20));
CREATE TABLE src.sellers (
    seller_id VARCHAR(64), seller_zip_code_prefix VARCHAR(20), seller_city VARCHAR(200), seller_state VARCHAR(20));
CREATE TABLE src.order_payments (
    order_id VARCHAR(64), payment_sequential VARCHAR(20), payment_type VARCHAR(30),
    payment_installments VARCHAR(20), payment_value VARCHAR(40));
CREATE TABLE src.order_reviews (
    review_id VARCHAR(64), order_id VARCHAR(64), review_score VARCHAR(20), review_comment_title VARCHAR(400),
    review_comment_message VARCHAR(4000), review_creation_date VARCHAR(40), review_answer_timestamp VARCHAR(40));
CREATE TABLE src.category_translation (
    product_category_name VARCHAR(100), product_category_name_english VARCHAR(100));
GO
CREATE PROCEDURE etl.usp_ImportSource @DataPath NVARCHAR(400)
AS
BEGIN
    /* @DataPath is a folder that the SQL Server service account can read, for example C:\olist */
    SET NOCOUNT ON;
    IF RIGHT(@DataPath, 1) NOT IN (N'\', N'/')
        SET @DataPath = @DataPath + CASE WHEN @DataPath LIKE N'%/%' THEN N'/' ELSE N'\' END;

    DECLARE @f TABLE (n INT IDENTITY(1,1), TableName SYSNAME, FileName NVARCHAR(100));
    INSERT INTO @f (TableName, FileName) VALUES
        (N'customers',            N'olist_customers_dataset.csv'),
        (N'orders',               N'olist_orders_dataset.csv'),
        (N'order_items',          N'olist_order_items_dataset.csv'),
        (N'products',             N'olist_products_dataset.csv'),
        (N'sellers',              N'olist_sellers_dataset.csv'),
        (N'order_payments',       N'olist_order_payments_dataset.csv'),
        (N'order_reviews',        N'olist_order_reviews_dataset.csv'),
        (N'category_translation', N'product_category_name_translation.csv');

    DECLARE @i INT = 1, @t SYSNAME, @file NVARCHAR(100), @sql NVARCHAR(MAX), @run NVARCHAR(MAX);
    WHILE @i <= 8
    BEGIN
        SELECT @t = TableName, @file = FileName FROM @f WHERE n = @i;
        SET @sql = N'TRUNCATE TABLE src.' + QUOTENAME(@t) + N';
            BULK INSERT src.' + QUOTENAME(@t) + N'
            FROM ''' + REPLACE(@DataPath + @file, N'''', N'''''') + N'''
            WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDQUOTE = ''"'', FIELDTERMINATOR = '','',
                  ROWTERMINATOR = ''@EOL'', CODEPAGE = ''RAW'', TABLOCK);';
        /* The reviews file ends its lines with CR+LF, the others with LF. Try LF first, then CR+LF. */
        SET @run = REPLACE(@sql, N'@EOL', N'0x0a');
        BEGIN TRY
            EXEC sys.sp_executesql @run;
        END TRY
        BEGIN CATCH
            SET @run = REPLACE(@sql, N'@EOL', N'0x0d0a');
            EXEC sys.sp_executesql @run;
        END CATCH;
        SET @i += 1;
    END;

    SELECT 'customers' AS SourceTable, COUNT(*) AS ImportedRows FROM src.customers
    UNION ALL SELECT 'orders', COUNT(*) FROM src.orders
    UNION ALL SELECT 'order_items', COUNT(*) FROM src.order_items
    UNION ALL SELECT 'products', COUNT(*) FROM src.products
    UNION ALL SELECT 'sellers', COUNT(*) FROM src.sellers
    UNION ALL SELECT 'order_payments', COUNT(*) FROM src.order_payments
    UNION ALL SELECT 'order_reviews', COUNT(*) FROM src.order_reviews
    UNION ALL SELECT 'category_translation', COUNT(*) FROM src.category_translation;
END;
GO

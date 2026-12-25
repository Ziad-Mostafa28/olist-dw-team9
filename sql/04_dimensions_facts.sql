/* 04 - WAREHOUSE: five dimensions, FactSales, and the Track I fact table. Key 0 = unknown member. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE TABLE dw.DimDate (
    DateKey        INT         NOT NULL CONSTRAINT PK_DimDate PRIMARY KEY,   -- YYYYMMDD, 0 = unknown
    DateValue      DATE        NULL,
    [Day]          TINYINT     NULL,
    [Month]        TINYINT     NULL,
    [Quarter]      TINYINT     NULL,
    [Year]         SMALLINT    NULL,
    MonthStartDate DATE        NULL
);
CREATE UNIQUE INDEX UX_DimDate_Value ON dw.DimDate(DateValue) WHERE DateValue IS NOT NULL;

INSERT INTO dw.DimDate (DateKey) VALUES (0);
/* 2016-2020 covers purchases, deliveries, reviews and the latest shipping limit (April 2020). */
WITH d AS (SELECT CAST('2016-01-01' AS DATE) AS dt
           UNION ALL SELECT DATEADD(DAY, 1, dt) FROM d WHERE dt < '2020-12-31')
INSERT INTO dw.DimDate (DateKey, DateValue, [Day], [Month], [Quarter], [Year], MonthStartDate)
SELECT YEAR(dt)*10000 + MONTH(dt)*100 + DAY(dt), dt, DAY(dt), MONTH(dt), DATEPART(QUARTER, dt), YEAR(dt),
       DATEFROMPARTS(YEAR(dt), MONTH(dt), 1)
FROM d OPTION (MAXRECURSION 0);

CREATE TABLE dw.DimProduct (
    ProductKey      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimProduct PRIMARY KEY,
    ProductID       VARCHAR(64)  NOT NULL CONSTRAINT UQ_DimProduct_ID UNIQUE,
    CategoryCode    VARCHAR(100) NOT NULL,
    CategoryLabelEN VARCHAR(100) NOT NULL,   -- SCD Type 1
    WeightG         INT NULL,
    LengthCm        INT NULL,
    HeightCm        INT NULL,
    WidthCm         INT NULL,
    BatchID         VARCHAR(10)  NOT NULL,
    LoadedAt        DATETIME2(0) NOT NULL CONSTRAINT DF_DimProduct_Loaded DEFAULT SYSUTCDATETIME(),
    UpdatedAt       DATETIME2(0) NULL
);
SET IDENTITY_INSERT dw.DimProduct ON;
INSERT INTO dw.DimProduct (ProductKey, ProductID, CategoryCode, CategoryLabelEN, BatchID)
VALUES (0, 'UNKNOWN', 'unknown', 'Unknown', 'INIT');
SET IDENTITY_INSERT dw.DimProduct OFF;

CREATE TABLE dw.DimCustomer (
    CustomerKey        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCustomer PRIMARY KEY,
    BusinessCustomerID VARCHAR(64)  NOT NULL CONSTRAINT UQ_DimCustomer_ID UNIQUE,   -- customer_unique_id
    BatchID            VARCHAR(10)  NOT NULL,
    LoadedAt           DATETIME2(0) NOT NULL CONSTRAINT DF_DimCustomer_Loaded DEFAULT SYSUTCDATETIME()
);
SET IDENTITY_INSERT dw.DimCustomer ON;
INSERT INTO dw.DimCustomer (CustomerKey, BusinessCustomerID, BatchID) VALUES (0, 'UNKNOWN', 'INIT');
SET IDENTITY_INSERT dw.DimCustomer OFF;

CREATE TABLE dw.DimSeller (
    SellerKey           INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimSeller PRIMARY KEY,  -- one VERSION
    SellerID            VARCHAR(64)  NOT NULL,
    City                VARCHAR(200) NOT NULL,   -- SCD Type 2
    [State]             VARCHAR(20)  NOT NULL,   -- SCD Type 2
    OriginalSellerState VARCHAR(20)  NOT NULL,   -- SCD Type 0
    ValidFrom           DATETIME2(0) NOT NULL,   -- inclusive
    ValidTo             DATETIME2(0) NOT NULL,   -- exclusive
    IsCurrent           BIT          NOT NULL,
    BatchID             VARCHAR(10)  NOT NULL,   -- load audit, separate from the effective dates
    LoadedAt            DATETIME2(0) NOT NULL CONSTRAINT DF_DimSeller_Loaded DEFAULT SYSUTCDATETIME(),
    CONSTRAINT UQ_DimSeller_Version UNIQUE (SellerID, ValidFrom),
    CONSTRAINT CK_DimSeller_Period  CHECK (ValidFrom < ValidTo),
    CONSTRAINT CK_DimSeller_Current CHECK ((IsCurrent = 1 AND ValidTo  = '9999-12-31')
                                        OR (IsCurrent = 0 AND ValidTo <> '9999-12-31'))
);
CREATE UNIQUE INDEX UX_DimSeller_OneCurrent ON dw.DimSeller(SellerID) WHERE IsCurrent = 1;
SET IDENTITY_INSERT dw.DimSeller ON;
INSERT INTO dw.DimSeller (SellerKey, SellerID, City, [State], OriginalSellerState, ValidFrom, ValidTo, IsCurrent, BatchID)
VALUES (0, 'UNKNOWN', 'unknown', 'NA', 'NA', '1900-01-01', '9999-12-31', 1, 'INIT');
SET IDENTITY_INSERT dw.DimSeller OFF;

CREATE TABLE dw.DimDeliveryLocation (
    DeliveryLocationKey INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimDeliveryLocation PRIMARY KEY,
    City                VARCHAR(200) NOT NULL,
    [State]             VARCHAR(20)  NOT NULL,
    BatchID             VARCHAR(10)  NOT NULL,
    LoadedAt            DATETIME2(0) NOT NULL CONSTRAINT DF_DimLocation_Loaded DEFAULT SYSUTCDATETIME(),
    CONSTRAINT UQ_DimDeliveryLocation UNIQUE (City, [State])
);
SET IDENTITY_INSERT dw.DimDeliveryLocation ON;
INSERT INTO dw.DimDeliveryLocation (DeliveryLocationKey, City, [State], BatchID) VALUES (0, 'unknown', 'NA', 'INIT');
SET IDENTITY_INSERT dw.DimDeliveryLocation OFF;

/* Grain: one row per item in a delivered order. */
CREATE TABLE dw.FactSales (
    SalesKey            INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactSales PRIMARY KEY,
    OrderID             VARCHAR(64)   NOT NULL,
    OrderItemID         INT           NOT NULL,
    PurchaseDateKey     INT           NOT NULL CONSTRAINT FK_FactSales_Date     REFERENCES dw.DimDate(DateKey),
    ProductKey          INT           NOT NULL CONSTRAINT FK_FactSales_Product  REFERENCES dw.DimProduct(ProductKey),
    CustomerKey         INT           NOT NULL CONSTRAINT FK_FactSales_Customer REFERENCES dw.DimCustomer(CustomerKey),
    SellerKey           INT           NOT NULL CONSTRAINT FK_FactSales_Seller   REFERENCES dw.DimSeller(SellerKey),
    DeliveryLocationKey INT           NOT NULL CONSTRAINT FK_FactSales_Location REFERENCES dw.DimDeliveryLocation(DeliveryLocationKey),
    PurchaseTimestamp   DATETIME2(0)  NOT NULL,
    ItemSalesAmount     DECIMAL(18,2) NOT NULL CONSTRAINT CK_FactSales_Sales   CHECK (ItemSalesAmount >= 0),
    FreightAmount       DECIMAL(18,2) NOT NULL CONSTRAINT CK_FactSales_Freight CHECK (FreightAmount >= 0),
    Quantity            INT           NOT NULL CONSTRAINT DF_FactSales_Qty DEFAULT 1
                                               CONSTRAINT CK_FactSales_Qty CHECK (Quantity = 1),
    IsTestData          BIT           NOT NULL,
    InsertedBatchID     VARCHAR(10)   NOT NULL,
    LastChangedBatchID  VARCHAR(10)   NOT NULL,
    LoadedAt            DATETIME2(0)  NOT NULL CONSTRAINT DF_FactSales_Loaded DEFAULT SYSUTCDATETIME(),
    UpdatedAt           DATETIME2(0)  NULL,
    CONSTRAINT UQ_FactSales_Source UNIQUE (OrderID, OrderItemID)
);
CREATE INDEX IX_FactSales_Partition ON dw.FactSales(ProductKey, DeliveryLocationKey, PurchaseDateKey)
    INCLUDE (ItemSalesAmount, FreightAmount, Quantity, IsTestData, OrderID);

/* TRACK I. Grain: product x delivery location x purchase month x IsTestData. Stores sums, never a ratio. */
CREATE TABLE dw.FactFreightMonth (
    ProductKey          INT           NOT NULL CONSTRAINT FK_FreightMonth_Product  REFERENCES dw.DimProduct(ProductKey),
    DeliveryLocationKey INT           NOT NULL CONSTRAINT FK_FreightMonth_Location REFERENCES dw.DimDeliveryLocation(DeliveryLocationKey),
    MonthStartDateKey   INT           NOT NULL CONSTRAINT FK_FreightMonth_Date     REFERENCES dw.DimDate(DateKey),
    IsTestData          BIT           NOT NULL,
    FreightAmount       DECIMAL(18,2) NOT NULL,
    ItemSalesAmount     DECIMAL(18,2) NOT NULL,
    ItemCount           INT           NOT NULL,
    DistinctOrderCount  INT           NOT NULL,   -- valid at this grain only, do not sum across products
    LastBatchID         VARCHAR(10)   NOT NULL,
    RefreshedAt         DATETIME2(0)  NOT NULL CONSTRAINT DF_FreightMonth_Refreshed DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_FactFreightMonth PRIMARY KEY (ProductKey, DeliveryLocationKey, MonthStartDateKey, IsTestData)
);

/* SNOWFLAKE variation: category moves to its own table. sf.DimProduct reuses the main ProductKey values. */
CREATE TABLE sf.DimCategory (
    CategoryKey     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_sf_DimCategory PRIMARY KEY,
    CategoryCode    VARCHAR(100) NOT NULL CONSTRAINT UQ_sf_DimCategory UNIQUE,
    CategoryLabelEN VARCHAR(100) NOT NULL
);
SET IDENTITY_INSERT sf.DimCategory ON;
INSERT INTO sf.DimCategory (CategoryKey, CategoryCode, CategoryLabelEN) VALUES (0, 'unknown', 'Unknown');
SET IDENTITY_INSERT sf.DimCategory OFF;
CREATE TABLE sf.DimProduct (
    ProductKey  INT NOT NULL CONSTRAINT PK_sf_DimProduct PRIMARY KEY
                CONSTRAINT FK_sf_Product_Main REFERENCES dw.DimProduct(ProductKey),
    ProductID   VARCHAR(64) NOT NULL CONSTRAINT UQ_sf_DimProduct UNIQUE,
    CategoryKey INT NOT NULL CONSTRAINT FK_sf_Product_Category REFERENCES sf.DimCategory(CategoryKey),
    WeightG INT NULL, LengthCm INT NULL, HeightCm INT NULL, WidthCm INT NULL
);
INSERT INTO sf.DimProduct (ProductKey, ProductID, CategoryKey) VALUES (0, 'UNKNOWN', 0);
GO
CREATE VIEW sf.vwSales AS
SELECT f.OrderID, f.OrderItemID, f.PurchaseDateKey, p.ProductKey, p.CategoryKey, f.CustomerKey, f.SellerKey,
       f.DeliveryLocationKey, f.ItemSalesAmount, f.FreightAmount, f.Quantity, f.IsTestData
FROM dw.FactSales f
JOIN sf.DimProduct p ON p.ProductKey = f.ProductKey;
GO

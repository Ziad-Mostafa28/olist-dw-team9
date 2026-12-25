/* 01 - SETUP: database, schemas, load-control tables.
   The UTF-8 collation keeps Portuguese characters intact in VARCHAR columns. */
USE master;
GO
IF DB_ID(N'OlistDW_Project') IS NULL
    CREATE DATABASE OlistDW_Project COLLATE Latin1_General_100_CI_AS_SC_UTF8;
GO
ALTER DATABASE OlistDW_Project SET RECOVERY SIMPLE;
GO
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
CREATE SCHEMA src;
GO
CREATE SCHEMA stg;
GO
CREATE SCHEMA dw;
GO
CREATE SCHEMA mart;
GO
CREATE SCHEMA etl;
GO
CREATE SCHEMA sf;
GO

CREATE TABLE etl.Batch (
    BatchID       VARCHAR(10)  NOT NULL CONSTRAINT PK_Batch PRIMARY KEY,
    BatchSeq      INT          NOT NULL CONSTRAINT UQ_Batch_Seq UNIQUE,
    RangeStart    DATETIME2(0) NULL,   -- inclusive; NULL = no real Olist rows in this batch
    RangeEnd      DATETIME2(0) NULL,   -- exclusive
    Description   VARCHAR(200) NOT NULL,
    Status        VARCHAR(10)  NOT NULL CONSTRAINT DF_Batch_Status DEFAULT 'Pending'
                  CONSTRAINT CK_Batch_Status CHECK (Status IN ('Pending','Failed','Succeeded')),
    LastSuccessAt DATETIME2(0) NULL
);
INSERT INTO etl.Batch (BatchID, BatchSeq, RangeStart, RangeEnd, Description) VALUES
('B1', 1, '2017-01-01', '2018-01-01', 'Initial load: orders purchased in 2017 + LAB_ORDER_01'),
('B2', 2, '2018-01-01', '2018-07-01', 'Incremental: Jan-Jun 2018 + SCD changes + LAB_ORDER_02'),
('B3', 3, '2018-07-01', '2018-09-01', 'Incremental: Jul-Aug 2018 + late LAB_ORDER_03 + correction of LAB_ORDER_01'),
('X1', 4, NULL, NULL, 'Track I test: LAB_ORDER_03 freight 30 -> 45, payment 330 -> 345');

CREATE TABLE etl.LoadLog (
    RunID         INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_LoadLog PRIMARY KEY,
    BatchID       VARCHAR(10)  NOT NULL CONSTRAINT FK_LoadLog_Batch REFERENCES etl.Batch(BatchID),
    AttemptNo     INT          NOT NULL,
    StartedAt     DATETIME2(0) NOT NULL CONSTRAINT DF_LoadLog_Start DEFAULT SYSUTCDATETIME(),
    EndedAt       DATETIME2(0) NULL,
    Status        VARCHAR(10)  NOT NULL
                  CONSTRAINT CK_LoadLog_Status CHECK (Status IN ('Running','Succeeded','Failed','Skipped')),
    FactInserted  INT NULL,
    FactUpdated   INT NULL,
    RowsRejected  INT NULL,
    Message       VARCHAR(2000) NULL
);

CREATE TABLE etl.LoadStepLog (
    StepID     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_LoadStepLog PRIMARY KEY,
    RunID      INT NOT NULL CONSTRAINT FK_StepLog_Run REFERENCES etl.LoadLog(RunID),
    StepName   VARCHAR(60) NOT NULL,
    RowsRead     INT NULL,
    RowsInserted INT NULL,
    RowsUpdated  INT NULL,
    RowsRejected INT NULL,
    Note       VARCHAR(300) NULL
);

CREATE TABLE etl.RejectedRows (
    RejectID   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_RejectedRows PRIMARY KEY,
    RunID      INT NOT NULL CONSTRAINT FK_Reject_Run REFERENCES etl.LoadLog(RunID),
    BatchID    VARCHAR(10)  NOT NULL,
    RecordType VARCHAR(30)  NOT NULL,
    SourceKey  VARCHAR(200) NOT NULL,
    ChangeSeq  INT          NOT NULL,
    Reason     VARCHAR(200) NOT NULL
);

CREATE TABLE etl.AttributeChangeLog (
    ChangeID    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AttrChange PRIMARY KEY,
    RunID       INT NOT NULL CONSTRAINT FK_AttrChange_Run REFERENCES etl.LoadLog(RunID),
    BatchID     VARCHAR(10)  NOT NULL,
    Entity      VARCHAR(30)  NOT NULL,
    BusinessKey VARCHAR(100) NOT NULL,
    Attribute   VARCHAR(50)  NOT NULL,
    SCDType     TINYINT      NOT NULL,
    OldValue    VARCHAR(200) NULL,
    NewValue    VARCHAR(200) NULL,
    ActionTaken VARCHAR(60)  NOT NULL,
    CONSTRAINT UQ_AttrChange UNIQUE (BatchID, Entity, BusinessKey, Attribute, SCDType)
);

CREATE TABLE etl.TestResults (
    TestID   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_TestResults PRIMARY KEY,
    Stage    VARCHAR(30)  NOT NULL,
    TestName VARCHAR(150) NOT NULL,
    Expected VARCHAR(50)  NULL,
    Actual   VARCHAR(50)  NULL,
    Result   AS CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END
);
GO
CREATE PROCEDURE etl.usp_Check
    @Stage VARCHAR(30), @TestName VARCHAR(150), @Expected VARCHAR(50), @Actual VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO etl.TestResults (Stage, TestName, Expected, Actual)
    VALUES (@Stage, @TestName, @Expected, @Actual);
END;
GO
CREATE PROCEDURE etl.usp_LogStep
    @RunID INT, @StepName VARCHAR(60), @Read INT = NULL, @Inserted INT = NULL,
    @Updated INT = NULL, @Rejected INT = NULL, @Note VARCHAR(300) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO etl.LoadStepLog (RunID, StepName, RowsRead, RowsInserted, RowsUpdated, RowsRejected, Note)
    VALUES (@RunID, @StepName, @Read, @Inserted, @Updated, @Rejected, @Note);
END;
GO

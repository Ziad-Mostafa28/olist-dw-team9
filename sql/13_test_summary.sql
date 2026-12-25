/* 13 - TEST SUMMARY: every expected/actual pair, then an error if anything failed. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
SELECT Stage, TestName, Expected, Actual, Result FROM etl.TestResults ORDER BY TestID;
SELECT Result, COUNT(*) AS Tests FROM etl.TestResults GROUP BY Result;
SELECT BatchID, RecordType, Reason, COUNT(*) AS RowsRejected FROM etl.RejectedRows GROUP BY BatchID, RecordType, Reason;
IF EXISTS (SELECT 1 FROM etl.TestResults WHERE Result = 'FAIL') THROW 50099, 'At least one test failed.', 1;
GO

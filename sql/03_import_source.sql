/* 03 - IMPORT: change the folder below to the one holding the eight Olist CSV files, then run. */
USE OlistDW_Project;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO
EXEC etl.usp_ImportSource @DataPath = N'C:\olist';
GO

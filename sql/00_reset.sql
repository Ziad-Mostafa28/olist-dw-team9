/* 00 - RESET: drops the whole project database. Run only for a documented full rebuild. */
USE master;
GO
IF DB_ID(N'OlistDW_Project') IS NOT NULL
BEGIN
    ALTER DATABASE OlistDW_Project SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE OlistDW_Project;
END;
GO

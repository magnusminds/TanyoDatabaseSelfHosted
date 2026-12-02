-- Master data: dbo.CustomerTypes
-- Source: CustomerTypes - MasterData.csv (3 rows). Generated; edit the rows, then re-generate or edit VALUES directly.
-- Insert: row missing -> inserted with its id. Update: a listed value differs -> updated.
-- Delete: set IsDeleted = 1 on the row (rows are never removed by this script).

SET NOCOUNT ON;
IF OBJECT_ID('tempdb..#Src_CustomerTypes') IS NOT NULL DROP TABLE #Src_CustomerTypes;
CREATE TABLE #Src_CustomerTypes (
    CustomerTypeId INT NOT NULL,
    Name VARCHAR(50),
    IsDeleted BIT,
    CreatedBy INT,
    CreatedDate DATETIMEOFFSET(7),
    CreatedUTCDate DATETIME,
    UpdatedBy INT,
    UpdatedDate DATETIMEOFFSET(7),
    UpdatedUTCDate DATETIME
);

INSERT INTO #Src_CustomerTypes (CustomerTypeId, Name, IsDeleted, CreatedBy, CreatedDate, CreatedUTCDate, UpdatedBy, UpdatedDate, UpdatedUTCDate) VALUES
    (1, N'Customer', 0, 1, N'2022-09-07 13:05:11.4130000 +05:30', N'2022-09-07 07:35:11.413', NULL, NULL, NULL),
    (2, N'Architect', 0, 1, N'2022-09-07 13:05:11.4130000 +05:30', N'2022-09-07 07:35:11.413', NULL, NULL, NULL),
    (3, N'Wholesaler', 0, 1, N'2022-09-07 13:05:11.4130000 +05:30', N'2022-09-07 07:35:11.413', NULL, NULL, NULL);

SET IDENTITY_INSERT dbo.CustomerTypes ON;

DECLARE @Actions TABLE (Action NVARCHAR(10));

DECLARE @SrcCount_CustomerTypes INT = (SELECT COUNT(*) FROM #Src_CustomerTypes);
PRINT 'CustomerTypes: merging ' + CAST(@SrcCount_CustomerTypes AS VARCHAR(20)) + ' source rows';

MERGE dbo.CustomerTypes AS t
USING #Src_CustomerTypes AS s
    ON t.CustomerTypeId = s.CustomerTypeId
WHEN MATCHED AND (
         ISNULL(CAST(t.Name AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.Name AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.IsDeleted AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.IsDeleted AS NVARCHAR(4000)), N'')
    )
THEN UPDATE SET
        t.Name = s.Name,
        t.IsDeleted = s.IsDeleted,
        t.UpdatedBy = 1,
        t.UpdatedDate = SYSDATETIMEOFFSET(),
        t.UpdatedUTCDate = GETUTCDATE()
WHEN NOT MATCHED BY TARGET
THEN INSERT (CustomerTypeId, Name, IsDeleted, CreatedBy, CreatedDate, CreatedUTCDate, UpdatedBy, UpdatedDate, UpdatedUTCDate) VALUES (s.CustomerTypeId, s.Name, s.IsDeleted, s.CreatedBy, s.CreatedDate, s.CreatedUTCDate, s.UpdatedBy, s.UpdatedDate, s.UpdatedUTCDate)
OUTPUT $action INTO @Actions;

DECLARE @Ins_CustomerTypes INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'INSERT');
DECLARE @Upd_CustomerTypes INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'UPDATE');
PRINT 'CustomerTypes: ' + CAST(@Ins_CustomerTypes AS VARCHAR(20)) + ' inserted, ' + CAST(@Upd_CustomerTypes AS VARCHAR(20)) + ' updated';

SET IDENTITY_INSERT dbo.CustomerTypes OFF;
DROP TABLE #Src_CustomerTypes;

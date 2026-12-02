-- Master data: dbo.States
-- Source: States - MasterData.csv (37 rows). Generated; edit the rows, then re-generate or edit VALUES directly.
-- Insert: row missing -> inserted with its id. Update: a listed value differs -> updated.
-- This table has no IsDeleted column: rows are only inserted/updated, never deleted by this script.

SET NOCOUNT ON;
IF OBJECT_ID('tempdb..#Src_States') IS NOT NULL DROP TABLE #Src_States;
CREATE TABLE #Src_States (
    StateID BIGINT NOT NULL,
    StateName VARCHAR(50)
);

INSERT INTO #Src_States (StateID, StateName) VALUES
    (1, N'Andaman and Nico.In.'),
    (2, N'Andhra Pradesh'),
    (3, N'Arunachal Pradesh'),
    (4, N'Assam'),
    (5, N'Bihar'),
    (6, N'BIJAPUR(KAR)'),
    (7, N'Chandigarh'),
    (8, N'Chhattisgarh'),
    (9, N'Dadra and Nagar Hav.'),
    (10, N'Daman and Diu'),
    (11, N'Delhi'),
    (12, N'Goa'),
    (13, N'Gujarat'),
    (14, N'Haryana'),
    (15, N'Himachal Pradesh'),
    (16, N'Jammu and Kashmir'),
    (17, N'Jharkhand'),
    (18, N'Karnataka'),
    (19, N'Kerala'),
    (20, N'Lakshadweep'),
    (21, N'Madhya Pradesh'),
    (22, N'Maharashtra'),
    (23, N'Manipur'),
    (24, N'Megalaya'),
    (25, N'Mizoram'),
    (26, N'Nagaland'),
    (27, N'Odisha'),
    (28, N'Pondicherry'),
    (29, N'Punjab'),
    (30, N'Rajasthan'),
    (31, N'Sikkim'),
    (32, N'Tamil Nadu'),
    (33, N'Telangana'),
    (34, N'Tripura'),
    (35, N'Uttar Pradesh'),
    (36, N'Uttarakhand'),
    (37, N'West Bengal');

SET IDENTITY_INSERT dbo.States ON;

DECLARE @Actions TABLE (Action NVARCHAR(10));

DECLARE @SrcCount_States INT = (SELECT COUNT(*) FROM #Src_States);
PRINT 'States: merging ' + CAST(@SrcCount_States AS VARCHAR(20)) + ' source rows';

MERGE dbo.States AS t
USING #Src_States AS s
    ON t.StateID = s.StateID
WHEN MATCHED AND (
         ISNULL(CAST(t.StateName AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.StateName AS NVARCHAR(4000)), N'')
    )
THEN UPDATE SET
        t.StateName = s.StateName
WHEN NOT MATCHED BY TARGET
THEN INSERT (StateID, StateName) VALUES (s.StateID, s.StateName)
OUTPUT $action INTO @Actions;

DECLARE @Ins_States INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'INSERT');
DECLARE @Upd_States INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'UPDATE');
PRINT 'States: ' + CAST(@Ins_States AS VARCHAR(20)) + ' inserted, ' + CAST(@Upd_States AS VARCHAR(20)) + ' updated';

SET IDENTITY_INSERT dbo.States OFF;
DROP TABLE #Src_States;

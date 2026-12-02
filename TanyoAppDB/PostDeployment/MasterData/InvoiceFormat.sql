-- Master data: dbo.InvoiceFormat
-- Source: InvoiceFormat - MasterData.csv (8 rows). Generated; edit the rows, then re-generate or edit VALUES directly.
-- Insert: row missing -> inserted with its id. Update: a listed value differs -> updated.
-- Delete: set IsDeleted = 1 on the row (rows are never removed by this script).

SET NOCOUNT ON;
IF OBJECT_ID('tempdb..#Src_InvoiceFormat') IS NOT NULL DROP TABLE #Src_InvoiceFormat;
CREATE TABLE #Src_InvoiceFormat (
    InvoiceFormatId INT NOT NULL,
    FormatName NVARCHAR(100),
    TemplatePath NVARCHAR(500),
    IsDeleted BIT,
    DisplayOrder INT,
    IsLandscape BIT,
    FormatType INT
);

INSERT INTO #Src_InvoiceFormat (InvoiceFormatId, FormatName, TemplatePath, IsDeleted, DisplayOrder, IsLandscape, FormatType) VALUES
    (1, N'Portrait (Type 1) - With Unit Price & Discount', N'InvoiceTemplates/Format1.html', 0, 1, 0, 1),
    (2, N'Portrait (Type 2) - With Unit Price & Discount', N'InvoiceTemplates/Format2.html', 0, 2, 0, 2),
    (3, N'Portrait - Without Unit Price & Discount', N'InvoiceTemplates/Format3.html', 0, 4, 0, 3),
    (4, N'Landscape (Type 1) - With Unit Price & Discount', N'InvoiceTemplates/Format1-landscape.html', 0, 5, 1, 1),
    (5, N'Landscape (Type 2) - With Unit Price & Discount', N'InvoiceTemplates/Format2-landscape.html', 0, 6, 1, 2),
    (6, N'Landscape - Without Unit Price & Discount', N'InvoiceTemplates/Format3-landscape.html', 0, 8, 1, 3),
    (7, N'Portrait (Type 3) - With Unit Price & Discount', N'InvoiceTemplates/Format4.html', 0, 3, 0, 4),
    (8, N'Landscape (Type 3) - With Unit Price & Discount', N'InvoiceTemplates/Format4-landscape.html', 0, 7, 1, 4);

SET IDENTITY_INSERT dbo.InvoiceFormat ON;

DECLARE @Actions TABLE (Action NVARCHAR(10));

DECLARE @SrcCount_InvoiceFormat INT = (SELECT COUNT(*) FROM #Src_InvoiceFormat);
PRINT 'InvoiceFormat: merging ' + CAST(@SrcCount_InvoiceFormat AS VARCHAR(20)) + ' source rows';

MERGE dbo.InvoiceFormat AS t
USING #Src_InvoiceFormat AS s
    ON t.InvoiceFormatId = s.InvoiceFormatId
WHEN MATCHED AND (
         ISNULL(CAST(t.FormatName AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.FormatName AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.TemplatePath AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.TemplatePath AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.IsDeleted AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.IsDeleted AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.DisplayOrder AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.DisplayOrder AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.IsLandscape AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.IsLandscape AS NVARCHAR(4000)), N'')
     OR ISNULL(CAST(t.FormatType AS NVARCHAR(4000)), N'') <> ISNULL(CAST(s.FormatType AS NVARCHAR(4000)), N'')
    )
THEN UPDATE SET
        t.FormatName = s.FormatName,
        t.TemplatePath = s.TemplatePath,
        t.IsDeleted = s.IsDeleted,
        t.DisplayOrder = s.DisplayOrder,
        t.IsLandscape = s.IsLandscape,
        t.FormatType = s.FormatType
WHEN NOT MATCHED BY TARGET
THEN INSERT (InvoiceFormatId, FormatName, TemplatePath, IsDeleted, DisplayOrder, IsLandscape, FormatType) VALUES (s.InvoiceFormatId, s.FormatName, s.TemplatePath, s.IsDeleted, s.DisplayOrder, s.IsLandscape, s.FormatType)
OUTPUT $action INTO @Actions;

DECLARE @Ins_InvoiceFormat INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'INSERT');
DECLARE @Upd_InvoiceFormat INT = (SELECT COUNT(*) FROM @Actions WHERE Action = 'UPDATE');
PRINT 'InvoiceFormat: ' + CAST(@Ins_InvoiceFormat AS VARCHAR(20)) + ' inserted, ' + CAST(@Upd_InvoiceFormat AS VARCHAR(20)) + ' updated';

SET IDENTITY_INSERT dbo.InvoiceFormat OFF;
DROP TABLE #Src_InvoiceFormat;

/*
EXEC GetStockTransferReport
    @TenantId = 2
    ,@UserId = 4279
    ,@ProductTitle = NULL
    ,@ModelNo = NULL
    ,@FromWarehouseId = NULL
    ,@ToWarehouseId = NULL
    ,@TransferFromDate = NULL
    ,@TransferToDate = NULL
    ,@PageIndex = 1
    ,@PageSize = 20
    ,@SortBy = 'TransferDate'
    ,@SortOrder = 'DESC'
*/
CREATE OR ALTER PROCEDURE [dbo].[GetStockTransferReport]
(
    @TenantId BIGINT
    ,@UserId BIGINT
    ,@ProductTitle VARCHAR(200) = NULL
    ,@ModelNo VARCHAR(100) = NULL
    ,@FromWarehouseId BIGINT = NULL
    ,@ToWarehouseId BIGINT = NULL
    ,@TransferFromDate DATE = NULL
    ,@TransferToDate DATE = NULL
    ,@PageIndex INT = 1
    ,@PageSize INT = 20
    ,@SortBy VARCHAR(50) = 'TransferDate'
    ,@SortOrder VARCHAR(4) = 'DESC'
)
WITH ENCRYPTION
AS
BEGIN
    BEGIN TRY
        SET NOCOUNT ON;

        DECLARE @Offset INT = (@PageIndex - 1) * @PageSize;
        DECLARE @TransferToDateExclusive DATE = CASE
            WHEN @TransferToDate IS NULL THEN NULL
            ELSE DATEADD(DAY, 1, @TransferToDate)
        END;

        ;WITH Combined AS (
            -- OLD: StockTransferLog (one row per product transfer)
            SELECT
                STL.StockTransferId
                ,STL.CreatedDate AS SortDate
                ,P.ProductId
                ,P.ProductTitle
                ,P.ModelNo
                ,P.CoverImage AS ProductImage
                ,FW.Id AS FromWarehouseId
                ,FW.Name AS FromWarehouseName
                ,TW.Id AS ToWarehouseId
                ,TW.Name AS ToWarehouseName
                ,CAST(STL.Quantity AS DECIMAL(18, 2)) AS QuantityTransferred
                ,STL.CreatedBy
                ,CONCAT(ISNULL(U.FirstName, ''), ' ', ISNULL(U.LastName, '')) AS TransferredByUser
            FROM dbo.StockTransferLog STL WITH (NOLOCK)
            INNER JOIN dbo.Products P WITH (NOLOCK)
                ON STL.ProductId = P.ProductId
            LEFT JOIN dbo.Warehouse FW WITH (NOLOCK)
                ON STL.FromWarehouseId = FW.Id
            LEFT JOIN dbo.Warehouse TW WITH (NOLOCK)
                ON STL.ToWarehouseId = TW.Id
            LEFT JOIN dbo.AspNetUsers U WITH (NOLOCK)
                ON STL.CreatedBy = U.UserId
            WHERE STL.TenantId = @TenantId
                AND (
                    @ProductTitle IS NULL
                    OR P.ProductTitle LIKE '%' + @ProductTitle + '%'
                )
                AND (
                    @ModelNo IS NULL
                    OR P.ModelNo LIKE '%' + @ModelNo + '%'
                )
                AND (
                    @FromWarehouseId IS NULL
                    OR STL.FromWarehouseId = @FromWarehouseId
                )
                AND (
                    @ToWarehouseId IS NULL
                    OR STL.ToWarehouseId = @ToWarehouseId
                )
                AND (
                    @TransferFromDate IS NULL
                    OR STL.CreatedDate >= @TransferFromDate
                )
                AND (
                    @TransferToDateExclusive IS NULL
                    OR STL.CreatedDate < @TransferToDateExclusive
                )

            UNION ALL

            -- NEW: StockTransfer + StockTransferDetail (InTransit / Delivered only)
            SELECT
                ST.StockTransferId
                -- TransferDate is DATE-only; fall back to CreatedDate when null
                ,COALESCE(CAST(ST.TransferDate AS DATETIMEOFFSET), ST.CreatedDate) AS SortDate
                ,P.ProductId
                ,P.ProductTitle
                ,P.ModelNo
                ,P.CoverImage AS ProductImage
                ,FW.Id AS FromWarehouseId
                ,FW.Name AS FromWarehouseName
                ,TW.Id AS ToWarehouseId
                ,TW.Name AS ToWarehouseName
                ,CAST(STD.TransferQuantity AS DECIMAL(18, 2)) AS QuantityTransferred
                ,ST.CreatedBy
                ,CONCAT(ISNULL(U.FirstName, ''), ' ', ISNULL(U.LastName, '')) AS TransferredByUser
            FROM dbo.StockTransfer ST WITH (NOLOCK)
            INNER JOIN dbo.StockTransferDetail STD WITH (NOLOCK)
                ON STD.StockTransferId = ST.StockTransferId
                AND STD.IsDeleted = 0
            INNER JOIN dbo.Products P WITH (NOLOCK)
                ON STD.ProductId = P.ProductId
            LEFT JOIN dbo.Warehouse FW WITH (NOLOCK)
                ON ST.FromWarehouseId = FW.Id
            LEFT JOIN dbo.Warehouse TW WITH (NOLOCK)
                ON ST.ToWarehouseId = TW.Id
            LEFT JOIN dbo.AspNetUsers U WITH (NOLOCK)
                ON ST.CreatedBy = U.UserId
            WHERE ST.TenantId = @TenantId
                AND ST.IsDeleted = 0
                AND ST.StockTransferStatus IN (1, 2) -- InTransit, Delivered
                AND (
                    @ProductTitle IS NULL
                    OR P.ProductTitle LIKE '%' + @ProductTitle + '%'
                )
                AND (
                    @ModelNo IS NULL
                    OR P.ModelNo LIKE '%' + @ModelNo + '%'
                )
                AND (
                    @FromWarehouseId IS NULL
                    OR ST.FromWarehouseId = @FromWarehouseId
                )
                AND (
                    @ToWarehouseId IS NULL
                    OR ST.ToWarehouseId = @ToWarehouseId
                )
                AND (
                    @TransferFromDate IS NULL
                    OR COALESCE(ST.TransferDate, CAST(ST.CreatedDate AS DATE)) >= @TransferFromDate
                )
                AND (
                    @TransferToDateExclusive IS NULL
                    OR COALESCE(ST.TransferDate, CAST(ST.CreatedDate AS DATE)) < @TransferToDateExclusive
                )
        )
        SELECT
            Combined.StockTransferId
            ,Combined.SortDate AS TransferDate
            ,Combined.ProductId
            ,Combined.ProductTitle
            ,Combined.ModelNo
            ,Combined.ProductImage
            ,Combined.FromWarehouseId
            ,Combined.FromWarehouseName
            ,Combined.ToWarehouseId
            ,Combined.ToWarehouseName
            ,Combined.QuantityTransferred
            ,Combined.CreatedBy
            ,Combined.TransferredByUser
            ,COUNT(*) OVER() AS TotalCount
        FROM Combined
        ORDER BY
            CASE WHEN @SortBy = 'TransferDate' AND @SortOrder = 'ASC' THEN Combined.SortDate END ASC,
            CASE WHEN @SortBy = 'TransferDate' AND @SortOrder = 'DESC' THEN Combined.SortDate END DESC,

            CASE WHEN @SortBy = 'ProductTitle' AND @SortOrder = 'ASC' THEN Combined.ProductTitle END ASC,
            CASE WHEN @SortBy = 'ProductTitle' AND @SortOrder = 'DESC' THEN Combined.ProductTitle END DESC,

            CASE WHEN @SortBy = 'ModelNo' AND @SortOrder = 'ASC' THEN Combined.ModelNo END ASC,
            CASE WHEN @SortBy = 'ModelNo' AND @SortOrder = 'DESC' THEN Combined.ModelNo END DESC,

            CASE WHEN @SortBy = 'QuantityTransferred' AND @SortOrder = 'ASC' THEN Combined.QuantityTransferred END ASC,
            CASE WHEN @SortBy = 'QuantityTransferred' AND @SortOrder = 'DESC' THEN Combined.QuantityTransferred END DESC,

            CASE WHEN @SortBy = 'FromWarehouseName' AND @SortOrder = 'ASC' THEN Combined.FromWarehouseName END ASC,
            CASE WHEN @SortBy = 'FromWarehouseName' AND @SortOrder = 'DESC' THEN Combined.FromWarehouseName END DESC,

            CASE WHEN @SortBy = 'ToWarehouseName' AND @SortOrder = 'ASC' THEN Combined.ToWarehouseName END ASC,
            CASE WHEN @SortBy = 'ToWarehouseName' AND @SortOrder = 'DESC' THEN Combined.ToWarehouseName END DESC,

            CASE WHEN @SortBy = 'TransferredByUser' AND @SortOrder = 'ASC' THEN Combined.TransferredByUser END ASC,
            CASE WHEN @SortBy = 'TransferredByUser' AND @SortOrder = 'DESC' THEN Combined.TransferredByUser END DESC,

            Combined.SortDate DESC
            ,Combined.StockTransferId DESC
        OFFSET @Offset ROWS
        FETCH NEXT @PageSize ROWS ONLY;
    END TRY
    BEGIN CATCH
        -- No ROLLBACK / no TRAN: this SP is read-only.
        DECLARE @ObjectName VARCHAR(500)
            ,@ErrorMsg VARCHAR(MAX)

        SET @ObjectName = OBJECT_NAME(@@PROCID);
        SET @ErrorMsg = ERROR_MESSAGE();

        EXEC dbo.SaveDBErrorLog
            @ObjectName = @ObjectName
            ,@ErrorMsg = @ErrorMsg;

        THROW;
    END CATCH
END
GO

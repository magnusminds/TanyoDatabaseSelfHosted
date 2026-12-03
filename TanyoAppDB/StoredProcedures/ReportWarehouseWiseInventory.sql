-- =====================================================================  
-- Report   : Warehouse-wise Inventory (TAN-4809)  
-- Purpose  : Return one fixed-shape row per active product/warehouse so  
--            the BL can build the dynamic warehouse matrix.  
-- Scope    : Tenant products with Status <> 3 and active tenant warehouses.  
--            ProductQuantitiesByWarehouse has no TenantId, so warehouse  
--            ownership is enforced through Warehouse.TenantId.  
-- =====================================================================  
CREATE   PROCEDURE [dbo].[ReportWarehouseWiseInventory]  
    @TenantId INT,  
    @CategoryId BIGINT = NULL,  
    @ProductModelNo VARCHAR(100) = NULL,  
    @ProductTitle VARCHAR(500) = NULL,  
    @PageIndex INT = 1,  
    @PageSize INT = 100,  
    @SortBy VARCHAR(50) = 'ProductTitle',  
    @SortOrder VARCHAR(4) = 'ASC',  
    @SortWarehouseId BIGINT = NULL  
WITH ENCRYPTION
AS
BEGIN  
    SET NOCOUNT ON;  
  
    DROP TABLE IF EXISTS #FP;  
    DROP TABLE IF EXISTS #Stock;  
    DROP TABLE IF EXISTS #Page;  
  
  
    BEGIN TRY  
        SET @PageIndex = CASE WHEN @PageIndex < 1 THEN 1 ELSE @PageIndex END;  
        SET @PageSize  = CASE WHEN @PageSize  < 1 THEN 100 ELSE @PageSize END;  
        SET @SortOrder = CASE WHEN UPPER(@SortOrder) = 'DESC' THEN 'DESC' ELSE 'ASC' END;  
  
        IF @SortBy IS NULL OR @SortBy NOT IN ('ModelNo','ProductTitle','CategoryName','TotalQuantity','WarehouseQuantity')  
        BEGIN  
            SET @SortBy = 'ProductTitle';  
            SET @SortOrder = 'ASC';  
        END;  
  
        IF @SortBy = 'WarehouseQuantity'  
           AND NOT EXISTS (SELECT 1 FROM Warehouse WITH (NOLOCK)  
                           WHERE Id = @SortWarehouseId AND TenantId = @TenantId AND IsDeleted = 0)  
        BEGIN  
            SET @SortBy = 'ProductTitle';  
            SET @SortOrder = 'ASC';  
            SET @SortWarehouseId = NULL;  
        END;  
  
        -- Pattern built once, typed to match the columns (change to VARCHAR if the columns are VARCHAR)  
        DECLARE @ModelLike VARCHAR(110) =  
            CASE WHEN LTRIM(RTRIM(ISNULL(@ProductModelNo,''))) = '' THEN NULL  
                 ELSE '%' + LTRIM(RTRIM(@ProductModelNo)) + '%' END;  
        DECLARE @TitleLike VARCHAR(510) =  
            CASE WHEN LTRIM(RTRIM(ISNULL(@ProductTitle,''))) = '' THEN NULL  
                 ELSE '%' + LTRIM(RTRIM(@ProductTitle)) + '%' END;  
  
        -- 1) Filtered products: narrow columns only  
        CREATE TABLE #FP  
        (  
            ProductId BIGINT NOT NULL PRIMARY KEY,  
            ModelNo VARCHAR(100) NULL,  
            ProductTitle VARCHAR(500) NULL,  
            CategoryName VARCHAR(500) NULL  
        );  
  
        INSERT INTO #FP (ProductId, ModelNo, ProductTitle, CategoryName)  
        SELECT p.ProductId, p.ModelNo, p.ProductTitle, c.CategoryName  
        FROM Products AS p WITH (NOLOCK)  
        INNER JOIN Categories AS c WITH (NOLOCK)  
            ON c.CategoryId = p.CategoryId  
           AND c.TenantId = @TenantId  
           AND c.IsDeleted = 0  
        WHERE p.TenantId = @TenantId  
          AND p.Status <> 3  
          AND (@CategoryId IS NULL OR p.CategoryId = @CategoryId)  
          AND (@ModelLike IS NULL OR p.ModelNo LIKE @ModelLike)  
          AND (@TitleLike IS NULL OR p.ProductTitle LIKE @TitleLike)  
        OPTION (RECOMPILE);  
  
        -- 2) Stock aggregate ONLY when the sort needs it, one set-based pass  
        CREATE TABLE #Stock  
        (  
            ProductId BIGINT NOT NULL PRIMARY KEY,  
            TotalQuantity DECIMAL(18,2) NULL,  
            SortQty DECIMAL(18,2) NULL  
        );  
  
        IF @SortBy IN ('TotalQuantity','WarehouseQuantity')  
        BEGIN  
            INSERT INTO #Stock (ProductId, TotalQuantity, SortQty)  
            SELECT qbw.ProductId,  
                   SUM(qbw.Quantity),  
                   SUM(CASE WHEN qbw.WarehouseId = @SortWarehouseId THEN qbw.Quantity END)  
            FROM #FP AS f  
            INNER JOIN ProductQuantitiesByWarehouse AS qbw WITH (NOLOCK)  
                ON qbw.ProductId = f.ProductId  
            INNER JOIN Warehouse AS w WITH (NOLOCK)  
                ON w.Id = qbw.WarehouseId  
               AND w.TenantId = @TenantId  
               AND w.IsDeleted = 0  
            GROUP BY qbw.ProductId;  
        END;  
  
        -- 3) Page the keys with a single-column sort  
        CREATE TABLE #Page  
        (  
            ProductId BIGINT NOT NULL PRIMARY KEY,  
            ModelNo VARCHAR(100) NULL,  
            ProductTitle VARCHAR(500) NULL,  
            CategoryName VARCHAR(500) NULL,  
            TotalCount INT NOT NULL,  
            ProductSortOrder BIGINT NOT NULL  
        );  
  
        DECLARE @OrderBy VARCHAR(300) =  
            CASE @SortBy  
                WHEN 'ModelNo'        THEN N'f.ModelNo '  
                WHEN 'ProductTitle'   THEN N'f.ProductTitle '  
                WHEN 'CategoryName'   THEN N'f.CategoryName '  
                WHEN 'TotalQuantity'  THEN N'ISNULL(s.TotalQuantity,0) '  
                WHEN 'WarehouseQuantity' THEN  
                     N'CASE WHEN s.SortQty IS NULL THEN 1 ELSE 0 END ASC, s.SortQty '  
            END + @SortOrder + N', f.ProductId DESC';  
  
        DECLARE @Sql NVARCHAR(MAX) = N'  
            INSERT INTO #Page (ProductId, ModelNo, ProductTitle, CategoryName, TotalCount, ProductSortOrder)  
            SELECT f.ProductId, f.ModelNo, f.ProductTitle, f.CategoryName,  
                   COUNT(*) OVER (),  
                   ROW_NUMBER() OVER (ORDER BY ' + @OrderBy + N')   
            FROM #FP AS f  
            LEFT JOIN #Stock AS s ON s.ProductId = f.ProductId  
            ORDER BY ' + @OrderBy + N'  
            OFFSET (@PageIndex - 1) * @PageSize ROWS  
            FETCH NEXT @PageSize ROWS ONLY;';  
  
        EXEC sp_executesql @Sql,  
             N'@PageIndex INT, @PageSize INT',  
             @PageIndex = @PageIndex, @PageSize = @PageSize;  
  
        -- 4) Final shape: only the paged products touch stock and CoverImage  
        SELECT pg.ProductId,  
               pg.ModelNo,  
               pg.ProductTitle,  
               pg.CategoryName,  
               p.CoverImage AS ProductCoverImage,  
               w.Id   AS WarehouseId,  
               w.Name AS WarehouseName,  
               ws.WarehouseQuantity,  
               CASE WHEN ws.ProductId IS NULL THEN CAST(0 AS BIT) ELSE CAST(1 AS BIT) END AS IsWarehouseMapped,  
               pg.TotalCount  
        FROM #Page AS pg  
        INNER JOIN Products AS p WITH (NOLOCK)  
            ON p.ProductId = pg.ProductId  
        LEFT JOIN (SELECT Id, Name  
                   FROM Warehouse WITH (NOLOCK)  
                   WHERE TenantId = @TenantId AND IsDeleted = 0) AS w  
            ON 1 = 1  
        LEFT JOIN  
        (  
            SELECT q.ProductId, q.WarehouseId, SUM(q.Quantity) AS WarehouseQuantity  
            FROM ProductQuantitiesByWarehouse AS q WITH (NOLOCK)  
            INNER JOIN #Page AS pp ON pp.ProductId = q.ProductId  
            GROUP BY q.ProductId, q.WarehouseId  
        ) AS ws  
            ON ws.ProductId = pg.ProductId  
           AND ws.WarehouseId = w.Id  
        ORDER BY pg.ProductSortOrder, w.Name ASC, w.Id ASC;  
    END TRY  
    BEGIN CATCH  
        DECLARE @ObjectName VARCHAR(500), @ErrorMsg VARCHAR(4000);  
        SET @ObjectName = OBJECT_NAME(@@PROCID);  
        SET @ErrorMsg = ERROR_MESSAGE();  
        EXEC dbo.SaveDBErrorLog @ObjectName = @ObjectName, @ErrorMsg = @ErrorMsg;  
        THROW;  
    END CATCH  
END;  
  
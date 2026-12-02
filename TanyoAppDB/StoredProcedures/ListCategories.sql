/*
 EXEC [dbo].[ListCategories]
      @TenantId = 2
     ,@CategoryName = NULL
     ,@FriendlyName = NULL
     ,@IsFixedPrice = NULL
     ,@IsManufacturing = NULL
     ,@PageIndex = 1
     ,@PageSize = 50
     ,@SortBy = 'CategoryName'
     ,@SortOrder = 'ASC'
     ,@CategoryTypeId = 1
     ,@CategoryId = NULL
     ,@IsInHouseManufacturing = NULL
*/
CREATE OR ALTER PROCEDURE [dbo].[ListCategories] (
	@TenantId INT
	,@CategoryName VARCHAR(50) = NULL
	,@FriendlyName VARCHAR(50) = NULL
	,@IsFixedPrice INT = NULL
	,@IsManufacturing INT = NULL
	,@PageIndex INT = 1
	,@PageSize INT = 100
	,@SortBy VARCHAR(50) = 'CategoryName'
	,@SortOrder VARCHAR(50) = 'ASC'
	,@CategoryTypeId BIGINT = 1
	,@CategoryId BIGINT = NULL
	,@IsInHouseManufacturing INT = NULL
	)
WITH ENCRYPTION
AS
BEGIN
	SET NOCOUNT ON;

	BEGIN TRY
		DECLARE @CategorySubjectTypeId INT;

		SELECT TOP (1) @CategorySubjectTypeId = SubjectTypeId
		FROM SubjectTypes WITH (NOLOCK)
		WHERE (
				TenantId = @TenantId
				OR TenantId = 0
				)
			AND SubjectTypeName = 'Categories';

		------------------------------------------------------------------
		-- 1. Product count per category (tenant scoped)
		------------------------------------------------------------------
		DROP TABLE IF EXISTS #ProductCount;

		SELECT p.CategoryId
			,COUNT(1) AS ProductCount  
        INTO #ProductCount  
		FROM Products p WITH (NOLOCK)
		WHERE p.TenantId = @TenantId
			AND p.Status <> 3
		GROUP BY p.CategoryId;
			------------------------------------------------------------------
			-- 2. Filter + sort + page the categories
			------------------------------------------------------------------
			
		;WITH PagedCategories
		AS (
			SELECT cat.CategoryId
				,cat.CategoryName
				,parent.CategoryName AS ParentCategoryName
				,cat.FriendlyName
				,cat.RSPPercentage
				,cat.WSPPercentage
				,cat.IsFixedPrice
				,cat.IsManufacturing AS Manufacturing
				,cat.IsVisibleInAddOn AS VisibleInAddOn
				,cat.IsCommissionEnabled
				,cat.IsCommissionEnabledInterior
				,cat.IsSellByPerSQFT
				,cat.GST
				,cat.MaxDiscount
				,ISNULL(pc.ProductCount, 0) AS ProductCount
				,cat.CoverImage
				,COUNT(1) OVER () AS TotalCount
			FROM Categories cat WITH (NOLOCK)
			LEFT JOIN Categories parent WITH (NOLOCK) ON parent.CategoryId = cat.ParentCategoryId
				AND parent.TenantId = @TenantId
				AND parent.IsDeleted = 0
			LEFT JOIN #ProductCount pc ON pc.CategoryId = cat.CategoryId
			-- Filters: a NULL parameter means "no filter"
			WHERE cat.TenantId = @TenantId
				AND cat.IsDeleted = 0
				AND (
					@CategoryName IS NULL
					OR cat.CategoryName LIKE '%' + @CategoryName + '%'
					)
				AND (
					@FriendlyName IS NULL
					OR cat.FriendlyName LIKE '%' + @FriendlyName + '%'
					)
				AND (
					@CategoryId IS NULL
					OR cat.CategoryId = @CategoryId
					OR cat.ParentCategoryId = @CategoryId
					)
				AND (
					@IsFixedPrice IS NULL
					OR cat.IsFixedPrice = @IsFixedPrice
					)
				AND (
					@IsManufacturing IS NULL
					OR cat.IsManufacturing = @IsManufacturing
					)
				AND (
					@IsInHouseManufacturing IS NULL
					OR cat.IsInHouseManufacturing = @IsInHouseManufacturing
					)
				AND (
					@CategoryTypeId IS NULL
					OR cat.CategoryTypeId = @CategoryTypeId
					)
			ORDER BY CASE 
					WHEN @SortBy = 'CategoryName'
						AND @SortOrder = 'ASC'
						THEN cat.CategoryName
					END ASC
				,CASE 
					WHEN @SortBy = 'CategoryName'
						AND @SortOrder = 'DESC'
						THEN cat.CategoryName
					END DESC
				,CASE 
					WHEN @SortBy = 'ParentCategoryName'
						AND @SortOrder = 'ASC'
						THEN parent.CategoryName
					END ASC
				,CASE 
					WHEN @SortBy = 'ParentCategoryName'
						AND @SortOrder = 'DESC'
						THEN parent.CategoryName
					END DESC
				,CASE 
					WHEN @SortBy = 'FriendlyName'
						AND @SortOrder = 'ASC'
						THEN cat.FriendlyName
					END ASC
				,CASE 
					WHEN @SortBy = 'FriendlyName'
						AND @SortOrder = 'DESC'
						THEN cat.FriendlyName
					END DESC
				,CASE 
					WHEN @SortBy = 'IsFixedPrice'
						AND @SortOrder = 'ASC'
						THEN cat.IsFixedPrice
					END ASC
				,CASE 
					WHEN @SortBy = 'IsFixedPrice'
						AND @SortOrder = 'DESC'
						THEN cat.IsFixedPrice
					END DESC
				,CASE 
					WHEN @SortBy = 'IsManufacturing'
						AND @SortOrder = 'ASC'
						THEN cat.IsManufacturing
					END ASC
				,CASE 
					WHEN @SortBy = 'IsManufacturing'
						AND @SortOrder = 'DESC'
						THEN cat.IsManufacturing
					END DESC
				,CASE 
					WHEN @SortBy = 'IsVisibleInAddOn'
						AND @SortOrder = 'ASC'
						THEN cat.IsVisibleInAddOn
					END ASC
				,CASE 
					WHEN @SortBy = 'IsVisibleInAddOn'
						AND @SortOrder = 'DESC'
						THEN cat.IsVisibleInAddOn
					END DESC
				,CASE 
					WHEN @SortBy = 'IsCommissionEnabled'
						AND @SortOrder = 'ASC'
						THEN cat.IsCommissionEnabled
					END ASC
				,CASE 
					WHEN @SortBy = 'IsCommissionEnabled'
						AND @SortOrder = 'DESC'
						THEN cat.IsCommissionEnabled
					END DESC
				,CASE 
					WHEN @SortBy = 'IsCommissionEnabledInterior'
						AND @SortOrder = 'ASC'
						THEN cat.IsCommissionEnabledInterior
					END ASC
				,CASE 
					WHEN @SortBy = 'IsCommissionEnabledInterior'
						AND @SortOrder = 'DESC'
						THEN cat.IsCommissionEnabledInterior
					END DESC
				,CASE 
					WHEN @SortBy = 'IsSellByPerSQFT'
						AND @SortOrder = 'ASC'
						THEN cat.IsSellByPerSQFT
					END ASC
				,CASE 
					WHEN @SortBy = 'IsSellByPerSQFT'
						AND @SortOrder = 'DESC'
						THEN cat.IsSellByPerSQFT
					END DESC
				,CASE 
					WHEN @SortBy = 'GST'
						AND @SortOrder = 'ASC'
						THEN cat.GST
					END ASC
				,CASE 
					WHEN @SortBy = 'GST'
						AND @SortOrder = 'DESC'
						THEN cat.GST
					END DESC
				,CASE 
					WHEN @SortBy = 'MaxDiscount'
						AND @SortOrder = 'ASC'
						THEN cat.MaxDiscount
					END ASC
				,CASE 
					WHEN @SortBy = 'MaxDiscount'
						AND @SortOrder = 'DESC'
						THEN cat.MaxDiscount
					END DESC
				,CASE 
					WHEN @SortBy = 'ProductCount'
						AND @SortOrder = 'ASC'
						THEN ISNULL(pc.ProductCount, 0)
					END ASC
				,CASE 
					WHEN @SortBy = 'ProductCount'
						AND @SortOrder = 'DESC'
						THEN ISNULL(pc.ProductCount, 0)
					END DESC
				,cat.CategoryId ASC 
				OFFSET(@PageIndex - 1) * @PageSize ROWS 
                FETCH NEXT @PageSize ROWS ONLY
			)
		------------------------------------------------------------------
		-- 3. Enrich only the page rows (view count, share count, has-products flag)
		------------------------------------------------------------------
		SELECT pg.CategoryId
			,pg.CategoryName
			,pg.ParentCategoryName
			,pg.FriendlyName
			,pg.RSPPercentage
			,pg.WSPPercentage
			,pg.IsFixedPrice
			,pg.Manufacturing
			,pg.VisibleInAddOn
			,pg.IsCommissionEnabled
			,pg.IsCommissionEnabledInterior
			,pg.IsSellByPerSQFT
			,pg.GST
			,pg.MaxDiscount
			,pg.ProductCount
			,ISNULL(vc.ViewCount, 0) AS ViewCount
			,ISNULL(sc.SharedCount, 0) AS SharedCount
			,CAST(CASE 
					WHEN pg.ProductCount > 0
						OR EXISTS (
							SELECT 1 -- any child category with products?
							FROM Categories child WITH (NOLOCK)
							JOIN #ProductCount childPc ON childPc.CategoryId = child.CategoryId
							WHERE child.ParentCategoryId = pg.CategoryId
								AND child.TenantId = @TenantId
								AND child.IsDeleted = 0
								AND childPc.ProductCount > 0
							)
						THEN 1
					ELSE 0
					END AS BIT) AS CategoryHasProducts
			,pg.CoverImage
			,pg.TotalCount
		FROM PagedCategories pg
		OUTER APPLY (
			SELECT COUNT(1) AS ViewCount
			FROM CategoriesAnonymousViews cav WITH (NOLOCK)
			WHERE cav.CategoriesId = pg.CategoryId
			) vc
		OUTER APPLY (
			SELECT COUNT(1) AS SharedCount
			FROM SharingActivityLog sal WITH (NOLOCK)
			WHERE sal.SubjectId = pg.CategoryId
				AND (
					@CategorySubjectTypeId IS NULL
					OR sal.SubjectTypeId = @CategorySubjectTypeId
					)
			) sc;
	END TRY

	BEGIN CATCH
		DROP TABLE IF EXISTS #ProductCount;
        
			DECLARE @ObjectName VARCHAR(500) = OBJECT_NAME(@@PROCID)
				,@ErrorMsg VARCHAR(MAX) = ERROR_MESSAGE();

		EXEC dbo.SaveDBErrorLog @ObjectName = @ObjectName
			,@ErrorMsg = @ErrorMsg;

		THROW;
	END CATCH
END
GO


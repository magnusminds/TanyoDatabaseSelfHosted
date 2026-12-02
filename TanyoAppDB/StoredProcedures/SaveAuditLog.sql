CREATE PROCEDURE [dbo].[SaveAuditLog] (
	@TenantId BIGINT
	,@TableName VARCHAR(100)
	,@TableKeys VARCHAR(MAX)
	,@UserId BIGINT
	,@AuditedColumns VARCHAR(MAX) = NULL -- Optional: e.g. 'CostPrice' or 'Width,Height,CostPrice'
	)
WITH ENCRYPTION
AS
BEGIN
	SET NOCOUNT ON;

	BEGIN TRY
		IF ISNULL(TRIM(@TableKeys), '') = ''
			OR ISNULL(TRIM(@TableName), '') = ''
		BEGIN
			RETURN;
		END;

		-- 1. Resolve table name (handles 'Product' vs 'Products')
		DECLARE @ActualTableName NVARCHAR(128) = @TableName;

		IF OBJECT_ID(QUOTENAME(@ActualTableName), 'U') IS NULL
		BEGIN
			IF OBJECT_ID(QUOTENAME(@ActualTableName + 's'), 'U') IS NOT NULL
				SET @ActualTableName = @ActualTableName + 's';
			ELSE
				RETURN;
		END;

		-- 2. Detect Primary Key column reliably using sys.indexes
		DECLARE @KeyColumnName NVARCHAR(128);

		SELECT TOP 1 @KeyColumnName = col.name
		FROM sys.indexes idx
		INNER JOIN sys.index_columns idxCol ON idx.object_id = idxCol.object_id
			AND idx.index_id = idxCol.index_id
		INNER JOIN sys.columns col ON idx.object_id = col.object_id
			AND idxCol.column_id = col.column_id
		WHERE idx.object_id = OBJECT_ID(@ActualTableName)
			AND idx.is_primary_key = 1;

		-- Fallback conventions
		IF @KeyColumnName IS NULL
		BEGIN
			IF COL_LENGTH(@ActualTableName, @TableName + 'Id') IS NOT NULL
				SET @KeyColumnName = @TableName + 'Id';
			ELSE IF COL_LENGTH(@ActualTableName, 'ProductId') IS NOT NULL
				SET @KeyColumnName = 'ProductId';
			ELSE IF COL_LENGTH(@ActualTableName, 'Id') IS NOT NULL
				SET @KeyColumnName = 'Id';
		END;

		IF @KeyColumnName IS NULL
			RETURN;

		-- 3. Check for TenantId column
		DECLARE @HasTenantId BIT = IIF(COL_LENGTH(@ActualTableName, 'TenantId') IS NOT NULL, 1, 0);

		-- 4. Parse incoming Keys into temp table
		DROP TABLE IF EXISTS #TargetKeys;
			CREATE TABLE #TargetKeys (TableKey BIGINT PRIMARY KEY);

		INSERT INTO #TargetKeys (TableKey)
		SELECT DISTINCT TRY_CAST(TRIM(value) AS BIGINT)
		FROM STRING_SPLIT(@TableKeys, ',')
		WHERE TRY_CAST(TRIM(value) AS BIGINT) IS NOT NULL;

		IF NOT EXISTS (
				SELECT 1
				FROM #TargetKeys
				)
		BEGIN
			DROP TABLE IF EXISTS #TargetKeys;
				RETURN;
		END;

		-- 5. Extract live fields dynamically using proper FOR JSON syntax
		DROP TABLE IF EXISTS #LiveFields;
			CREATE TABLE #LiveFields (
				TableKey BIGINT
				,FieldName VARCHAR(100)
				,CaptionName VARCHAR(100)
				,NewVal VARCHAR(MAX)
				);

		DECLARE @Sql NVARCHAR(MAX);

		SET @Sql = N'
            INSERT INTO #LiveFields (TableKey, FieldName, CaptionName, NewVal)
            SELECT 
                 k.TableKey
                ,j.[key] AS FieldName
                ,j.[key] AS CaptionName
                ,CAST(j.[value] AS VARCHAR(MAX)) AS NewVal
            FROM #TargetKeys k
            CROSS APPLY (
                SELECT [key], [value]
                FROM OPENJSON((
                    SELECT *
                    FROM ' + QUOTENAME(@ActualTableName) + N' t WITH (NOLOCK)
                    WHERE t.' + QUOTENAME(@KeyColumnName) + N' = k.TableKey
                    ' + CASE 
				WHEN @HasTenantId = 1
					THEN N'AND t.TenantId = @TenantId '
				ELSE N''
				END + N'
                    FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
                ))
            ) j
            WHERE j.[key] NOT IN (
			''' + @KeyColumnName + N''',
			''CreatedBy'',''CreatedDate'',''CreatedUTCDate'',
			''UpdatedBy'',''UpdatedDate'',''UpdatedUTCDate'',
			''TenantId'',''IsDeleted'',''RowVersion'',''Timestamp''
		)
		' + CASE 
				WHEN @AuditedColumns IS NOT NULL 
				THEN N'AND j.[key] IN (SELECT TRIM(value) FROM STRING_SPLIT(@AuditedColumns, '',''))' 
				ELSE N'' 
				END + N';';

		EXEC sp_executesql @Sql
			,N'@TenantId BIGINT, @AuditedColumns VARCHAR(MAX)'
			,@TenantId = @TenantId
			,@AuditedColumns = @AuditedColumns;

		-- 6. Compare with previous values in AuditLogs and insert changed rows
		DECLARE @dtOffset DATETIMEOFFSET = SYSDATETIMEOFFSET()
			,@dtUTC DATETIME = GETUTCDATE();;

		WITH LatestAudit
		AS (
			SELECT lf.TableKey
				,lf.FieldName
				,lf.CaptionName
				,lf.NewVal
				,prev.OldVal
			FROM #LiveFields lf
			OUTER APPLY (
				SELECT TOP 1 a.NewValue AS OldVal
				FROM dbo.AuditLogs a WITH (NOLOCK)
				WHERE a.TableKey = lf.TableKey
					AND a.TableName IN (
						@TableName
						,@ActualTableName
						)
					AND a.FieldName = lf.FieldName
				ORDER BY a.AuditLogId DESC
				) prev
			)
		INSERT INTO dbo.AuditLogs (
			TableKey
			,TableName
			,FieldName
			,CaptionName
			,OldValue
			,NewValue
			,Actions
			,CreatedBy
			,CreatedDate
			,CreatedUTCDate
			)
		SELECT la.TableKey
			,@TableName
			,la.FieldName
			,la.CaptionName
			,la.OldVal
			,la.NewVal
			,'UPDATE'
			,@UserId
			,@dtOffset
			,@dtUTC
		FROM LatestAudit la
		WHERE (la.OldVal <> la.NewVal)
			OR (
				la.OldVal IS NULL
				AND la.NewVal IS NOT NULL);

		DROP TABLE IF EXISTS #TargetKeys;
		DROP TABLE IF EXISTS #LiveFields;
		END TRY
	    BEGIN CATCH
        DROP TABLE IF EXISTS #TargetKeys;
        DROP TABLE IF EXISTS #LiveFields;
        DECLARE @ObjectName VARCHAR(500) = OBJECT_NAME(@@PROCID)
               ,@ErrorMsg VARCHAR(MAX) = ERROR_MESSAGE();
        EXEC dbo.SaveDBErrorLog 
            @ObjectName = @ObjectName
            ,@ErrorMsg = @ErrorMsg;
    END CATCH
END;
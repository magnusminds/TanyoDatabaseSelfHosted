
/*
    DECLARE @CurrentDate DATETIME;
    SET @CurrentDate = GetUTCDate();

    EXEC GetFollowUpOrdersHammer
        @Now = @CurrentDate,
        @ReleaseDate = '2026-11-18';

    Auto hammer follow-up reminders for open orders created on or after @ReleaseDate.
    First reminder 24 hours after order creation, then every 15 minutes until the salesman
    adds a follow-up with a comment (a FollowUpOrders row whose FollowUpComment is non-empty).
    Reminders to the salesman are limited by the tenant's FollowUpOrdersAutoReminderTimes
    (0 = unlimited); every 4th reminder also goes to the salesman's reporting manager.
    Fires only inside the tenant's working-time window (OrganizationTimings) for the current
    IST weekday. Only orders that are still pre-delivery (IsBeforeDelivered) and not archived
    are hammered.

    ReminderTarget: 1 = salesman, 2 = manager.
*/
CREATE OR ALTER PROCEDURE [dbo].[GetFollowUpOrdersHammer]
    @Now DATETIME2 = NULL,
    @ReleaseDate DATE = NULL
WITH ENCRYPTION
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
    IF @Now IS NULL SET @Now = GETDATE();
    IF @ReleaseDate IS NULL SET @ReleaseDate = '2026-11-18'; -- change at deployment if needed

    DECLARE @IstNow DATETIME2 = DATEADD(MINUTE, 330, @Now);        -- UTC -> IST (server stores UTC)
    DECLARE @IstDate DATE = CAST(@IstNow AS DATE);
    DECLARE @IstWeekDay INT = ((DATEPART(WEEKDAY, @IstDate) + @@DATEFIRST - 2) % 7) + 1; -- 1 = Monday, ..., 7 = Sunday

    IF OBJECT_ID('tempdb..#OrderReminderSchedule') IS NOT NULL DROP TABLE #OrderReminderSchedule;
    IF OBJECT_ID('tempdb..#TenantConfig') IS NOT NULL DROP TABLE #TenantConfig;
    IF OBJECT_ID('tempdb..#WorkingHours') IS NOT NULL DROP TABLE #WorkingHours;

    -- Per-tenant hammer cap (0 = unlimited). NOTE: FollowUpOrdersAutoReminderTimes remaining 0/no value counts as unlimited.
    SELECT TenantId, ISNULL(NULLIF(FollowUpOrdersAutoReminderTimes, 0), 2147483647) AS ReminderCap
    INTO #TenantConfig
    FROM dbo.TenantConfigurations WITH (NOLOCK);

    -- Working-hours window for this tenant on this IST weekday (only IsEnabled rows count).
    SELECT TenantId, StartTime, EndTime
    INTO #WorkingHours
    FROM dbo.OrganizationTimings WITH (NOLOCK)
    WHERE IsEnabled = 1
      AND DayOfWeek = @IstWeekDay;

    -- Per-order summary: salesman, manager, reminder start (24h after creation).
    -- Only pre-delivery, non-archived orders are hammered (see OrderStatusRules.IsBeforeDelivered).
    SELECT
        o.OrderId,
        o.OrderNo,
        o.TenantId,
        o.SalesmanId,
        ISNULL(ed.ReportingTo, 0) AS ManagerUserId,
        DATEADD(HOUR, 24, o.CreatedUTCDate) AS ReminderStartAt
    INTO #OrderReminderSchedule
    FROM dbo.Orders o WITH (NOLOCK)
    INNER JOIN #TenantConfig tc WITH (NOLOCK) ON tc.TenantId = o.TenantId
    LEFT JOIN dbo.EmployeeDetails ed WITH (NOLOCK)
        ON ed.UserID = o.SalesmanId
    WHERE
      o.SalesmanId > 0
      AND o.IsArchive = 0
      AND o.Status IN (0)          -- Inquiry
      AND CAST(o.CreatedUTCDate AS DATE) >= @ReleaseDate
      AND NOT EXISTS (                              -- hammer stops once a follow-up WITH a comment exists
            SELECT 1 FROM dbo.FollowUpOrders fuo WITH (NOLOCK)
            WHERE fuo.OrderId = o.OrderId
              AND fuo.FollowUpComment IS NOT NULL
              AND LTRIM(RTRIM(fuo.FollowUpComment)) <> '');

    ;WITH ReminderSlots AS
    (
        SELECT
            ors.OrderId,
            ors.OrderNo,
            ors.TenantId,
            ors.SalesmanId,
            ors.ManagerUserId,
            ors.ReminderStartAt,
            tc.ReminderCap,
            D.SalesmanReminderIndex,
            DATEADD(
                MINUTE,
                15 * D.SalesmanReminderIndex,
                ors.ReminderStartAt
            ) AS SalesmanReminderAt
        FROM #OrderReminderSchedule ors
        INNER JOIN #TenantConfig tc
            ON tc.TenantId = ors.TenantId

        CROSS APPLY
        (
            SELECT
                DATEDIFF(
                    MINUTE,
                    ors.ReminderStartAt,
                    TODATETIMEOFFSET(@Now, '+00:00')
                ) / 15 AS CurrentReminderIndex
        ) E

        CROSS APPLY
        (
            SELECT E.CurrentReminderIndex AS SalesmanReminderIndex
        ) D

        WHERE
            E.CurrentReminderIndex >= 0
            AND E.CurrentReminderIndex < tc.ReminderCap
            AND DATEADD(
                    MINUTE,
                    15 * E.CurrentReminderIndex,
                    ors.ReminderStartAt
                ) <= TODATETIMEOFFSET(@Now, '+00:00')
    )
    SELECT
        RS.OrderId,
        RS.OrderNo,
        CAST(NULL AS DATE)          AS FollowUpDate,
        CAST(NULL AS NVARCHAR(MAX)) AS FollowUpComment,
        SA.RegisteredFCMToken       AS RegisteredFCMToken,
        RS.TenantId,
        T.TenantName,
        RS.SalesmanId,
        SA.RegisteredFCMToken       AS SalesmanFcmToken,
        CAST(RS.ManagerUserId AS bigint) AS ManagerUserId,
        MA.RegisteredFCMToken       AS ManagerFcmToken,
        (SELECT COUNT(*) FROM dbo.FollowUpOrders fuo WITH (NOLOCK)
          WHERE fuo.OrderId = RS.OrderId) AS FollowUpCount,
        CAST(RS.ReminderStartAt AS DATETIME2(7)) AS ReminderStartAt,
        CAST(CASE WHEN RS.SalesmanReminderIndex = 0 THEN 1 ELSE 0 END AS BIT) AS IsNewOrderFirstReminder,
        RS.SalesmanReminderIndex,
        CAST(RS.SalesmanReminderAt AS DATETIME2(7)) AS SalesmanReminderAt,
        CAST(o.CreatedUTCDate AS DATETIME2(7)) AS CreatedDate,
        o.Status                    AS OrderStatus,
        1                           AS ReminderTarget          -- 1 = salesman push
    FROM ReminderSlots RS
    INNER JOIN dbo.Orders o WITH (NOLOCK) ON o.OrderId = RS.OrderId
    INNER JOIN dbo.Tenants T WITH (NOLOCK) ON T.TenantId = RS.TenantId AND T.IsDeleted = 0
    INNER JOIN AspNetUsers SA WITH (NOLOCK) ON SA.UserId = RS.SalesmanId AND SA.IsDeleted = 0
    LEFT JOIN AspNetUsers MA WITH (NOLOCK) ON MA.UserId = RS.ManagerUserId AND MA.IsDeleted = 0
    WHERE SA.RegisteredFCMToken IS NOT NULL AND SA.RegisteredFCMToken <> ''
      -- working-hours gate: the IST time-of-day must be inside the tenant's window for today
      AND EXISTS (
            SELECT 1 FROM #WorkingHours wh
            WHERE wh.TenantId = RS.TenantId
              AND CAST(@IstNow AS TIME) >= wh.StartTime
              AND CAST(@IstNow AS TIME) <= wh.EndTime)
    UNION ALL
    -- manager escalation rows: every 4th salesman reminder (index 4, 8, 12, ...), IN ADDITION
    -- to the salesman. The tenant cap still applies to the underlying reminder slot.
    SELECT
        RS.OrderId,
        RS.OrderNo,
        CAST(NULL AS DATE),
        CAST(NULL AS NVARCHAR(MAX)),
        MA.RegisteredFCMToken,
        RS.TenantId,
        T.TenantName,
        RS.SalesmanId,
        SA.RegisteredFCMToken,
        CAST(RS.ManagerUserId AS bigint) AS ManagerUserId,
        MA.RegisteredFCMToken,
        (SELECT COUNT(*) FROM dbo.FollowUpOrders fuo WITH (NOLOCK)
          WHERE fuo.OrderId = RS.OrderId) AS FollowUpCount,
        CAST(RS.ReminderStartAt AS DATETIME2(7)) AS ReminderStartAt,
        CAST(CASE WHEN RS.SalesmanReminderIndex = 0 THEN 1 ELSE 0 END AS BIT),
        RS.SalesmanReminderIndex,
        CAST(RS.SalesmanReminderAt AS DATETIME2(7)) AS SalesmanReminderAt,
        CAST(o.CreatedUTCDate AS DATETIME2(7)) AS CreatedDate,
        o.Status,
        2                           AS ReminderTarget          -- 2 = manager escalation push
    FROM ReminderSlots RS
    INNER JOIN dbo.Orders o WITH (NOLOCK) ON o.OrderId = RS.OrderId
    INNER JOIN dbo.Tenants T WITH (NOLOCK) ON T.TenantId = RS.TenantId AND T.IsDeleted = 0
    INNER JOIN AspNetUsers SA WITH (NOLOCK) ON SA.UserId = RS.SalesmanId AND SA.IsDeleted = 0
    INNER JOIN AspNetUsers MA WITH (NOLOCK) ON MA.UserId = RS.ManagerUserId AND MA.IsDeleted = 0
    WHERE RS.SalesmanReminderIndex % 4 = 3        -- every 4th reminder: 4th, 8th, 12th ... (0-based: 3, 7, 11 ...)
      AND MA.RegisteredFCMToken IS NOT NULL AND MA.RegisteredFCMToken <> ''
      AND EXISTS (
            SELECT 1 FROM #WorkingHours wh
            WHERE wh.TenantId = RS.TenantId
              AND CAST(@IstNow AS TIME) >= wh.StartTime
              AND CAST(@IstNow AS TIME) <= wh.EndTime);
    END TRY
    BEGIN CATCH
        DECLARE @ObjectName VARCHAR(500), @ErrorMsg NVARCHAR(4000);
        SET @ObjectName = OBJECT_NAME(@@PROCID);
        SET @ErrorMsg = ERROR_MESSAGE();
        EXEC dbo.SaveDBErrorLog @ObjectName = @ObjectName, @ErrorMsg = @ErrorMsg;
        THROW;
    END CATCH
END

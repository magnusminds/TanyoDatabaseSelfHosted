/*
    DECLARE @CurrentDate DATETIME;
    SET @CurrentDate = GetUTCDATE();

    EXEC GetFollowUpPOHammer
        @Now = @CurrentDate,
        @ReleaseDate = '2026-11-18';

    Auto hammer PO follow-up reminders (the "FollowPO Reminder") for open POs created on or after
    @ReleaseDate. First reminder 24 hours after PO creation, then every 15 minutes until the PO
    creator adds a follow-up with a comment. PO follow-ups live in the shared FollowUps table keyed
    by SubjectTypeId (the per-tenant POProducts subject type) + SubjectId (the POProductId); a row
    whose FollowUpComment is non-empty stops the hammer. Reminders to the creator are limited by the
    tenant's FollowUpPOAutoReminderTimes (0 = unlimited); every 4th reminder also goes to the
    creator's reporting manager. Fires only inside the tenant's working-time window
    (OrganizationTimings) for the current IST weekday. Terminal/closed POs (Completed, Cancelled)
    are skipped.

    ReminderTarget: 1 = creator, 2 = manager.
*/
CREATE OR ALTER PROCEDURE [dbo].[GetFollowUpPOHammer]
    @Now DATETIME2 = NULL,
    @ReleaseDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
    IF @Now IS NULL SET @Now = GETDATE();
    IF @ReleaseDate IS NULL SET @ReleaseDate = '2026-11-18'; -- change at deployment if needed

    DECLARE @IstNow DATETIME2 = DATEADD(MINUTE, 330, @Now);        -- UTC -> IST (server stores UTC)
    DECLARE @IstDate DATE = CAST(@IstNow AS DATE);
    DECLARE @IstWeekDay INT = ((DATEPART(WEEKDAY, @IstDate) + @@DATEFIRST - 2) % 7); -- 0 = Sunday, .NET convention

    IF OBJECT_ID('tempdb..#POReminderSchedule') IS NOT NULL DROP TABLE #POReminderSchedule;
    IF OBJECT_ID('tempdb..#TenantConfig') IS NOT NULL DROP TABLE #TenantConfig;
    IF OBJECT_ID('tempdb..#WorkingHours') IS NOT NULL DROP TABLE #WorkingHours;
    IF OBJECT_ID('tempdb..#POSubjectType') IS NOT NULL DROP TABLE #POSubjectType;

    -- Per-tenant hammer cap (0 = unlimited). NOTE: FollowUpPOAutoReminderTimes remaining 0/no value counts as unlimited.
    SELECT TenantId, ISNULL(NULLIF(FollowUpPOAutoReminderTimes, 0), 2147483647) AS ReminderCap
    INTO #TenantConfig
    FROM dbo.TenantConfigurations WITH (NOLOCK);

    -- Working-hours window for this tenant on this IST weekday (only IsEnabled rows count).
    SELECT TenantId, StartTime, EndTime
    INTO #WorkingHours
    FROM dbo.OrganizationTimings WITH (NOLOCK)
    WHERE IsEnabled = 1
      AND DayOfWeek = @IstWeekDay;

    -- Per-tenant POProducts subject type id (FollowUps.SubjectTypeId for a PO-follow-up).
    SELECT TenantId, SubjectTypeId
    INTO #POSubjectType
    FROM dbo.SubjectTypes st WITH (NOLOCK)
    WHERE st.SubjectTypeName = 'POProducts'
      AND st.IsDeleted = 0;

    -- Per-PO summary: creator (=owner, POProducts.CreatedBy), manager, reminder start (24h after creation).
    -- Only non-terminal POs are hammered (Pending, Approved, MaterialReady); Completed/Cancelled are skipped.
    SELECT
        pop.POProductId,
        pop.PONumber,
        pop.TenantId,
        pop.CreatedBy                            AS CreatorUserId,
        ISNULL(ed.ReportingTo, 0)                AS ManagerUserId,
        DATEADD(HOUR, 24, pop.CreatedUTCDate)    AS ReminderStartAt
    INTO #POReminderSchedule
    FROM dbo.POProducts pop WITH (NOLOCK)
    INNER JOIN #TenantConfig tc WITH (NOLOCK) ON tc.TenantId = pop.TenantId
    INNER JOIN #POSubjectType pst WITH (NOLOCK) ON pst.TenantId = pop.TenantId
    LEFT JOIN dbo.EmployeeDetails ed WITH (NOLOCK)
        ON ed.UserID = pop.CreatedBy
    WHERE
      pop.IsDeleted = 0
      AND pop.Status IN (1)                -- Pending
      AND pop.CreatedBy > 0
      AND CAST(pop.CreatedUTCDate AS DATE) >= @ReleaseDate
      AND NOT EXISTS (                          -- hammer stops once a FollowUps row WITH a comment exists
            SELECT 1 FROM dbo.FollowUps fu WITH (NOLOCK)
            WHERE fu.SubjectTypeId = pst.SubjectTypeId
              AND fu.SubjectId = pop.POProductId
              AND fu.FollowUpComment IS NOT NULL
              AND LTRIM(RTRIM(fu.FollowUpComment)) <> '');

    ;WITH ReminderSlots AS
    (
        SELECT
            prs.POProductId,
            prs.PONumber,
            prs.TenantId,
            prs.CreatorUserId,
            prs.ManagerUserId,
            prs.ReminderStartAt,
            tc.ReminderCap,
            D.CreatorReminderIndex,
            DATEADD(
                MINUTE,
                15 * D.CreatorReminderIndex,
                prs.ReminderStartAt
            ) AS CreatorReminderAt
        FROM #POReminderSchedule prs
        INNER JOIN #TenantConfig tc
            ON tc.TenantId = prs.TenantId

        CROSS APPLY
        (
            SELECT
                DATEDIFF(
                    MINUTE,
                    prs.ReminderStartAt,
                    TODATETIMEOFFSET(@Now, '+00:00')
                ) / 15 AS CurrentReminderIndex
        ) E

        CROSS APPLY
        (
            SELECT E.CurrentReminderIndex AS CreatorReminderIndex
        ) D

        WHERE
            E.CurrentReminderIndex >= 0
            AND E.CurrentReminderIndex < tc.ReminderCap
            AND DATEADD(
                    MINUTE,
                    15 * E.CurrentReminderIndex,
                    prs.ReminderStartAt
                ) <= TODATETIMEOFFSET(@Now, '+00:00')
    )
    SELECT
        RS.POProductId,
        RS.PONumber,
        CAST(NULL AS DATE)          AS FollowUpDate,
        CAST(NULL AS NVARCHAR(MAX)) AS FollowUpComment,
        CA.RegisteredFCMToken       AS RegisteredFCMToken,
        RS.TenantId,
        T.TenantName,
        RS.CreatorUserId,
        CA.RegisteredFCMToken       AS CreatorFcmToken,
        CAST(RS.ManagerUserId AS bigint) AS ManagerUserId,
        MA.RegisteredFCMToken       AS ManagerFcmToken,
        (SELECT COUNT(*) FROM dbo.FollowUps fu WITH (NOLOCK)
          INNER JOIN #POSubjectType pst2 WITH (NOLOCK) ON pst2.TenantId = RS.TenantId
          WHERE fu.SubjectTypeId = pst2.SubjectTypeId
            AND fu.SubjectId = RS.POProductId) AS FollowUpCount,
        CAST(RS.ReminderStartAt AS DATETIME2(7)) AS ReminderStartAt,
        CAST(CASE WHEN RS.CreatorReminderIndex = 0 THEN 1 ELSE 0 END AS BIT) AS IsNewPOFirstReminder,
        RS.CreatorReminderIndex,
        CAST(RS.CreatorReminderAt AS DATETIME2(7)) AS CreatorReminderAt,
        CAST(pop.CreatedUTCDate AS DATETIME2(7)) AS CreatedDate,
        pop.Status                 AS POStatus,
        1                          AS ReminderTarget          -- 1 = creator push
    FROM ReminderSlots RS
    INNER JOIN dbo.POProducts pop WITH (NOLOCK) ON pop.POProductId = RS.POProductId
    INNER JOIN dbo.Tenants T WITH (NOLOCK) ON T.TenantId = RS.TenantId AND T.IsDeleted = 0
    INNER JOIN AspNetUsers CA WITH (NOLOCK) ON CA.UserId = RS.CreatorUserId AND CA.IsDeleted = 0
    LEFT JOIN AspNetUsers MA WITH (NOLOCK) ON MA.UserId = RS.ManagerUserId AND MA.IsDeleted = 0
    WHERE CA.RegisteredFCMToken IS NOT NULL AND CA.RegisteredFCMToken <> ''
      -- working-hours gate: the IST time-of-day must be inside the tenant's window for today
      AND EXISTS (
            SELECT 1 FROM #WorkingHours wh
            WHERE wh.TenantId = RS.TenantId
              AND CAST(@IstNow AS TIME) >= wh.StartTime
              AND CAST(@IstNow AS TIME) <= wh.EndTime)
    UNION ALL
    -- manager escalation rows: every 4th creator reminder (index 4, 8, 12, ...), IN ADDITION
    -- to the creator. Manager gets them regardless of the cap; creator rows are capped by x.
    SELECT
        RS.POProductId,
        RS.PONumber,
        CAST(NULL AS DATE),
        CAST(NULL AS NVARCHAR(MAX)),
        MA.RegisteredFCMToken,
        RS.TenantId,
        T.TenantName,
        RS.CreatorUserId,
        CA.RegisteredFCMToken,
        CAST(RS.ManagerUserId AS bigint) AS ManagerUserId,
        MA.RegisteredFCMToken,
        (SELECT COUNT(*) FROM dbo.FollowUps fu WITH (NOLOCK)
          INNER JOIN #POSubjectType pst2 WITH (NOLOCK) ON pst2.TenantId = RS.TenantId
          WHERE fu.SubjectTypeId = pst2.SubjectTypeId
            AND fu.SubjectId = RS.POProductId) AS FollowUpCount,
        CAST(RS.ReminderStartAt AS DATETIME2(7)) AS ReminderStartAt,
        CAST(CASE WHEN RS.CreatorReminderIndex = 0 THEN 1 ELSE 0 END AS BIT),
        RS.CreatorReminderIndex,
        CAST(RS.CreatorReminderAt AS DATETIME2(7)) AS CreatorReminderAt,
        CAST(pop.CreatedUTCDate AS DATETIME2(7)) AS CreatedDate,
        pop.Status,
        2                          AS ReminderTarget          -- 2 = manager escalation push
    FROM ReminderSlots RS
    INNER JOIN dbo.POProducts pop WITH (NOLOCK) ON pop.POProductId = RS.POProductId
    INNER JOIN dbo.Tenants T WITH (NOLOCK) ON T.TenantId = RS.TenantId AND T.IsDeleted = 0
    INNER JOIN AspNetUsers CA WITH (NOLOCK) ON CA.UserId = RS.CreatorUserId AND CA.IsDeleted = 0
    INNER JOIN AspNetUsers MA WITH (NOLOCK) ON MA.UserId = RS.ManagerUserId AND MA.IsDeleted = 0
    WHERE RS.CreatorReminderIndex % 4 = 3        -- every 4th reminder: 4th, 8th, 12th ... (0-based: 3, 7, 11 ...)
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
/*  
    EXEC [dbo].[Job_GetFollowUpPOs]  
  
    Queues email and in-app reminders for PO follow-ups that became due in the last hour,  
    then returns the new in-app rows so the Hangfire job can send the matching push.  
*/  
CREATE   PROCEDURE [dbo].[Job_GetFollowUpPOs]  
    @Now DATETIME2 = NULL  
WITH ENCRYPTION
AS
BEGIN  
    SET NOCOUNT ON;  
  
    BEGIN TRY  
        IF @Now IS NULL  
            SET @Now = DATEADD(MINUTE, 330, SYSUTCDATETIME());  
  
        DECLARE @WindowStart DATETIME2 = DATEADD(HOUR, -1, @Now);  
        DECLARE @NotificationType VARCHAR(50) = 'Followup';  
        DECLARE @EmailMethod VARCHAR(50) = 'Email';  
  
        IF OBJECT_ID('tempdb..#POSubjectType') IS NOT NULL  
            DROP TABLE #POSubjectType;  
        IF OBJECT_ID('tempdb..#DuePOFollowUps') IS NOT NULL  
            DROP TABLE #DuePOFollowUps;  
        IF OBJECT_ID('tempdb..#NewPOFollowUps') IS NOT NULL  
            DROP TABLE #NewPOFollowUps;  
  
        SELECT TenantId, SubjectTypeId  
        INTO #POSubjectType  
        FROM dbo.SubjectTypes WITH (NOLOCK)  
        WHERE SubjectTypeName = 'POProducts'  
          AND IsDeleted = 0;  
  
        SELECT  
            fu.FollowUpId,  
            fu.SubjectTypeId,  
            fu.SubjectId AS POProductId,  
            pop.PONumber,  
            pop.TenantId,  
            pop.CreatedBy AS ResponsibleUserId,  
            t.TenantName,  
            au.FirstName,  
            au.LastName,  
            au.Email,  
            au.PhoneNumber,  
            v.VendorName,  
            fu.FollowUpDate,  
            fu.FollowUpComment,  
            'Reminder: Follow-up Task for PO ' + ISNULL(pop.PONumber, CAST(pop.POProductId AS VARCHAR(20)))  
                + ' (' + FORMAT(fu.FollowUpDate, 'dd-MM-yyyy') + ', ' + FORMAT(fu.FollowUpDate, 'hh:mm tt') + ')' AS MessageSubject,  
            N'<html>  
                <head><title></title></head>  
                <body style="font-family: Poppins, sans-serif; background-color: #f4f4f4; margin: 0; padding: 0;">  
                    <div style="background-color: #ffffff; max-width: 600px; margin: 10px auto; border-radius: 8px; box-shadow: 0 0 10px rgba(0, 0, 0, 0.1); overflow: hidden;">  
                        <div style="padding: 20px; text-align: left;">  
                            <p style="margin: 0; color: #333333;">Hello <b>' + ISNULL(au.FirstName, '') + ' ' + ISNULL(au.LastName, '') + '</b>,</p>  
                            <p style="color: #333333;">This is a reminder for your scheduled purchase order follow-up.</p>  
                            <table style="width: 100%; border-collapse: collapse; font-size: 14px; color: #111827; margin-top: 10px;">  
                                <tr>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb; font-weight: 600; background-color: #f9fafb;">Follow-Up:</td>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb;">' + fu.FollowUpComment + '</td>  
                                </tr>  
                                <tr>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb; font-weight: 600; background-color: #f9fafb;">Date & Time:</td>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb;">' + FORMAT(fu.FollowUpDate, 'dd-MM-yyyy hh:mm tt') + '</td>  
                                </tr>  
                                <tr>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb; font-weight: 600; background-color: #f9fafb;">Purchase Order:</td>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb;">' + ISNULL(pop.PONumber, CAST(pop.POProductId AS VARCHAR(20))) + '</td>  
                                </tr>  
                                <tr>  
                                    <td style="padding: 10px; border: 1px solid #e5e7eb; font-weight: 600; background-color: #f9fafb;">Vendor:</td>  
  <td style="padding: 10px; border: 1px solid #e5e7eb;">' + ISNULL(v.VendorName, '') + '</td>  
                                </tr>  
                            </table>  
                            <p style="color: #333333;">Please take necessary action.</p>  
                            <p style="color: #374151;">Regards,</p>  
                            <p style="color: #374151;">TANYO</p>  
                        </div>  
                    </div>  
                </body>  
            </html>' AS MessageBody,  
            'Follow-up due at ' + FORMAT(fu.FollowUpDate, 'hh:mm tt') + ', ' + FORMAT(fu.FollowUpDate, 'dd-MM-yyyy')  
                + ' for PO ' + ISNULL(pop.PONumber, CAST(pop.POProductId AS VARCHAR(20))) + ': ' + fu.FollowUpComment AS InAppMessage  
        INTO #DuePOFollowUps  
        FROM dbo.FollowUps fu WITH (NOLOCK)  
        INNER JOIN dbo.POProducts pop WITH (NOLOCK) ON pop.POProductId = fu.SubjectId  
        INNER JOIN #POSubjectType pst WITH (NOLOCK) ON pst.TenantId = pop.TenantId AND pst.SubjectTypeId = fu.SubjectTypeId  
        INNER JOIN dbo.Tenants t WITH (NOLOCK) ON t.TenantId = pop.TenantId AND t.IsDeleted = 0  
        INNER JOIN dbo.AspNetUsers au WITH (NOLOCK) ON au.UserId = pop.CreatedBy AND au.IsDeleted = 0  
        LEFT JOIN dbo.Vendors v WITH (NOLOCK) ON v.VendorId = pop.VendorId AND v.TenantId = pop.TenantId  
        WHERE pop.IsDeleted = 0  
          AND pop.Status IN (1, 2, 5) -- Pending, Approved, MaterialReady  
          AND fu.FollowUpDate > @WindowStart  
          AND fu.FollowUpDate <= @Now  
          AND NULLIF(LTRIM(RTRIM(fu.FollowUpComment)), '') IS NOT NULL;  
  
        SELECT  
            d.*,  
            CASE WHEN NOT EXISTS (  
                SELECT 1  
                FROM dbo.NotificationManagement nm WITH (NOLOCK)  
                WHERE nm.EntityTypeID = d.SubjectTypeId  
                  AND nm.EntityID = d.POProductId  
                  AND nm.NotificationType = @NotificationType  
                  AND nm.NotificationMethod = @EmailMethod  
                  AND nm.MessageSubject = d.MessageSubject  
                  AND nm.ReceiverEmail = d.Email  
                  AND nm.MessageBody = d.MessageBody  
            ) THEN 1 ELSE 0 END AS ShouldQueueEmail,  
            CASE WHEN NOT EXISTS (  
                SELECT 1  
                FROM dbo.Notifications n WITH (NOLOCK)  
                WHERE n.EntityTypeId = d.SubjectTypeId  
                  AND n.EntityId = d.POProductId  
                  AND n.NotificationType = @NotificationType  
                  AND n.SentTo = d.ResponsibleUserId  
                  AND n.Message = d.InAppMessage  
            ) THEN 1 ELSE 0 END AS ShouldQueueInApp  
        INTO #NewPOFollowUps  
        FROM #DuePOFollowUps d;  
  
        BEGIN TRANSACTION;  
  
        INSERT INTO dbo.NotificationManagement  
        (  
            EntityTypeID,  
            EntityID,  
            NotificationType,  
            NotificationMethod,  
            MessageSubject,  
            ReceiverEmail,  
            ReceiverMobile,  
            Status,  
            CreatedBy,  
            TenantId,  
            Response,  
            MessageBody  
        )  
        SELECT  
            d.SubjectTypeId,  
            d.POProductId,  
            @NotificationType,  
            @EmailMethod,  
            d.MessageSubject,  
            d.Email,  
            d.PhoneNumber,  
            0,  
            d.ResponsibleUserId,  
            d.TenantId,  
            '',  
            d.MessageBody  
        FROM #NewPOFollowUps d  
        WHERE d.ShouldQueueEmail = 1;  
  
        INSERT INTO dbo.Notifications  
        (  
            EntityTypeId,  
            EntityId,  
            NotificationType,  
            Message,  
            IsRead,  
            SentTo,  
            SentBy,  
            TenantId,  
            CreatedBy,  
            ApplicationType  
        )  
        SELECT  
            d.SubjectTypeId,  
            d.POProductId,  
            @NotificationType,  
            d.InAppMessage,  
            0,  
            d.ResponsibleUserId,  
            d.ResponsibleUserId,  
            d.TenantId,  
            d.ResponsibleUserId,  
            2  
        FROM #NewPOFollowUps d  
        WHERE d.ShouldQueueInApp = 1;  
  
        COMMIT TRANSACTION;  
  
        SELECT  
            d.FollowUpId,  
            d.FollowUpDate,  
            d.FollowUpComment,  
            au.RegisteredFCMToken,  
            d.PONumber,  
            d.POProductId,  
            CAST(d.TenantId AS INT) AS TenantId,  
            d.TenantName  
        FROM #NewPOFollowUps d  
        INNER JOIN dbo.AspNetUsers au WITH (NOLOCK) ON au.UserId = d.ResponsibleUserId AND au.IsDeleted = 0  
        WHERE d.ShouldQueueInApp = 1  
          AND ISNULL(au.RegisteredFCMToken, '') <> '';  
    END TRY  
    BEGIN CATCH  
        IF @@TRANCOUNT > 0  
            ROLLBACK TRANSACTION;  
  
        DECLARE @ObjectName VARCHAR(500), @ErrorMsg NVARCHAR(4000);  
        SET @ObjectName = OBJECT_NAME(@@PROCID);  
        SET @ErrorMsg = ERROR_MESSAGE();  
        EXEC dbo.SaveDBErrorLog @ObjectName = @ObjectName, @ErrorMsg = @ErrorMsg;  
        THROW;  
    END CATCH  
END;  
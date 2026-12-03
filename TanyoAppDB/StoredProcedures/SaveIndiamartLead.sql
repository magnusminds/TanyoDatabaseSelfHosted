CREATE PROCEDURE [dbo].[SaveIndiamartLead]
    @UniqueQueryId VARCHAR(100),
    @FirstName NVARCHAR(100),
    @LastName NVARCHAR(100),
    @PhoneNumber VARCHAR(50),
    @Email NVARCHAR(100),
    @CompanyName NVARCHAR(100),
    @Notes NVARCHAR(MAX),
    @Source INT,
    @LeadSourceId BIGINT,
    @TenantId INT,
    @CreatedBy BIGINT,
    @Address NVARCHAR(500) = NULL,
    @City NVARCHAR(100) = NULL,
    @State NVARCHAR(100) = NULL,
    @Pincode VARCHAR(20) = NULL,
    @Country NVARCHAR(100) = NULL,
    @AlternateMobile VARCHAR(50) = NULL
WITH ENCRYPTION
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRAN;

        DECLARE @LeadRequestDetails VARCHAR(MAX);
        DECLARE @NewLeadId BIGINT;
        DECLARE @Status INT = 1;
        DECLARE @CreatedDate DATETIMEOFFSET = SYSDATETIMEOFFSET();

        SET @LeadRequestDetails = CAST((
            SELECT
                ISNULL(@FirstName, 'IndiaMART Buyer') AS 'customerDetails.firstName',
                ISNULL(@LastName, '') AS 'customerDetails.lastName',
                ISNULL(@PhoneNumber, '') AS 'customerDetails.phoneNumber',
                ISNULL(@Email, '') AS 'customerDetails.emailId',
                'Home' AS 'customerAddress.addressType',
                ISNULL(@Address, '') AS 'customerAddress.street1',
                '' AS 'customerAddress.area',
                ISNULL(@City, '') AS 'customerAddress.city',
                ISNULL(@State, '') AS 'customerAddress.state',
                ISNULL(@Pincode, '') AS 'customerAddress.zipCode',
                1 AS 'customerAddress.isDefault',
                ISNULL(NULLIF(@Country, ''), 'India') AS 'customerAddress.country',
                ISNULL(@Address, '') AS 'customerAddress.fullAddress',
                0 AS 'leadDetails.id',
                0 AS 'leadDetails.customerId',
                @Status AS 'leadDetails.status',
                ISNULL(@Notes, '') AS 'leadDetails.inquiry',
                ISNULL(@CompanyName, '') AS 'leadDetails.companyName',
                ISNULL(@LeadSourceId, 0) AS 'leadDetails.leadSourceId',
                ISNULL(@UniqueQueryId, '') AS 'leadDetails.inquiryFor'
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        ) AS VARCHAR(MAX));

        EXEC [dbo].[CreateLeadWithCustomerDetails]
            @LeadRequestDetails = @LeadRequestDetails,
            @TenantId = @TenantId,
            @UserId = @CreatedBy,
            @Source = @Source;

        SELECT TOP 1 @NewLeadId = l.LeadId
        FROM Leads l WITH (NOLOCK)
        WHERE l.Notes LIKE '%UniqueQueryId: ' + @UniqueQueryId + '%'
          AND l.TenantId = @TenantId
        ORDER BY l.CreatedDate DESC;

        -- Alternate mobile has no slot in the lead JSON, so set the column directly
        IF @NewLeadId IS NOT NULL AND NULLIF(LTRIM(RTRIM(@AlternateMobile)), '') IS NOT NULL
            UPDATE Leads
            SET AlternateMobileNumber = LTRIM(RTRIM(@AlternateMobile))
            WHERE LeadId = @NewLeadId AND TenantId = @TenantId;

        COMMIT TRAN;

        SELECT
            @NewLeadId AS LeadId,
            @UniqueQueryId AS UniqueQueryId,
            ISNULL(@FirstName, 'IndiaMART Buyer') AS SenderName,
            @PhoneNumber AS SenderMobile,
            @Email AS SenderEmail,
            CAST(@Source AS VARCHAR(20)) AS QueryType,
            CAST(@Status AS VARCHAR(20)) AS Status,
            @CreatedDate AS SyncedAt,
            @TenantId AS TenantId;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @ObjectName VARCHAR(500), @ErrorMsg NVARCHAR(4000);
        SET @ObjectName = OBJECT_NAME(@@PROCID);
        SET @ErrorMsg = ERROR_MESSAGE();
        EXEC dbo.SaveDBErrorLog @ObjectName = @ObjectName, @ErrorMsg = @ErrorMsg;
        THROW;
    END CATCH
END
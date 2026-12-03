CREATE TABLE [dbo].[TenantIndiamartConfig] (
    [Id]               INT            IDENTITY (1, 1) NOT NULL,
    [TenantId]         INT            NOT NULL,
    [ApiKeyEncrypted]  NVARCHAR(MAX)  NULL,
    [IsEnabled]        BIT            NOT NULL CONSTRAINT [DF_TenantIndiamartConfig_IsEnabled] DEFAULT ((0)),
    [PollIntervalMinutes] INT         NOT NULL CONSTRAINT [DF_TenantIndiamartConfig_PollIntervalMinutes] DEFAULT ((10)),
    [LastSyncedAt]     DATETIME2 (7)  NULL,
    [IsDeleted]        BIT            NOT NULL CONSTRAINT [DF_TenantIndiamartConfig_IsDeleted] DEFAULT ((0)),
    [CreatedBy]        INT            NOT NULL,
    [CreatedDate]      DATETIMEOFFSET (7) NOT NULL,
    [CreatedUTCDate]   DATETIME       NOT NULL,
    [UpdatedBy]        INT            NULL,
    [UpdatedDate]      DATETIMEOFFSET (7) NULL,
    [UpdatedUTCDate]   DATETIME       NULL
);

GO

ALTER TABLE [dbo].[TenantIndiamartConfig]
    ADD CONSTRAINT [PK_TenantIndiamartConfig] PRIMARY KEY CLUSTERED ([Id] ASC);

GO

CREATE UNIQUE NONCLUSTERED INDEX [IX_TenantIndiamartConfig_TenantId] ON [dbo].[TenantIndiamartConfig]([TenantId]) WHERE [IsDeleted] = 0;

GO

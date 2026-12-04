-- Job: DBA - Backup DB Weekly
USE [msdb];
SET NOCOUNT ON;
DECLARE @JobId uniqueidentifier; DECLARE @StepId int; DECLARE @ScheduleId int;
SELECT @JobId=job_id FROM msdb.dbo.sysjobs WHERE name=N'DBA - Backup DB Weekly'; IF @JobId IS NULL BEGIN EXEC msdb.dbo.sp_add_job @job_id=@JobId OUTPUT, @job_name=N'DBA - Backup DB Weekly', @enabled=1, @description=N'No description available.', @start_step_id=1, @category_name=N'[Uncategorized (Local)]', @owner_login_name=N'sa', @notify_level_eventlog=0, @notify_level_email=0, @notify_level_netsend=0, @notify_level_page=0, @notify_email_operator_name=NULL, @notify_page_operator_name=NULL, @notify_netsend_operator_name=NULL, @delete_level=0; END ELSE BEGIN IF EXISTS(SELECT 1 FROM msdb.dbo.sysjobs WHERE job_id=@JobId AND originating_server_id<>0) THROW 51001,'Cannot update a SQL Agent job controlled by an MSX server; remove it from the MSX master or use a different job name.',1; EXEC msdb.dbo.sp_update_job @job_id=@JobId, @new_name=N'DBA - Backup DB Weekly', @enabled=1, @description=N'No description available.', @start_step_id=1, @category_name=N'[Uncategorized (Local)]', @owner_login_name=N'sa', @notify_level_eventlog=0, @notify_level_email=0, @notify_level_netsend=0, @notify_level_page=0, @notify_email_operator_name=NULL, @notify_page_operator_name=NULL, @notify_netsend_operator_name=NULL, @delete_level=0; END;
IF @JobId IS NULL THROW 51003,'SQL Agent job setup did not return a job_id.',1;
WHILE EXISTS(SELECT 1 FROM msdb.dbo.sysjobsteps WHERE job_id=@JobId) BEGIN SELECT TOP(1) @StepId=step_id FROM msdb.dbo.sysjobsteps WHERE job_id=@JobId ORDER BY step_id DESC; EXEC msdb.dbo.sp_delete_jobstep @job_id=@JobId,@step_id=@StepId; END;
EXEC msdb.dbo.sp_add_jobstep @job_id=@JobId,@step_id=1,@step_name=N'Delete Old Backup',@subsystem=N'TSQL',@command=N'EXEC dbo.DeleteLogOldBackups',@database_name=N'master',@database_user_name=NULL,@on_success_action=3,@on_success_step_id=0,@on_fail_action=2,@on_fail_step_id=0,@retry_attempts=0,@retry_interval=0,@cmdexec_success_code=0,@os_run_priority=0,@output_file_name=NULL,@flags=0,@proxy_name=NULL;
EXEC msdb.dbo.sp_add_jobstep @job_id=@JobId,@step_id=2,@step_name=N'Backup Database',@subsystem=N'TSQL',@command=N'EXEC dbo.CreateLogDatabaseBackupDaily',@database_name=N'master',@database_user_name=NULL,@on_success_action=3,@on_success_step_id=0,@on_fail_action=2,@on_fail_step_id=0,@retry_attempts=0,@retry_interval=0,@cmdexec_success_code=0,@os_run_priority=0,@output_file_name=NULL,@flags=0,@proxy_name=NULL;
EXEC msdb.dbo.sp_add_jobstep @job_id=@JobId,@step_id=3,@step_name=N'Upload files to Azure Blob',@subsystem=N'PowerShell',@command=N'# Define variables
$connectionString = "DefaultEndpointsProtocol=https;AccountName=tanyocrm;AccountKey=REMOVED_CREDENTIAL;EndpointSuffix=core.windows.net"
$containerName = "database-backup"
$folderPath = "D:\Database\Backup\LogDB"

# Import Azure Storage module
Import-Module Az.Storage

# Create the storage account context using the connection string
$storageAccountContext = New-AzStorageContext -ConnectionString $connectionString

# Ensure the container exists
$container = Get-AzStorageContainer -Name $containerName -Context $storageAccountContext -ErrorAction SilentlyContinue
if (-not $container) {
    Write-Output "Container ''$containerName'' does not exist. Creating it..."
    New-AzStorageContainer -Name $containerName -Context $storageAccountContext -Permission Off
} else {
    Write-Output "Container ''$containerName'' exists."
}

# Loop through each file in the folder and upload to Azure Blob Storage
Get-ChildItem -Path $folderPath -File | ForEach-Object {
    $filePath = $_.FullName
    $blobName = $_.Name

    # Check if the blob exists
    $existingBlob = Get-AzStorageBlob -Container $containerName -Blob $blobName -Context $storageAccountContext -ErrorAction SilentlyContinue
    if ($existingBlob) {
        Write-Output "Skipping $blobName - already exists in the container."
    } else {
        # Upload the file to Azure Blob Storage
        Write-Output "Uploading $blobName..."
        Set-AzStorageBlobContent -File $filePath -Container $containerName -Blob $blobName -Context $storageAccountContext
        Write-Output "$blobName uploaded successfully."
    }
}

Write-Output "File upload to Azure Blob Storage completed."
',@database_name=N'master',@database_user_name=NULL,@on_success_action=1,@on_success_step_id=0,@on_fail_action=2,@on_fail_step_id=0,@retry_attempts=0,@retry_interval=0,@cmdexec_success_code=0,@os_run_priority=0,@output_file_name=NULL,@flags=0,@proxy_name=NULL;
WHILE 1=1 BEGIN SET @ScheduleId=NULL; SELECT TOP(1) @ScheduleId=schedule_id FROM msdb.dbo.sysjobschedules WHERE job_id=@JobId ORDER BY schedule_id DESC; IF @ScheduleId IS NULL BREAK; EXEC msdb.dbo.sp_detach_schedule @job_id=@JobId,@schedule_id=@ScheduleId; END;
SET @ScheduleId=NULL; SELECT @ScheduleId=schedule_id FROM msdb.dbo.sysschedules WHERE name=N'TanyoApp - DBA Backup DB Weekly'; IF @ScheduleId IS NULL THROW 51004,'SQL Agent schedule was not prepared before job creation.',1; EXEC msdb.dbo.sp_attach_schedule @job_id=@JobId,@schedule_id=@ScheduleId;
IF NOT EXISTS(SELECT 1 FROM msdb.dbo.sysjobservers WHERE job_id=@JobId AND server_id=0) EXEC msdb.dbo.sp_add_jobserver @job_id=@JobId,@server_name=N'(LOCAL)';

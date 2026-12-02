-- Single post-deployment entry point (the only PostDeploy item in TanyoAppDB.sqlproj).
-- Runs on every publish, so every script it calls must be idempotent.

:r .\SQLAgentJobs.sql
GO

:r .\MasterData\Script.MasterData.sql
GO

-- Master data orchestrator.
-- Add one :r line per master table. Order matters: parent tables (referenced by FK) first.
-- Each table file owns exactly one table and is idempotent (MERGE).
--
-- Example:
-- :r .\CustomerTypes.sql

PRINT 'MasterData: start';

-- Global masters (no tenant scope). Parents before children.
:r .\States.sql
:r .\Cities.sql
:r .\Pincodes.sql
:r .\City.sql
:r .\CustomerTypes.sql
:r .\InvoiceFormat.sql

PRINT 'MasterData: done';

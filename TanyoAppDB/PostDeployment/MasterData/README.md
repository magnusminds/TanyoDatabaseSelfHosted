# Master data (post-deployment)

Master data is kept in source control as one `.sql` file per table. It is applied by
`PostDeployment\Script.PostDeployment.sql` on every publish of `TanyoAppDB`, so a new database
gets the data automatically and an existing one is brought in line with the files.

## Layout

| File | Purpose |
|---|---|
| `..\Script.PostDeployment.sql` | The only PostDeploy item in `TanyoAppDB.sqlproj`. Runs `SQLAgentJobs.sql` then this folder. |
| `Script.MasterData.sql` | Orchestrator. Lists `:r` lines in dependency order (parents first). |
| `_Template.sql` | Starting point for a new master table. Not executed. |
| `<TableName>.sql` | One file per master table. Owns that table only. |

## Add / update / delete a master row

Edit the `VALUES` list in the table's file. Then:

| You want to | Do this in the file |
|---|---|
| Add a row | Add a tuple with a **new, unused** id |
| Update a row | Change the values in its tuple (same id) |
| Delete a row | Set its `IsDeleted` to 1 in the row (the row stays, so FKs stay valid) |
| Restore a deleted row | Set its `IsDeleted` back to 0 |

Rows missing from the file are **not** deleted. The file is a list of rows to insert or update,
not the whole table. This matters for `Cities`/`City`, which users can add to in the app.
`States`, `Cities` and `Pincodes` have no `IsDeleted` column, so for them only insert/update applies.

Ids are kept from the file (`IDENTITY_INSERT`), so they must match what the rest of the code
and existing foreign keys expect. Do not renumber existing rows.

Deletes are soft on purpose: master rows are referenced by orders and products, and a hard
delete would fail or orphan data.

## Register a new table

1. Copy `_Template.sql` to `<TableName>.sql` and fill in the placeholders.
2. Add `:r .\<TableName>.sql` to `Script.MasterData.sql`, after its parent tables.
3. Confirm the file is saved as UTF-8 (no BOM), as required by the root README.
4. Build: `dotnet build .\TanyoAppDB\TanyoAppDB.sqlproj`.

## Getting the current data

The DACPAC contains schema only, not rows. To produce the values for a table file:

- SSMS: right-click the database → Tasks → Generate Scripts → select the table → Advanced →
  "Types of data to script" = **Data only** → output as INSERT statements. Convert the
  `INSERT ... VALUES` rows into the tuple list in the template.
- Or export the table to CSV and convert it the same way.

Tenant-specific tables (those with `TenantId`) should not be seeded from one tenant's rows
without thought. Check the scope of the `WHEN NOT MATCHED BY SOURCE` clause first.

## Rules

- Every file must be idempotent. Running it twice must change nothing the second time.
- Never put credentials or environment-specific values in these files.
- Keep `SET IDENTITY_INSERT ... ON/OFF` in the same file as its `MERGE`.

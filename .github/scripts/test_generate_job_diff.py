import unittest
from unittest.mock import patch

from generate_job_diff import (
    build_summary,
    build_html_report,
    changed_sql_files,
    delete_job_sql,
    is_database_sql_path,
    is_job_path,
    line_changes,
    normalize,
    normalize_source,
    portable_job_sql,
    redact_credentials,
    render_side_by_side_diff,
    resolve_branch,
)


class GenerateJobDiffTests(unittest.TestCase):
    def test_html_report_highlights_and_escapes_changed_lines(self):
        diff = render_side_by_side_diff("SELECT 1;\n", "SELECT <2>;\n")

        self.assertIn('class="changed"', diff)
        self.assertIn("SELECT &lt;2&gt;;", diff)

    def test_html_report_shows_branch_versions_side_by_side(self):
        report = build_html_report(
            "main",
            "feature",
            [("Modified", "Example.sql", 1, 1, "SELECT 1;", "SELECT 2;")],
        )

        self.assertIn("From <strong>main</strong> to <strong>feature</strong>", report)
        self.assertIn("SELECT 1;", report)
        self.assertIn("SELECT 2;", report)
        self.assertIn("#e6ffec", report)
        self.assertIn("#ffebe9", report)

    def test_line_change_counts_ignore_context_lines(self):
        self.assertEqual(line_changes("one\ntwo\n", "one\nthree\nfour\n"), (2, 1))

    def test_summary_reports_change_counts_and_filtered_files(self):
        summary = build_summary(
            "main",
            "feature",
            [
                ("Added", "new.sql", 2, 0, "[File not present]", "SELECT 1;"),
                ("Modified", "changed.sql", 3, 1, "SELECT 1;", "SELECT 2;"),
                ("Deleted", "removed.sql", None, None, "SELECT 3;", "[Deleted]"),
            ],
            1,
        )

        self.assertIn("| SQL files changed | 3 |", summary)
        self.assertIn("| Local-only changes filtered | 1 |", summary)
        self.assertIn("| Sanitized lines added | 5 |", summary)
        self.assertIn("| Deleted | `removed.sql` | - | - |", summary)
        self.assertIn("<th>From: main</th><th>To: feature</th>", summary)
        self.assertIn("SELECT 1;", summary)
        self.assertIn("SELECT 2;", summary)

    def test_local_metadata_does_not_create_job_diff(self):
        source = (
            "DECLARE @ServerName sysname; "
            "EXEC msdb.dbo.sp_add_job "
            "@job_id=N'598ba48b-cc6f-4b32-840e-b3be6b7752cf', "
            "@job_name=N'Example', @owner_login_name=N'local-user', "
            "@notify_email_operator_name=N'local-operator'; "
            "SET @JobId=N'598ba48b-cc6f-4b32-840e-b3be6b7752cf'; "
            "SET @ServerName=N'local-host'; "
            "IF NOT EXISTS(SELECT 1 FROM msdb.dbo.sysjobservers "
            "WHERE job_id=@JobId AND server_id=(SELECT srvid "
            "FROM master.dbo.sysservers WHERE srvname=@ServerName)) "
            "EXEC msdb.dbo.sp_add_jobserver "
            "@job_id=@JobId,@server_name=@ServerName;"
        )
        portable = (
            "EXEC msdb.dbo.sp_add_job "
            "@job_id=@JobId OUTPUT, @job_name=N'Example'; "
            "IF NOT EXISTS(SELECT 1 FROM msdb.dbo.sysjobservers "
            "WHERE job_id=@JobId AND server_id=0) "
            "EXEC msdb.dbo.sp_add_jobserver "
            "@job_id=@JobId,@server_name=N'(LOCAL)';"
        )

        self.assertEqual(normalize(source), normalize(portable))
        self.assertNotIn("@owner_login_name", portable_job_sql(source))

    def test_credential_values_are_redacted(self):
        result = redact_credentials(
            'AccountName=tenant;AccountKey=top-secret;Password="secret-password"'
        )

        self.assertNotIn("tenant", result)
        self.assertNotIn("top-secret", result)
        self.assertNotIn("secret-password", result)
        self.assertEqual(result.count("__REDACTED__"), 3)

    def test_credential_only_job_change_is_ignored(self):
        source = "EXEC job @owner_login_name=N'local', @command=N'Password=old';"
        changed = "EXEC job @owner_login_name=N'other', @command=N'Password=new';"

        self.assertEqual(normalize(source), normalize(changed))

    def test_credential_only_object_change_is_ignored(self):
        source = "CREATE VIEW dbo.V AS SELECT 'Password=old' AS Credential;"
        changed = "CREATE VIEW dbo.V AS SELECT 'Password=new' AS Credential;"

        self.assertEqual(normalize_source(source), normalize_source(changed))

    def test_environment_server_in_job_comment_is_redacted(self):
        result = redact_credentials(
            "-- SQL Server Agent jobs extracted from msdb on db.example,1433."
        )

        self.assertNotIn("db.example", result)

    @patch("generate_job_diff.git")
    def test_resolves_selected_remote_branch(self, git):
        git.side_effect = ["", "abc123\n"]

        self.assertEqual(resolve_branch("feature/example"), "abc123")
        git.assert_any_call("rev-parse", "--verify", "refs/remotes/origin/feature/example^{commit}")

    def test_deleted_job_name_is_sql_escaped(self):
        result = delete_job_sql("O'Brien")

        self.assertIn("sp_delete_job", result)
        self.assertIn("name=N'O''Brien'", result)
        self.assertIn("@delete_unused_schedule=1", result)

    def test_includes_database_sql_and_excludes_security_sql(self):
        self.assertTrue(is_database_sql_path("TanyoAppDB/StoredProcedures/Example.sql"))
        self.assertTrue(is_database_sql_path("TanyoLogsDB/Tables/Example.sql"))
        self.assertFalse(is_database_sql_path("TanyoLogsDB/Security/user.sql"))
        self.assertFalse(is_database_sql_path("README.md"))
        self.assertTrue(is_job_path("TanyoAppDB/PostDeployment/SQLAgentJobs/Example.sql"))
        self.assertFalse(is_job_path("TanyoAppDB/StoredProcedures/Example.sql"))

    @patch("generate_job_diff.git")
    def test_change_discovery_covers_both_projects(self, git):
        git.return_value = (
            "M\0TanyoAppDB/StoredProcedures/Example.sql\0"
            "A\0TanyoLogsDB/Tables/Example.sql\0"
            "M\0TanyoLogsDB/Security/user.sql\0"
        )

        self.assertEqual(
            changed_sql_files("main", "feature"),
            [
                ("M", "TanyoAppDB/StoredProcedures/Example.sql"),
                ("A", "TanyoLogsDB/Tables/Example.sql"),
            ],
        )


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Generate SQL source changes for a selected branch compared with main."""

import argparse
import difflib
import re
import subprocess
from pathlib import Path


DATABASE_PROJECTS = ("TanyoAppDB", "TanyoLogsDB")
JOB_DIRECTORY = "TanyoAppDB/PostDeployment/SQLAgentJobs/"
GUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
LOCAL_SERVER_BLOCK = re.compile(
    r"SET\s+@ServerName\s*=\s*N'(?:''|[^'])*'\s*;\s*"
    r"IF\s+NOT\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+msdb\.dbo\.sysjobservers\b"
    r".*?EXEC\s+msdb\.dbo\.sp_add_jobserver\b.*?"
    r"@server_name\s*=\s*@ServerName\s*;",
    re.IGNORECASE | re.DOTALL,
)
SECRET_VALUE = re.compile(
    r"""(?ix)
    (\b(?:accountname|accountkey|password|pwd|clientsecret|secret|accesstoken|
        api[_-]?key|user\s*id|uid|username)\s*=\s*)
    (?:"[^"]*"|'[^']*'|[^;,\s"']+)
    """
)


def git(*args: str) -> str:
    result = subprocess.run(
        ["git", *args],
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    return result.stdout


def read_file(revision: str, path: str) -> str:
    return git("show", f"{revision}:{path}")


def remove_argument(sql: str, name: str) -> str:
    value = r"(?:N?'(?:''|[^'])*'|[^,\r\n;]+)"
    preceding = re.compile(rf",\s*@{name}\s*=\s*{value}", re.IGNORECASE)
    following = re.compile(rf"@{name}\s*=\s*{value}\s*,\s*", re.IGNORECASE)
    sql = preceding.sub("", sql)
    return following.sub("", sql)


def redact_credentials(sql: str) -> str:
    sql = SECRET_VALUE.sub(r"\1__REDACTED__", sql)
    return re.sub(
        r"(?im)(--\s*SQL Server Agent jobs extracted from msdb on ).*$",
        r"\1[environment-specific server omitted]",
        sql,
    )


def portable_job_sql(sql: str) -> str:
    sql = LOCAL_SERVER_BLOCK.sub(
        "IF NOT EXISTS(SELECT 1 FROM msdb.dbo.sysjobservers "
        "WHERE job_id=@JobId AND server_id=0) "
        "EXEC msdb.dbo.sp_add_jobserver "
        "@job_id=@JobId,@server_name=N'(LOCAL)';",
        sql,
    )
    sql = re.sub(
        rf"@job_id\s*=\s*N?'({GUID})'\s*,",
        "@job_id=@JobId OUTPUT,",
        sql,
        flags=re.IGNORECASE,
    )
    sql = re.sub(rf"SET\s+@JobId\s*=\s*N?'{GUID}'\s*;", "", sql, flags=re.IGNORECASE)
    sql = re.sub(
        r"DECLARE\s+@(?:ServerName|ExistingServerName)\s+sysname\s*;",
        "",
        sql,
        flags=re.IGNORECASE,
    )
    sql = re.sub(
        r"(@server_name\s*=\s*)N?'(?:''|[^'])*'",
        r"\1N'(LOCAL)'",
        sql,
        flags=re.IGNORECASE,
    )
    for argument in (
        "owner_login_name",
        "database_user_name",
        "proxy_name",
        "notify_email_operator_name",
        "notify_page_operator_name",
        "notify_netsend_operator_name",
    ):
        sql = remove_argument(sql, argument)
    return redact_credentials(sql)


def normalize(sql: str) -> str:
    return normalize_sql(portable_job_sql(sql))


def normalize_source(sql: str) -> str:
    return normalize_sql(redact_credentials(sql))


def normalize_sql(sql: str) -> str:
    parts = re.split(r"('(?:''|[^'])*')", sql)
    for index in range(0, len(parts), 2):
        parts[index] = re.sub(r"\s+", " ", parts[index])
    return "".join(parts).strip()


def line_changes(before: str, after: str) -> tuple[int, int]:
    diff = difflib.ndiff(before.splitlines(), after.splitlines())
    added = sum(line.startswith("+ ") for line in diff)
    diff = difflib.ndiff(before.splitlines(), after.splitlines())
    removed = sum(line.startswith("- ") for line in diff)
    return added, removed


def build_summary(
    from_branch: str,
    to_branch: str,
    changes: list[tuple[str, str, int | None, int | None]],
    ignored_count: int,
) -> str:
    counts = {
        status: sum(change[0] == status for change in changes)
        for status in ("Added", "Modified", "Deleted")
    }
    added_lines = sum(change[2] or 0 for change in changes)
    removed_lines = sum(change[3] or 0 for change in changes)
    rows = [
        "## Database SQL comparison",
        "",
        f"**From:** `{from_branch}`  ",
        f"**To:** `{to_branch}`",
        "",
        "| Metric | Count |",
        "| --- | ---: |",
        f"| SQL files changed | {len(changes)} |",
        f"| Added | {counts['Added']} |",
        f"| Modified | {counts['Modified']} |",
        f"| Deleted | {counts['Deleted']} |",
        f"| Local-only changes filtered | {ignored_count} |",
        f"| Sanitized lines added | {added_lines} |",
        f"| Sanitized lines removed | {removed_lines} |",
        "",
        "### Changed files",
        "",
        "| Status | File | Lines added | Lines removed |",
        "| --- | --- | ---: | ---: |",
    ]
    if changes:
        for status, path, added, removed in changes:
            escaped_path = path.replace("|", "\\|")
            rows.append(
                f"| {status} | `{escaped_path}` | "
                f"{added if added is not None else '-'} | "
                f"{removed if removed is not None else '-'} |"
            )
    else:
        rows.append("| None | No SQL differences after filtering | 0 | 0 |")
    return "\n".join(rows) + "\n"


def is_database_sql_path(path: str) -> bool:
    normalized = path.replace("\\", "/")
    parts = normalized.split("/")
    return (
        len(parts) > 1
        and parts[0] in DATABASE_PROJECTS
        and normalized.lower().endswith(".sql")
        and not any(part.lower() == "security" for part in parts[1:-1])
    )


def is_job_path(path: str) -> bool:
    return path.replace("\\", "/").startswith(JOB_DIRECTORY)


def changed_sql_files(base: str, compare: str) -> list[tuple[str, str]]:
    output = git(
        "diff",
        "--name-status",
        "-z",
        "--no-renames",
        base,
        compare,
        "--",
        *DATABASE_PROJECTS,
    )
    fields = output.split("\0")
    changes = []
    for index in range(0, len(fields) - 1, 2):
        status, path = fields[index : index + 2]
        if is_database_sql_path(path):
            changes.append((status, path))
    return changes


def job_name(sql: str, path: str) -> str:
    match = re.search(r"@job_name\s*=\s*N?'((?:''|[^'])*)'", sql, re.IGNORECASE)
    if match:
        return match.group(1).replace("''", "'")
    raise ValueError(f"Cannot determine the SQL Agent job name in deleted file: {path}")


def delete_job_sql(name: str) -> str:
    escaped_name = name.replace("'", "''")
    return (
        "USE [msdb];\n"
        "GO\n"
        f"IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name=N'{escaped_name}')\n"
        "BEGIN\n"
        f"    EXEC msdb.dbo.sp_delete_job @job_name=N'{escaped_name}', "
        "@delete_unused_schedule=1;\n"
        "END;\n"
        "GO\n"
    )


def resolve_branch(branch: str) -> str:
    try:
        git("check-ref-format", f"refs/heads/{branch}")
    except subprocess.CalledProcessError:
        raise ValueError(f"Invalid branch name: {branch}") from None

    branch_ref = f"refs/remotes/origin/{branch}"
    try:
        return git("rev-parse", "--verify", f"{branch_ref}^{{commit}}").strip()
    except subprocess.CalledProcessError:
        raise ValueError(f"Branch not found on origin: {branch}") from None


def generate(
    from_branch: str,
    to_branch: str,
    output_path: Path,
    summary_path: Path | None = None,
) -> int:
    base = resolve_branch(from_branch)
    compare = resolve_branch(to_branch)
    sections = []
    summary_changes = []
    ignored_count = 0
    for status, path in changed_sql_files(base, compare):
        if status == "D":
            previous_sql = read_file(base, path)
            if is_job_path(path):
                section = (
                    f"-- Removed SQL Agent job from {path}\n"
                    + delete_job_sql(job_name(previous_sql, path))
                )
            else:
                section = (
                    f"-- Removed SQL source file: {path}\n"
                    "-- Review whether its database object should be dropped; no DROP was generated.\n"
                )
            sections.append(section)
            summary_changes.append(("Deleted", path, None, None))
            continue

        branch_sql = read_file(compare, path)
        base_sql = read_file(base, path) if status == "M" else ""
        if status == "M":
            if is_job_path(path):
                unchanged = normalize(base_sql) == normalize(branch_sql)
            else:
                unchanged = normalize_source(base_sql) == normalize_source(branch_sql)
            if unchanged:
                ignored_count += 1
                continue
        if is_job_path(path):
            title = f"SQL Agent job: {job_name(branch_sql, path)}"
            sql = portable_job_sql(branch_sql)
            before_sql = portable_job_sql(base_sql) if status == "M" else ""
        else:
            title = f"Database SQL source: {path}"
            sql = redact_credentials(branch_sql)
            before_sql = redact_credentials(base_sql) if status == "M" else ""
        added_lines, removed_lines = line_changes(before_sql, sql)
        summary_changes.append(
            ("Added" if status == "A" else "Modified", path, added_lines, removed_lines)
        )
        sections.append(f"-- {title}\n-- Source: {path}\n{sql.rstrip()}\nGO\n")

    header = (
        "-- Generated SQL source changes for TanyoAppDB and TanyoLogsDB.\n"
        f"-- Compared origin/{from_branch} directly with origin/{to_branch}.\n"
        "-- SQL under project Security folders is excluded because those files are not built by the projects.\n"
        "-- SQL Agent job owner, server, notification operator, and execution identity settings are omitted.\n"
        "-- Credential values are redacted; credential-only changes are ignored.\n"
        "-- Configure target-environment credentials before execution.\n\n"
    )
    if not sections:
        sections.append("-- No database SQL changes found.\n")

    output_path.write_text(header + "\n".join(sections), encoding="utf-8", newline="\n")
    if summary_path:
        with summary_path.open("a", encoding="utf-8", newline="\n") as summary_file:
            summary_file.write(build_summary(from_branch, to_branch, summary_changes, ignored_count))
    return len(sections)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--from-branch", required=True)
    parser.add_argument("--to-branch", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--summary", type=Path)
    args = parser.parse_args()

    try:
        count = generate(args.from_branch, args.to_branch, args.output, args.summary)
    except (subprocess.CalledProcessError, ValueError) as error:
        detail = error.stderr.strip() if isinstance(error, subprocess.CalledProcessError) else str(error)
        raise SystemExit(f"Could not generate SQL Agent job differences: {detail}") from error
    print(f"Wrote {count} SQL change section(s) to {args.output}")


if __name__ == "__main__":
    main()

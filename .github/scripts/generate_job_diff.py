#!/usr/bin/env python3
"""Generate SQL source changes for a selected branch compared with main."""

import argparse
import difflib
import html
import re
import subprocess
from pathlib import Path


DATABASE_PROJECTS = ("TanyoAppDB", "TanyoLogsDB")
JOB_DIRECTORY = "TanyoAppDB/PostDeployment/SQLAgentJobs/"
SUMMARY_CONTENT_LIMIT = 700_000
SUMMARY_PREVIEW_LIMIT = 20_000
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
    changes: list[tuple[str, str, int | None, int | None, str, str]],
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
        for status, path, added, removed, _, _ in changes:
            escaped_path = path.replace("|", "\\|")
            rows.append(
                f"| {status} | `{escaped_path}` | "
                f"{added if added is not None else '-'} | "
                f"{removed if removed is not None else '-'} |"
            )
    else:
        rows.append("| None | No SQL differences after filtering | 0 | 0 |")

    rows.extend(
        [
            "",
            "### Side-by-side SQL checks",
            "",
        ]
    )
    used_preview_chars = 0
    omitted_previews = 0
    for status, path, _, _, from_sql, to_sql in changes:
        remaining = SUMMARY_CONTENT_LIMIT - used_preview_chars
        if remaining <= 2_000:
            omitted_previews += 1
            continue
        preview_limit = min(SUMMARY_PREVIEW_LIMIT, remaining // 12)
        from_preview = from_sql[:preview_limit]
        to_preview = to_sql[:preview_limit]
        from_truncated = len(from_sql) > len(from_preview)
        to_truncated = len(to_sql) > len(to_preview)
        if from_truncated:
            from_preview += "\n... preview truncated; see artifact for full file ..."
        if to_truncated:
            to_preview += "\n... preview truncated; see artifact for full file ..."
        from_html = html.escape(from_preview, quote=False)
        to_html = html.escape(to_preview, quote=False)
        escaped_path = html.escape(path, quote=True)
        escaped_from_branch = html.escape(from_branch, quote=True)
        escaped_to_branch = html.escape(to_branch, quote=True)
        section = (
            f"<details><summary>{status}: <code>{escaped_path}</code></summary>\n"
            "<table><thead><tr>"
            f"<th>From: {escaped_from_branch}</th><th>To: {escaped_to_branch}</th>"
            "</tr></thead><tbody><tr>"
            f"<td><pre>{from_html}</pre></td><td><pre>{to_html}</pre></td>"
            "</tr></tbody></table></details>\n"
        )
        section_size = len(section)
        if used_preview_chars + section_size > SUMMARY_CONTENT_LIMIT:
            omitted_previews += 1
            continue
        rows.append(section)
        used_preview_chars += section_size
    if omitted_previews:
        rows.append(
            f"\nSide-by-side preview omitted for {omitted_previews} file(s) "
            "to stay within the workflow summary size limit; download the artifact for the full files.\n"
        )
    return "\n".join(rows) + "\n"


def render_side_by_side_diff(before: str, after: str) -> str:
    before_lines = before.splitlines()
    after_lines = after.splitlines()
    matcher = difflib.SequenceMatcher(None, before_lines, after_lines)
    rows = []

    def row(
        kind: str,
        before_number: int | str,
        before_line: str,
        after_number: int | str,
        after_line: str,
    ) -> str:
        return (
            f'<tr class="{kind}">'
            f'<td class="line-number">{before_number}</td>'
            f"<td><pre>{html.escape(before_line, quote=False)}</pre></td>"
            f'<td class="line-number">{after_number}</td>'
            f"<td><pre>{html.escape(after_line, quote=False)}</pre></td>"
            "</tr>"
        )

    for tag, before_start, before_end, after_start, after_end in matcher.get_opcodes():
        if tag == "equal":
            for offset in range(before_end - before_start):
                rows.append(
                    row(
                        "unchanged",
                        before_start + offset + 1,
                        before_lines[before_start + offset],
                        after_start + offset + 1,
                        after_lines[after_start + offset],
                    )
                )
        elif tag == "replace":
            count = max(before_end - before_start, after_end - after_start)
            for offset in range(count):
                has_before = before_start + offset < before_end
                has_after = after_start + offset < after_end
                rows.append(
                    row(
                        "changed",
                        before_start + offset + 1 if has_before else "",
                        before_lines[before_start + offset] if has_before else "",
                        after_start + offset + 1 if has_after else "",
                        after_lines[after_start + offset] if has_after else "",
                    )
                )
        elif tag == "delete":
            for index in range(before_start, before_end):
                rows.append(row("removed", index + 1, before_lines[index], "", ""))
        elif tag == "insert":
            for index in range(after_start, after_end):
                rows.append(row("added", "", "", index + 1, after_lines[index]))

    return (
        '<table class="diff"><thead><tr>'
        '<th colspan="2">From branch</th><th colspan="2">To branch</th>'
        "</tr></thead><tbody>"
        + "".join(rows)
        + "</tbody></table>"
    )


def build_html_report(
    from_branch: str,
    to_branch: str,
    changes: list[tuple[str, str, int | None, int | None, str, str]],
) -> str:
    report_sections = []
    for status, path, _, _, from_sql, to_sql in changes:
        before = "" if status == "Added" else from_sql
        after = "" if status == "Deleted" else to_sql
        missing_side = (
            '<p class="missing">File not present in this branch.</p>'
            if status in ("Added", "Deleted")
            else ""
        )
        report_sections.append(
            "<section>"
            f"<h2>{html.escape(status)}: <code>{html.escape(path)}</code></h2>"
            f"<p class=\"branches\">From: {html.escape(from_branch)} "
            f"&nbsp; | &nbsp; To: {html.escape(to_branch)}</p>"
            f"{missing_side}"
            f"{render_side_by_side_diff(before, after)}"
            "</section>"
        )

    if not report_sections:
        report_sections.append("<p>No SQL differences after filtering.</p>")

    return (
        "<!doctype html>\n<html lang=\"en\">\n<head>\n"
        '<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        "<title>Database SQL differences</title>\n"
        "<style>\n"
        "body{font-family:Segoe UI,Arial,sans-serif;margin:1.5rem;color:#24292f}"
        "h1{margin-bottom:.25rem}section{margin:2rem 0}"
        ".branches,.missing{color:#57606a}"
        ".diff{border-collapse:collapse;table-layout:fixed;width:100%;font:12px Consolas,monospace}"
        ".diff th{background:#f6f8fa;text-align:left;padding:.5rem;border:1px solid #d0d7de}"
        ".diff td{border:1px solid #d0d7de;vertical-align:top}"
        ".diff .line-number{background:#f6f8fa;color:#57606a;text-align:right;width:3.5rem;padding:0 .4rem}"
        ".diff td pre{margin:0;padding:0 .5rem;white-space:pre-wrap;overflow-wrap:anywhere}"
        ".diff tr.added td:not(.line-number){background:#e6ffec}"
        ".diff tr.removed td:not(.line-number){background:#ffebe9}"
        ".diff tr.changed td:not(.line-number){background:#fff8c5}"
        ".diff tr.unchanged td:not(.line-number){background:#fff}"
        "</style>\n</head>\n<body>\n"
        "<h1>Database SQL differences</h1>\n"
        f"<p>From <strong>{html.escape(from_branch)}</strong> to "
        f"<strong>{html.escape(to_branch)}</strong>. "
        "Green indicates additions, red deletions, and yellow modified lines. "
        "Credentials and local SQL Agent settings are filtered.</p>\n"
        + "\n".join(report_sections)
        + "\n</body>\n</html>\n"
    )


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
    html_output_path: Path | None = None,
) -> int:
    base = resolve_branch(from_branch)
    compare = resolve_branch(to_branch)
    sections = []
    summary_changes: list[tuple[str, str, int | None, int | None, str, str]] = []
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
            summary_sql = (
                portable_job_sql(previous_sql)
                if is_job_path(path)
                else redact_credentials(previous_sql)
            )
            summary_changes.append(
                ("Deleted", path, None, None, summary_sql, "[File deleted in the to branch]")
            )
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
            (
                "Added" if status == "A" else "Modified",
                path,
                added_lines,
                removed_lines,
                before_sql if status == "M" else "[File not present in the from branch]",
                sql,
            )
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
    if html_output_path:
        html_output_path.write_text(
            build_html_report(from_branch, to_branch, summary_changes),
            encoding="utf-8",
            newline="\n",
        )
    return len(sections)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--from-branch", required=True)
    parser.add_argument("--to-branch", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--summary", type=Path)
    parser.add_argument("--html-output", type=Path)
    args = parser.parse_args()

    try:
        count = generate(
            args.from_branch,
            args.to_branch,
            args.output,
            args.summary,
            args.html_output,
        )
    except (subprocess.CalledProcessError, ValueError) as error:
        detail = error.stderr.strip() if isinstance(error, subprocess.CalledProcessError) else str(error)
        raise SystemExit(f"Could not generate SQL Agent job differences: {detail}") from error
    print(f"Wrote {count} SQL change section(s) to {args.output}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Chart regression tests for the unsaved-edits guard of the pre-upgrade and pre-rollback jobs.
Run with Python 3, PyYAML and Helm:

    python3 -I sources/scripts/test_pre_upgrade_guard.py

After the server shutdown, rows left in doc_changes are edits of documents whose save failed earlier. The jobs must
stop instead of dropping the table, unless the drop flag is on. Nothing here reaches a cluster or a database; the
behavior of the rendered scripts was run against real databases by hand (see the pull request).
"""

import atexit
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml


CHART = Path(__file__).resolve().parents[2]
DB_TYPES = ["postgres", "mysql", "mariadb", "mssql", "oracle", "dameng"]
HOOKS = {
    "upgrade": ("templates/configmaps/pre-upgrade.yaml", "templates/jobs/pre-upgrade.yaml", "REMOVE_SQL="),
    "rollback": ("templates/configmaps/pre-rollback.yaml", "templates/jobs/pre-rollback.yaml", "rm -rfv"),
}

_ISOLATED_HOME = tempfile.TemporaryDirectory()
atexit.register(_ISOLATED_HOME.cleanup)


def helm_template(values, show_only, extra=()):
    """helm template with no kubeconfig and an empty home, so that no command can reach a cluster."""
    env = {k: v for k, v in os.environ.items() if k != "KUBECONFIG"}
    env["HOME"] = _ISOLATED_HOME.name
    with tempfile.NamedTemporaryFile(mode="w", suffix=".json") as overrides:
        json.dump(values, overrides)
        overrides.flush()
        return subprocess.run(
            ["helm", "template", "guard-test", str(CHART), "-f", overrides.name, "--show-only", show_only, *extra],
            text=True, capture_output=True, check=False, env=env,
        )


def stop_script(hook, db, drop=None, extra=()):
    values = {"connections": {"dbType": db}, "upgrade": {"job": {"enabled": True}}, "rollback": {"job": {"enabled": True}}}
    if drop is not None:
        values["upgrade"]["job"]["dropUnsavedChanges"] = drop
    result = helm_template(values, HOOKS[hook][0], extra)
    assert result.returncode == 0, result.stderr
    return yaml.safe_load(result.stdout)["data"]["stop.sh"]


def job_spec(hook, db="postgres", drop=None, extra=()):
    values = {"connections": {"dbType": db}, "upgrade": {"job": {"enabled": True}}, "rollback": {"job": {"enabled": True}}}
    if drop is not None:
        values["upgrade"]["job"]["dropUnsavedChanges"] = drop
    result = helm_template(values, HOOKS[hook][1], extra)
    assert result.returncode == 0, result.stderr
    return yaml.safe_load(result.stdout)["spec"]


def bash_syntax_ok(script):
    return subprocess.run(["bash", "-n"], input=script, text=True, capture_output=True, check=False)


class UnsavedEditsGuardTests(unittest.TestCase):
    def test_guard_is_rendered_and_valid_bash_for_every_database(self):
        for hook in HOOKS:
            for db in DB_TYPES:
                with self.subTest(hook=hook, db=db):
                    script = stop_script(hook, db)
                    syntax = bash_syntax_ok(script)
                    self.assertEqual(syntax.returncode, 0, syntax.stderr)
                    if db == "dameng":
                        self.assertIn("doc_changes is not checked for unsaved edits on Dameng", script)
                        self.assertNotIn("db_scalar()", script)
                    else:
                        self.assertIn("db_scalar()", script)
                        self.assertIn("SELECT COUNT(*) FROM doc_changes", script)
                        self.assertIn("exit \"${CODE}\"", script)

    def test_guard_runs_before_anything_is_dropped_or_deleted(self):
        for hook, (_, _, destructive) in HOOKS.items():
            with self.subTest(hook=hook):
                script = stop_script(hook, "postgres")
                self.assertLess(script.index("db_scalar()"), script.index(destructive))

    def test_missing_table_counts_as_empty(self):
        # A new, empty database has no doc_changes; removetbl.sql tolerates that, so the guard must too.
        for db in ["postgres", "mysql", "mssql", "oracle"]:
            with self.subTest(db=db):
                script = stop_script("upgrade", db)
                self.assertIn("EXISTS_SQL=", script)
                self.assertIn('if [ "${EXISTS}" = "0" ]', script)

    def test_listing_is_printed_by_the_job(self):
        for db in ["postgres", "mysql", "mssql", "oracle"]:
            with self.subTest(db=db):
                script = stop_script("upgrade", db)
                self.assertIn("GROUP BY tenant, id", script)
                self.assertIn('db_table "${LIST_SQL}"', script)

    def test_server_is_switched_on_with_the_resume_hook_script(self):
        script = stop_script("upgrade", "postgres")
        result = helm_template({"resumeServer": {"job": {"enabled": True}}, "upgrade": {"job": {"enabled": True}}},
                               "templates/configmaps/resume-server.yaml")
        self.assertEqual(result.returncode, 0, result.stderr)
        resume = yaml.safe_load(result.stdout)["data"]["resume.sh"]
        body = resume.split("\n", 1)[1]
        for line in (l.strip() for l in body.splitlines() if l.strip()):
            self.assertIn(line, script)
        self.assertIn("DEADLINE_SECONDS=90 resume_server", script)

    def test_drop_flag_removes_the_upgrade_guard(self):
        for drop in (True, "true", "yes"):
            with self.subTest(drop=drop):
                self.assertNotIn("db_scalar()", stop_script("upgrade", "postgres", drop=drop))
                self.assertNotIn("podFailurePolicy", json.dumps(job_spec("upgrade", drop=drop)))

    def test_rollback_guard_has_no_switch(self):
        # helm rollback takes no values and runs the hook stored with the target revision, so a values flag
        # could never be set for it. The guard is always on and the message names the helm upgrade way out.
        script = stop_script("rollback", "postgres", drop=True)
        self.assertIn("db_scalar()", script)
        self.assertIn("run helm upgrade to the old version with upgrade.job.dropUnsavedChanges=true", script)
        self.assertNotIn("rollback.job.dropUnsavedChanges", script)
        self.assertIn("podFailurePolicy", json.dumps(job_spec("rollback", drop=True)))

    def test_string_false_does_not_switch_the_upgrade_guard_off(self):
        for value in ("false", "False", "no", "0", ""):
            with self.subTest(value=value):
                self.assertIn("db_scalar()", stop_script("upgrade", "postgres", drop=value))

    def test_a_value_that_is_not_a_boolean_fails_the_render(self):
        result = helm_template({"upgrade": {"job": {"enabled": True}}}, HOOKS["upgrade"][0],
                               ["--set-string", "upgrade.job.dropUnsavedChanges=maybe"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("upgrade.job.dropUnsavedChanges must be a boolean", result.stderr)

    def test_blocked_run_is_not_retried_by_the_job(self):
        for hook in HOOKS:
            with self.subTest(hook=hook):
                spec = job_spec(hook)
                rule = spec["podFailurePolicy"]["rules"][0]
                self.assertEqual(rule["action"], "FailJob")
                self.assertEqual(rule["onExitCodes"]["containerName"], f"pre-{hook}")
                self.assertEqual(rule["onExitCodes"]["values"], [64])
                self.assertIn("CODE=64", stop_script(hook, "postgres"))

    def test_no_failure_policy_where_it_does_not_apply(self):
        for hook in HOOKS:
            with self.subTest(hook=hook, case="dameng"):
                self.assertNotIn("podFailurePolicy", job_spec(hook, db="dameng"))
            with self.subTest(hook=hook, case="kubernetes 1.25"):
                self.assertNotIn("podFailurePolicy", job_spec(hook, extra=["--kube-version", "1.25.0"]))


# Stand-ins for the commands the rendered Postgres script calls. Each one logs its arguments to $STUB_LOG.
# psql: the existence query prints $STUB_EXISTS; the count query prints the next word of $STUB_COUNTS
# ("fail" exits 1 with no output); the listing prints one row. curl: PUT -> true, DELETE -> a connected
# reply, GET -> {"shutdown":false}. sleep does nothing, so the retry loop runs at once.
STUBS = {
    "psql": r"""#!/bin/bash
echo "psql $*" >> "$STUB_LOG"
case "$*" in
  *information_schema.tables*) echo "${STUB_EXISTS}" ;;
  *"GROUP BY"*) echo "tenant | id | changes | last_change"; echo "localhost | docA | 3 | 2026-12-16 10:00:00" ;;
  *"FROM doc_changes"*)
    n=$(grep -c "COUNT(\*) FROM doc_changes" "$STUB_LOG")
    word=$(echo ${STUB_COUNTS} | cut -d' ' -f"${n}")
    [ -z "${word}" ] && word=$(echo ${STUB_COUNTS} | awk '{print $NF}')
    [ "${word}" = "fail" ] && exit 1
    echo "${word}" ;;
esac
exit 0
""",
    "curl": r"""#!/bin/bash
echo "curl $*" >> "$STUB_LOG"
case " $* " in
  *" PUT "*) printf true ;;
  *" DELETE "*) printf '200 0.001' ;;
  *) printf '{"shutdown":false}' ;;
esac
""",
    "sleep": "#!/bin/bash\nexit 0\n",
}


class GuardRuntimeTests(unittest.TestCase):
    """Runs the rendered Postgres script with stub commands: the retry loop, the exit codes and the resume."""

    @classmethod
    def setUpClass(cls):
        values = {"upgrade": {"job": {"skipWhenUnchanged": False}}, "rollback": {"job": {"skipWhenUnchanged": False}}}
        cls.scripts = {}
        for hook in HOOKS:
            result = helm_template(values | {"connections": {"dbType": "postgres"}}, HOOKS[hook][0])
            assert result.returncode == 0, result.stderr
            cls.scripts[hook] = yaml.safe_load(result.stdout)["data"]["stop.sh"]

    def run_script(self, hook, exists, counts=""):
        with tempfile.TemporaryDirectory() as tmp:
            for name, body in STUBS.items():
                path = Path(tmp, name)
                path.write_text(body)
                path.chmod(0o755)
            log = Path(tmp, "calls.log")
            log.touch()
            script = Path(tmp, "stop.sh")
            script.write_text(self.scripts[hook])
            env = dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}", STUB_LOG=str(log), DB_PWD="x",
                       STUB_EXISTS=exists, STUB_COUNTS=counts)
            result = subprocess.run(["bash", str(script)], text=True, capture_output=True, check=False, env=env,
                                    timeout=60)
            return result, log.read_text()

    def test_missing_table_lets_the_upgrade_go_on(self):
        result, calls = self.run_script("upgrade", exists="0")
        self.assertIn("No unsaved changes in doc_changes", result.stdout)
        self.assertNotEqual(result.returncode, 64)
        self.assertNotIn("COUNT(*) FROM doc_changes", calls)
        self.assertNotIn("DELETE", calls)

    def test_rows_that_stay_stop_the_job_with_64_and_switch_the_server_on(self):
        for hook in HOOKS:
            with self.subTest(hook=hook):
                result, calls = self.run_script(hook, exists="1", counts="3")
                self.assertEqual(result.returncode, 64, result.stdout + result.stderr)
                self.assertIn("doc_changes still holds 3 unsaved change(s)", result.stdout)
                self.assertIn("localhost | docA | 3", result.stdout)
                self.assertEqual(calls.count("COUNT(*) FROM doc_changes"), 6)
                self.assertIn("-X DELETE", calls)
                self.assertIn("The server is switched on", result.stdout)
                self.assertNotIn("removed", result.stdout)

    def test_rows_that_vanish_during_the_retries_let_the_upgrade_go_on(self):
        result, calls = self.run_script("upgrade", exists="1", counts="2 0")
        self.assertIn("No unsaved changes in doc_changes", result.stdout)
        self.assertNotEqual(result.returncode, 64)
        self.assertEqual(calls.count("COUNT(*) FROM doc_changes"), 2)
        self.assertNotIn("DELETE", calls)

    def test_a_failed_check_stops_with_1_and_switches_the_server_on(self):
        for counts in ("fail", "garbage"):
            with self.subTest(counts=counts):
                result, calls = self.run_script("upgrade", exists="1", counts=counts)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("doc_changes could not be checked", result.stdout)
                self.assertIn("-X DELETE", calls)
                self.assertNotIn("Using SQL script", result.stdout)


if __name__ == "__main__":
    unittest.main()

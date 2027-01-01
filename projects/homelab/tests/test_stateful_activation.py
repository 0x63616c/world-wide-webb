import contextlib
import hashlib
import importlib.util
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

scripts = Path(__file__).parents[1] / "scripts"
sys.path.insert(0, str(scripts))
spec = importlib.util.spec_from_file_location("stateful_activation", scripts / "stateful-activation.py")
activation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(activation)
probe_activate_timeout = activation.activate_timeout


class StatefulActivationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        timeout = patch.object(activation, "activate_timeout", return_value=activation.ACTIVATE_TIMEOUT)
        timeout.start()
        self.addCleanup(timeout.stop)
        self.root = Path(self.temp.name).resolve()
        self.old = self.root / "old"
        self.new = self.root / "new"
        for p in [self.old, self.new]:
            (p / "etc/homelab").mkdir(parents=True)
            (p / "etc/homelab/deployment.json").write_text(
                json.dumps({"host": "example", "services": ["hindsight"], "backupsEnabled": True})
            )
        self.events = []

    def run_transaction(self, fail=None):
        def event(name):
            def call(*args):
                self.events.append(name)
                if name == fail:
                    raise RuntimeError("injected failure")

            return call

        return activation.transaction(
            self.new, self.old, self.root, 7, event("backup"), event("activation"), event("reconcile")
        )

    def test_backup_precedes_activation_and_success_follows_health(self):
        receipt = self.run_transaction()
        self.assertEqual(self.events, ["backup", "activation", "reconcile"])
        self.assertEqual(receipt["phase"], "verified")
        self.assertFalse((self.root / "transaction").exists())
        self.assertEqual(json.loads((self.root / "last-success.json").read_text())["candidate"], str(self.new))

    def test_penpot_retirement_precedes_activation_and_keeps_failure_journal(self):
        old = {"host": "example", "services": ["penpot"], "backupsEnabled": True}
        new = {"host": "example", "services": [], "backupsEnabled": True}
        (self.old / "etc/homelab/deployment.json").write_text(json.dumps(old))
        (self.new / "etc/homelab/deployment.json").write_text(json.dumps(new))
        events = []

        def retire(services):
            self.assertEqual(services, ["penpot"])
            events.append("retire")
            raise RuntimeError("retirement failed")

        with self.assertRaisesRegex(RuntimeError, "retirement failed"):
            activation.transaction(
                self.new,
                self.old,
                self.root,
                7,
                lambda *_: events.append("backup"),
                lambda *_: events.append("activation"),
                lambda *_: events.append("reconcile"),
                retire=retire,
            )
        self.assertEqual(events, ["retire"])
        self.assertEqual(json.loads((self.root / "transaction").read_text())["phase"], "retire")

    def test_penpot_retirement_removes_only_its_verified_resources(self):
        calls = []
        listings = iter(
            [
                "penpot-penpot-backend-1\npenpot-penpot-postgres-1",
                "",
                "penpot_assets\npenpot_postgres\nother_volume",
                "penpot_default\nother_network",
            ]
        )

        def docker(command, **kwargs):
            self.assertTrue(kwargs["check"])
            args = command[3:]
            calls.append(args)
            if args[0] in ("ps", "volume", "network") and args[-2:] == ["--format", "{{.Names}}"]:
                return subprocess.CompletedProcess(command, 0, next(listings))
            if args[0] in ("volume", "network") and args[1] == "ls":
                return subprocess.CompletedProcess(command, 0, next(listings))
            return subprocess.CompletedProcess(command, 0, "")

        with patch.object(activation.subprocess, "run", side_effect=docker):
            activation.retire_penpot(io.StringIO())
        self.assertIn(["rm", "-f", "penpot-penpot-backend-1"], calls)
        self.assertIn(["rm", "-f", "penpot-penpot-postgres-1"], calls)
        self.assertIn(["volume", "rm", "penpot_assets"], calls)
        self.assertIn(["volume", "rm", "penpot_postgres"], calls)
        self.assertNotIn(["volume", "rm", "other_volume"], calls)
        self.assertIn(["network", "rm", "penpot_default"], calls)

    def test_penpot_retirement_rejects_unexpected_project_container_before_removal(self):
        def docker(command, **kwargs):
            return subprocess.CompletedProcess(command, 0, "penpot-unexpected-1\n")

        with patch.object(activation.subprocess, "run", side_effect=docker) as run:
            with self.assertRaisesRegex(RuntimeError, "unexpected containers"):
                activation.retire_penpot(io.StringIO())
        self.assertEqual(run.call_count, 1)

    def retire_with_docker(self, services, containers):
        """Run a retirement against a fake Docker holding {project: [container]}; return its mutations."""
        calls = []

        def docker(command, **kwargs):
            self.assertTrue(kwargs["check"])
            args = command[3:]
            output = ""
            if args[0] == "ps":
                output = "\n".join(containers[args[3].rsplit("=", 1)[1]])
            elif args[:2] == ["network", "ls"]:
                output = "bridge\ngolink_default\nbambuddy_default"
            else:
                calls.append(args)
                if args[0] == "rm":
                    for names in containers.values():
                        if args[1] in names:
                            names.remove(args[1])
            return subprocess.CompletedProcess(command, 0, output)

        with patch.object(activation.subprocess, "run", side_effect=docker):
            try:
                activation.retire_services(services, io.StringIO())
            except RuntimeError as error:
                return calls, str(error)
        return calls, None

    def test_retirement_stops_and_removes_containers_but_never_volumes(self):
        calls, error = self.retire_with_docker(
            ["beszel", "golink", "tapes"],
            {"beszel": ["beszel-beszel-1", "beszel-data-owner-1"], "golink": ["golink"], "tapes": []},
        )
        self.assertIsNone(error)
        self.assertEqual(
            calls,
            [
                ["stop", "--time", "120", "beszel-beszel-1"],
                ["rm", "beszel-beszel-1"],
                ["stop", "--time", "120", "beszel-data-owner-1"],
                ["rm", "beszel-data-owner-1"],
                ["stop", "--time", "120", "golink"],
                ["rm", "golink"],
                ["network", "rm", "golink_default"],
            ],
        )

    def test_retirement_refuses_an_unexpected_container_or_unknown_service(self):
        calls, error = self.retire_with_docker(["tapes"], {"tapes": ["tapes", "tapes-extra-1"]})
        self.assertEqual(calls, [])
        self.assertIn("unexpected containers", error)
        with self.assertRaisesRegex(ValueError, "Unknown"):
            activation.retire_services(["control-center"], io.StringIO())

    def test_backup_activation_and_health_failures_retain_barrier_and_never_rollback(self):
        for phase, events in [
            ("backup", ["backup"]),
            ("activation", ["backup", "activation"]),
            ("reconcile", ["backup", "activation", "reconcile"]),
        ]:
            with self.subTest(phase=phase):
                self.events = []
                with self.assertRaisesRegex(RuntimeError, "injected"):
                    self.run_transaction(fail=phase)
                self.assertEqual(self.events, events)
                journal = json.loads((self.root / "transaction").read_text())
                self.assertEqual(journal["phase"], phase)
                self.assertIn("failedAt", journal)
                self.assertFalse((self.root / "last-success.json").exists())

    def test_verified_backup_stage_can_be_released_without_losing_its_journal(self):
        token = "a" * 32
        current = self.root / "current"
        profile = self.root / "profile"
        current.symlink_to(self.old)
        profile.symlink_to(self.old)
        (self.root / "operation.lock").touch()
        plan = activation.plan_deployment(activation.metadata(self.old), activation.metadata(self.new))
        record = {
            "id": token,
            "previous": str(self.old),
            "candidate": str(self.new),
            "phase": "backup",
            "plan": plan,
            "timings": {"backup": {"finishedAt": "2026-11-13T04:34:04Z"}},
        }
        (self.root / "transaction").write_text(json.dumps(record))
        (self.root / "transaction").chmod(0o600)
        (self.root / "last-success.json").write_text(json.dumps({"phase": "verified", "candidate": str(self.old)}))
        backup_root = self.root / "backups"
        backup = backup_root / "deployment" / "20261113T042940Z-829be109"
        backup.mkdir(parents=True)
        for directory in (backup_root, backup.parent, backup):
            directory.chmod(0o700)
        manifest = backup / "COMPLETE.json"
        manifest.write_text("{}")
        digest = hashlib.sha256(manifest.read_bytes()).hexdigest()
        (backup / "LOCAL_VERIFIED.json").write_text(
            json.dumps(
                {"transaction": token, "scope": "deployment", "services": plan["backup"], "manifestSha256": digest}
            )
        )
        (backup / "NAS_VERIFIED").write_text(json.dumps({"manifestSha256": digest}))
        (backup / "PINNED").write_text(json.dumps({"transaction": token}))
        (backup / "LOCAL_VERIFIED.json").chmod(0o600)

        @contextlib.contextmanager
        def acquire(*_args, **_kwargs):
            yield 7

        with patch.object(activation.locks, "operation_lock", side_effect=acquire):
            with self.assertRaisesRegex(RuntimeError, "candidate differs"):
                activation.recover_backup_stage(
                    self.old,
                    token,
                    self.root,
                    current,
                    profile,
                    backup_root,
                    lambda _: {"host": "example", "services": plan["backup"], "scope": "deployment"},
                    lambda: None,
                )
            (backup / "NAS_VERIFIED").unlink()
            with self.assertRaisesRegex(RuntimeError, "NAS verification"):
                activation.recover_backup_stage(
                    self.new,
                    token,
                    self.root,
                    current,
                    profile,
                    backup_root,
                    lambda _: {"host": "example", "services": plan["backup"], "scope": "deployment"},
                    lambda: None,
                )
            (backup / "NAS_VERIFIED").write_text(json.dumps({"manifestSha256": digest}))
            activation.recover_backup_stage(
                self.new,
                token,
                self.root,
                current,
                profile,
                backup_root,
                lambda _: {"host": "example", "services": plan["backup"], "scope": "deployment"},
                lambda: None,
                check_only=True,
            )
            self.assertTrue((self.root / "transaction").exists())
            activation.recover_backup_stage(
                self.new,
                token,
                self.root,
                current,
                profile,
                backup_root,
                lambda _: {"host": "example", "services": plan["backup"], "scope": "deployment"},
                lambda: None,
            )
        self.assertFalse((self.root / "transaction").exists())
        self.assertEqual(json.loads((self.root / f"transaction-recovered-{token}").read_text()), record)

    def test_removal_and_disabled_backups_fail_before_any_mutation(self):
        path = self.new / "etc/homelab/deployment.json"
        for services, backups in [([], True), (["hindsight"], False)]:
            path.write_text(json.dumps({"host": "example", "services": services, "backupsEnabled": backups}))
            with self.assertRaises(ValueError):
                self.run_transaction()
            self.assertFalse((self.root / "transaction").exists())
            self.assertEqual(self.events, [])

    def test_empty_base_needs_no_service_backup_or_reconcile(self):
        for p in [self.old, self.new]:
            (p / "etc/homelab/deployment.json").write_text(
                json.dumps({"host": "example", "services": [], "backupsEnabled": False})
            )
        self.run_transaction()
        self.assertEqual(self.events, ["activation"])

    def test_unchanged_descriptors_skip_backup_and_reconcile_and_record_activation_time(self):
        inputs = {
            "version": 1,
            "shared": {k: "a" * 64 for k in ("host", "safety", "containers", "home-assistant")},
            "services": {"hindsight": {k: "a" * 64 for k in ("configuration", "storage", "secrets")}},
        }
        for path in [self.old, self.new]:
            metadata = path / "etc/homelab/deployment.json"
            value = json.loads(metadata.read_text())
            value["inputs"] = inputs
            metadata.write_text(json.dumps(value))
        receipt = self.run_transaction()
        self.assertEqual(self.events, ["activation"])
        self.assertEqual(set(receipt["timings"]), {"activation"})
        self.assertGreaterEqual(receipt["timings"]["activation"]["durationSeconds"], 0)
        self.assertEqual(receipt["plan"]["backup"], [])

    def test_direct_activation_and_unverified_boot_are_blocked(self):
        current = self.root / "current"
        current.mkdir()
        profile = self.root / "profile"
        profile.symlink_to(self.new)
        with self.assertRaisesRegex(RuntimeError, "Use homelab"):
            activation.guard(self.new, self.root, current, profile)
        current.rmdir()
        with self.assertRaises(FileNotFoundError):
            activation.guard(self.new, self.root, current, profile)
        (self.root / "last-success.json").write_text(json.dumps({"candidate": str(self.new), "phase": "verified"}))
        activation.guard(self.new, self.root, current, profile)
        with self.assertRaisesRegex(RuntimeError, "no verified"):
            activation.guard(self.old, self.root, current, profile)

    def test_current_generation_is_selected_after_acquiring_lock(self):
        current = self.root / "current"
        profile = self.root / "profile"
        profile.symlink_to(self.new)
        locked = False

        @contextlib.contextmanager
        def acquire(_root):
            nonlocal locked
            locked = True
            yield 7
            locked = False

        def resolve(path):
            if path == current:
                self.assertTrue(locked)
                return self.new
            return self.new

        with (
            patch.object(sys, "argv", ["activate", "apply", "--candidate", str(self.new)]),
            patch.object(activation.os, "geteuid", return_value=0),
            patch.object(activation.os, "setsid"),
            patch.object(activation, "ROOT", self.root),
            patch.object(activation, "CURRENT", current),
            patch.object(activation, "PROFILE", profile),
            patch.object(activation, "system_path", side_effect=resolve),
            patch.object(activation.locks, "initialize"),
            patch.object(activation.locks, "operation_lock", side_effect=acquire),
            patch.object(activation, "transaction") as transaction,
        ):
            activation.main()
            self.assertEqual(transaction.call_args.args[1], self.new)

    def test_recovery_cli_checks_before_releasing_the_backup_barrier(self):
        token = "a" * 32
        with (
            patch.object(
                sys,
                "argv",
                ["activate", "recover-backup", "--candidate", str(self.new), "--transaction-id", token, "--check-only"],
            ),
            patch.object(activation.os, "geteuid", return_value=0),
            patch.object(activation, "system_path", return_value=self.new),
            patch.object(activation.locks, "initialize"),
            patch.object(activation, "recover_backup_stage") as recover,
        ):
            activation.main()
        recover.assert_called_once_with(self.new, token, check_only=True)

    def test_update_releases_an_interrupted_backup_stage_through_the_recovery_checks(self):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(root))
        recover = Mock(return_value=root / "transaction-recovered")
        self.assertIsNone(activation.release_verified_backup_stage(root, recover))
        journal = root / "transaction"
        for phase in ("activation", "reconcile"):
            journal.write_text(json.dumps({"id": "b" * 32, "phase": phase, "candidate": str(self.new)}))
            self.assertIsNone(activation.release_verified_backup_stage(root, recover))
        recover.assert_not_called()
        journal.write_text(json.dumps({"id": "b" * 32, "phase": "backup", "candidate": str(self.new)}))
        self.assertTrue(activation.release_verified_backup_stage(root, recover))
        recover.assert_called_once_with(self.new, "b" * 32, root=root)
        recover.side_effect = RuntimeError("Transaction has no NAS verification")
        with self.assertRaises(RuntimeError):
            activation.release_verified_backup_stage(root, recover)

    def test_hot_bridge_replacement_stops_existing_guest_before_switch_and_reloads_after(self):
        for system, content in ((self.old, "old-bridge"), (self.new, "new-bridge")):
            metadata = system / "etc/homelab/deployment.json"
            value = json.loads(metadata.read_text())
            value["services"] = ["home-assistant"]
            metadata.write_text(json.dumps(value))
            daemons = system / "Library/LaunchDaemons"
            daemons.mkdir(parents=True)
            for name in ("vmnet", "colima"):
                (daemons / f"org.nixos.homelab-ha-{name}.plist").write_text(content)
            (system / "activate").write_text("#!/usr/bin/env -i /nix/store/fixture/bin/bash\n")
        events = []

        def run(command, *args, **kwargs):
            events.append(command)

        with (
            patch.object(activation, "run", side_effect=run),
            patch.object(activation, "unload_ha_launcher", side_effect=lambda *a: events.append(["unload", *a])),
            patch.object(activation, "ensure_ha_launchers", side_effect=lambda: events.append(["reload"])),
            patch.object(activation.children, "run_service", side_effect=lambda *a, **k: events.append(list(a[:1]))),
        ):
            activation.activate(self.new, self.old, 7, "transaction", None)
        self.assertEqual(events[0:2], [["unload"], ["stop-ha"]])
        self.assertEqual(events[2], ["unload", "org.nixos.homelab-ha-vmnet"])
        self.assertIn("nix-env", events[3][0])
        self.assertEqual(events[-1], ["reload"])

    def test_unchanged_ha_bridge_or_non_ha_host_does_not_restart_guest(self):
        self.assertFalse(activation.ha_runtime_changed(self.old, self.new))
        for system in (self.old, self.new):
            metadata = system / "etc/homelab/deployment.json"
            value = json.loads(metadata.read_text())
            value["services"] = ["home-assistant"]
            metadata.write_text(json.dumps(value))
            daemons = system / "Library/LaunchDaemons"
            daemons.mkdir(parents=True)
            for name in ("vmnet", "colima"):
                (daemons / f"org.nixos.homelab-ha-{name}.plist").write_text("same")
        self.assertFalse(activation.ha_runtime_changed(self.old, self.new))

    def test_failed_ha_stop_prevents_profile_switch(self):
        with (
            patch.object(activation, "ha_runtime_changed", return_value=True),
            patch.object(activation, "unload_ha_launcher"),
            patch.object(activation.children, "run_service", side_effect=subprocess.CalledProcessError(1, "stop-ha")),
            patch.object(activation, "run") as switch,
        ):
            with self.assertRaises(subprocess.CalledProcessError):
                activation.activate(self.new, self.old, 7, "transaction", None)
            switch.assert_not_called()

    def test_launcher_unload_waits_for_async_teardown(self):
        with (
            patch.object(activation, "launcher_loaded", side_effect=[True, True, False]),
            patch.object(activation.subprocess, "run") as run,
            patch.object(activation.time, "sleep") as sleep,
        ):
            activation.unload_ha_launcher()
        self.assertEqual(run.call_args.args[0], ["/bin/launchctl", "bootout", "system/org.nixos.homelab-ha-colima"])
        sleep.assert_called_once_with(1)

    def test_unexpected_launchd_failure_is_not_treated_as_an_absent_job(self):
        with patch.object(activation.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
            with self.assertRaisesRegex(RuntimeError, "inspect HA launcher"):
                activation.ensure_ha_launchers()

    def test_interrupted_transaction_cannot_be_bypassed_by_a_boot_receipt(self):
        current = self.root / "absent"
        profile = self.root / "profile"
        profile.symlink_to(self.new)
        (self.root / "transaction").write_text(json.dumps({"id": "expected", "candidate": str(self.new)}))
        (self.root / "last-success.json").write_text(json.dumps({"candidate": str(self.new), "phase": "verified"}))
        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaisesRegex(RuntimeError, "Interrupted"):
                activation.guard(self.new, self.root, current, profile)

    def activate_failing_at(self, failing, current_system):
        current = self.root / "current"
        current.unlink(missing_ok=True)
        current.symlink_to(current_system)
        (self.new / "activate").write_text("#!/usr/bin/env -i /nix/store/fixture/bin/bash\n")
        commands = []

        def run(command, *args, **kwargs):
            commands.append((command, kwargs.get("timeout")))
            if failing in command[-1]:
                raise RuntimeError("injected failure")

        log = io.StringIO()
        with (
            patch.object(activation, "run", side_effect=run),
            patch.object(activation, "CURRENT", current),
        ):
            with self.assertRaisesRegex(RuntimeError, "injected"):
                activation.activate(self.new, self.old, 7, "transaction", log)
        return commands, log.getvalue()

    def test_failed_activation_points_the_boot_profile_back_at_the_running_system(self):
        for failing in ("activate-user", "activate"):
            with self.subTest(failing=failing):
                commands, log = self.activate_failing_at(failing, self.old)
                self.assertEqual(commands[0][0], activation.set_profile(self.new))
                self.assertEqual(commands[-1][0], activation.set_profile(self.old))
                self.assertIn("boot profile is the running system again", log)

    def test_activation_that_switched_systems_keeps_the_candidate_profile(self):
        commands, log = self.activate_failing_at("activate", self.new)
        self.assertNotIn(activation.set_profile(self.old), [command for command, _ in commands])
        self.assertEqual(log, "")

    def test_activate_outlasts_the_runner_drain_only_where_the_controller_is_loaded(self):
        runners = (Path(__file__).parents[1] / "modules/runners.nix").read_text()
        drains = [int(seconds) for seconds in re.findall(r"--timeout-seconds (\d+)", runners)]
        self.assertTrue(drains)
        self.assertIn(f"if /bin/launchctl print {activation.RUNNER_LABEL} ", runners)
        self.assertGreater(activation.DRAINING_ACTIVATE_TIMEOUT, max(drains) + 600)
        self.assertEqual(activation.ACTIVATE_TIMEOUT, 1800)
        (self.new / "activate").write_text("#!/usr/bin/env -i /nix/store/fixture/bin/bash\n")
        for host, status, timeout in (
            ("the MacBook, whose controller is loaded", 0, activation.DRAINING_ACTIVATE_TIMEOUT),
            ("the Mini, which has no controller", 113, activation.ACTIVATE_TIMEOUT),
        ):
            with self.subTest(host=host):
                with (
                    patch.object(
                        activation.subprocess, "run", return_value=subprocess.CompletedProcess([], status)
                    ) as launchctl,
                    patch.object(activation, "run") as run,
                    patch.object(activation, "activate_timeout", probe_activate_timeout),
                ):
                    activation.activate(self.new, self.old, 7, "transaction", io.StringIO())
                launchctl.assert_called_once()
                self.assertEqual(launchctl.call_args.args[0], ["/bin/launchctl", "print", activation.RUNNER_LABEL])
                self.assertEqual(run.call_args_list[-1].kwargs["timeout"], timeout)

    def failed_activation(self, plan, current_system, boot_system, phase="activation"):
        root = self.root / "operations"
        root.mkdir()
        (root / "operation.lock").touch()
        current, profile = root / "current", root / "profile"
        current.symlink_to(current_system)
        profile.symlink_to(boot_system)
        record = {"id": "c" * 32, "phase": phase, "previous": str(self.old), "candidate": str(self.new), "plan": plan}
        (root / "transaction").write_text(json.dumps(record))
        (root / "transaction").chmod(0o600)
        restore = Mock()

        @contextlib.contextmanager
        def acquire(*_args, **_kwargs):
            yield 7

        with patch.object(activation.locks, "operation_lock", side_effect=acquire):
            archive = activation.release_unswitched_activation(root, current, profile, restore)
        return root, record, restore, archive

    def test_update_retries_a_failed_activation_that_switched_nothing_and_had_no_service_work(self):
        stateless = {"backup": [], "retire": [], "reconcile": [], "health": [], "recovery": "none"}
        for boot, restored in ((self.new, True), (self.old, False)):
            with self.subTest(boot=boot.name):
                root, record, restore, archive = self.failed_activation(stateless, self.old, boot)
                self.assertEqual(archive, root / f"transaction-failed-{'c' * 32}")
                self.assertFalse((root / "transaction").exists())
                self.assertEqual(json.loads(archive.read_text()), record)
                if restored:
                    restore.assert_called_once_with(self.old)
                else:
                    restore.assert_not_called()
                __import__("shutil").rmtree(root)

    def test_failed_activation_with_service_work_or_a_switched_system_keeps_its_journal(self):
        stateless = {"backup": [], "retire": [], "reconcile": [], "health": [], "recovery": "none"}
        cases = [
            (
                "service work",
                dict(stateless, reconcile=["hindsight"], health=["hindsight"]),
                self.old,
                self.new,
                "activation",
            ),
            ("incomplete plan", {"backup": []}, self.old, self.new, "activation"),
            ("reconcile phase", stateless, self.old, self.new, "reconcile"),
            ("switched system", stateless, self.new, self.new, "activation"),
            ("foreign profile", stateless, self.old, self.root, "activation"),
        ]
        for name, plan, current, boot, phase in cases:
            with self.subTest(name):
                root, _, restore, archive = self.failed_activation(plan, current, boot, phase)
                self.assertIsNone(archive)
                self.assertTrue((root / "transaction").exists())
                restore.assert_not_called()
                __import__("shutil").rmtree(root)


if __name__ == "__main__":
    unittest.main()

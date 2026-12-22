import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

import handler  # noqa: E402


class FakeEC2:
    """Minimal stand-in for the boto3 EC2 client."""

    def __init__(self, instances):
        # instances: list of (instance_id, state, tags)
        self.instances = instances
        self.started = []
        self.stopped = []

    def get_paginator(self, name):
        assert name == "describe_instances"
        return self

    def paginate(self, Filters):
        tag_filter = next(f for f in Filters if f["Name"].startswith("tag:"))
        tag_key = tag_filter["Name"][len("tag:"):]
        state = next(f for f in Filters if f["Name"] == "instance-state-name")["Values"][0]
        matches = [
            {"InstanceId": iid}
            for iid, s, tags in self.instances
            if s == state and tags.get(tag_key) in tag_filter["Values"]
        ]
        # Split across two pages to exercise pagination.
        half = len(matches) // 2
        return [
            {"Reservations": [{"Instances": matches[:half]}]},
            {"Reservations": [{"Instances": matches[half:]}]},
        ]

    def start_instances(self, InstanceIds):
        self.started.extend(InstanceIds)

    def stop_instances(self, InstanceIds):
        self.stopped.extend(InstanceIds)


OPTED_IN = {"Schedule": "office-hours"}


class HandlerTest(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.dict(os.environ, {"DRY_RUN": "false"}, clear=False)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_stop_only_touches_running_opted_in_instances(self):
        ec2 = FakeEC2([
            ("i-run-tagged", "running", OPTED_IN),
            ("i-run-untagged", "running", {}),
            ("i-stopped-tagged", "stopped", OPTED_IN),
            ("i-run-other-schedule", "running", {"Schedule": "always-on"}),
        ])

        result = handler.handler({"action": "stop"}, None, ec2=ec2)

        self.assertEqual(ec2.stopped, ["i-run-tagged"])
        self.assertEqual(ec2.started, [])
        self.assertEqual(result["instance_ids"], ["i-run-tagged"])

    def test_start_only_touches_stopped_opted_in_instances(self):
        ec2 = FakeEC2([
            ("i-stopped-tagged", "stopped", OPTED_IN),
            ("i-run-tagged", "running", OPTED_IN),
        ])

        handler.handler({"action": "start"}, None, ec2=ec2)

        self.assertEqual(ec2.started, ["i-stopped-tagged"])
        self.assertEqual(ec2.stopped, [])

    def test_dry_run_reports_without_changing_instances(self):
        ec2 = FakeEC2([("i-run-tagged", "running", OPTED_IN)])

        with mock.patch.dict(os.environ, {"DRY_RUN": "true"}):
            result = handler.handler({"action": "stop"}, None, ec2=ec2)

        self.assertTrue(result["dry_run"])
        self.assertEqual(result["instance_ids"], ["i-run-tagged"])
        self.assertEqual(ec2.stopped, [])

    def test_large_fleets_are_batched(self):
        ids = [f"i-{n:04d}" for n in range(120)]
        ec2 = FakeEC2([(iid, "running", OPTED_IN) for iid in ids])
        calls = []
        ec2.stop_instances = lambda InstanceIds: calls.append(list(InstanceIds))

        handler.handler({"action": "stop"}, None, ec2=ec2)

        self.assertEqual([len(c) for c in calls], [50, 50, 20])
        self.assertEqual(sorted(i for c in calls for i in c), ids)

    def test_rejects_unknown_action(self):
        with self.assertRaises(ValueError):
            handler.handler({"action": "reboot"}, None, ec2=FakeEC2([]))


if __name__ == "__main__":
    unittest.main()

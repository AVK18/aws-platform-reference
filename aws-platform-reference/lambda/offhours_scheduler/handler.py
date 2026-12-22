"""Start or stop EC2 instances that opt in to off-hours scheduling.

EventBridge invokes this function with {"action": "stop"} in the evening and
{"action": "start"} in the morning. Only instances tagged
SCHEDULE_TAG_KEY=SCHEDULE_TAG_VALUE are touched, and the IAM policy enforces
the same tag condition.
"""

import json
import logging
import os

logger = logging.getLogger()
logger.setLevel(logging.INFO)

# StartInstances/StopInstances accept many IDs, but small batches keep a
# single bad instance from failing the whole run.
BATCH_SIZE = 50

SOURCE_STATE = {"start": "stopped", "stop": "running"}


def find_instances(ec2, tag_key, tag_value, state):
    """Return IDs of instances with the opt-in tag in the given state."""
    paginator = ec2.get_paginator("describe_instances")
    pages = paginator.paginate(
        Filters=[
            {"Name": f"tag:{tag_key}", "Values": [tag_value]},
            {"Name": "instance-state-name", "Values": [state]},
        ]
    )
    return [
        instance["InstanceId"]
        for page in pages
        for reservation in page.get("Reservations", [])
        for instance in reservation.get("Instances", [])
    ]


def handler(event, context, ec2=None):
    action = (event or {}).get("action")
    if action not in SOURCE_STATE:
        raise ValueError(f"action must be 'start' or 'stop', got {action!r}")

    if ec2 is None:
        import boto3

        ec2 = boto3.client("ec2")

    tag_key = os.environ.get("SCHEDULE_TAG_KEY", "Schedule")
    tag_value = os.environ.get("SCHEDULE_TAG_VALUE", "office-hours")
    dry_run = os.environ.get("DRY_RUN", "false").lower() == "true"

    instance_ids = find_instances(ec2, tag_key, tag_value, SOURCE_STATE[action])
    result = {"action": action, "dry_run": dry_run, "instance_ids": instance_ids}

    if instance_ids and not dry_run:
        call = ec2.start_instances if action == "start" else ec2.stop_instances
        for i in range(0, len(instance_ids), BATCH_SIZE):
            call(InstanceIds=instance_ids[i : i + BATCH_SIZE])

    logger.info(json.dumps(result))
    return result

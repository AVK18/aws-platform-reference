data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# Budget alerts
# ---------------------------------------------------------------------------

resource "aws_sns_topic" "budget_alerts" {
  name              = "${var.name}-budget-alerts"
  kms_master_key_id = "alias/aws/sns"
  tags              = var.tags
}

data "aws_iam_policy_document" "budget_alerts" {
  statement {
    sid       = "AllowBudgetsToPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.budget_alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "budget_alerts" {
  arn    = aws_sns_topic.budget_alerts.arn
  policy = data.aws_iam_policy_document.budget_alerts.json
}

resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.alert_emails)

  topic_arn = aws_sns_topic.budget_alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_budgets_budget" "monthly" {
  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Early warning on actual spend.
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.budget_alerts.arn]
  }

  # Catch a runaway month before it closes.
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100
    threshold_type            = "PERCENTAGE"
    notification_type         = "FORECASTED"
    subscriber_sns_topic_arns = [aws_sns_topic.budget_alerts.arn]
  }

  depends_on = [aws_sns_topic_policy.budget_alerts]
}

# ---------------------------------------------------------------------------
# Off-hours scheduler: stops tagged non-production EC2 instances overnight
# ---------------------------------------------------------------------------

data "archive_file" "scheduler" {
  type        = "zip"
  source_file = "${var.lambda_source_dir}/handler.py"
  output_path = "${path.root}/.build/offhours_scheduler.zip"
}

resource "aws_cloudwatch_log_group" "scheduler" {
  name              = "/aws/lambda/${var.name}-offhours-scheduler"
  retention_in_days = 30
  tags              = var.tags
}

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  name               = "${var.name}-offhours-scheduler"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "scheduler" {
  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.scheduler.arn}:*"]
  }

  # DescribeInstances does not support resource-level permissions.
  statement {
    sid       = "FindInstances"
    actions   = ["ec2:DescribeInstances"]
    resources = ["*"]
  }

  # Start/stop is limited to instances that carry the opt-in tag.
  statement {
    sid       = "StartStopTaggedInstancesOnly"
    actions   = ["ec2:StartInstances", "ec2:StopInstances"]
    resources = ["arn:aws:ec2:*:${data.aws_caller_identity.current.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/${var.schedule_tag_key}"
      values   = [var.schedule_tag_value]
    }
  }
}

resource "aws_iam_role_policy" "scheduler" {
  name   = "offhours-scheduler"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler.json
}

resource "aws_lambda_function" "scheduler" {
  function_name    = "${var.name}-offhours-scheduler"
  role             = aws_iam_role.scheduler.arn
  runtime          = "python3.12"
  handler          = "handler.handler"
  filename         = data.archive_file.scheduler.output_path
  source_code_hash = data.archive_file.scheduler.output_base64sha256
  timeout          = 60
  memory_size      = 128

  environment {
    variables = {
      SCHEDULE_TAG_KEY   = var.schedule_tag_key
      SCHEDULE_TAG_VALUE = var.schedule_tag_value
      DRY_RUN            = tostring(var.dry_run)
    }
  }

  tags = var.tags

  depends_on = [
    aws_cloudwatch_log_group.scheduler,
    aws_iam_role_policy.scheduler,
  ]
}

locals {
  schedules = {
    stop  = var.stop_cron
    start = var.start_cron
  }
}

resource "aws_cloudwatch_event_rule" "scheduler" {
  for_each = local.schedules

  name                = "${var.name}-offhours-${each.key}"
  description         = "${title(each.key)} EC2 instances tagged ${var.schedule_tag_key}=${var.schedule_tag_value}"
  schedule_expression = each.value
  tags                = var.tags
}

resource "aws_cloudwatch_event_target" "scheduler" {
  for_each = local.schedules

  rule  = aws_cloudwatch_event_rule.scheduler[each.key].name
  arn   = aws_lambda_function.scheduler.arn
  input = jsonencode({ action = each.key })
}

resource "aws_lambda_permission" "scheduler" {
  for_each = local.schedules

  statement_id  = "AllowEventBridge-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.scheduler.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.scheduler[each.key].arn
}

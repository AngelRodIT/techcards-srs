resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid       = "AllowPilotAlerts"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com", "cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

# The account is shared, so count only this pilot. The Project tag must be active
# for cost allocation or this budget reports zero.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "TagKeyValue"
    values = ["user:Project$techcards-srs"]
  }

  # Promotional credits would otherwise hide real usage until they run out.
  cost_types {
    include_credit = false
    include_refund = false
  }

  dynamic "notification" {
    for_each = [
      { type = "ACTUAL", percent = 50 },
      { type = "ACTUAL", percent = 80 },
      { type = "ACTUAL", percent = 100 },
      { type = "FORECASTED", percent = 100 },
    ]
    content {
      comparison_operator       = "GREATER_THAN"
      notification_type         = notification.value.type
      threshold                 = notification.value.percent
      threshold_type            = "PERCENTAGE"
      subscriber_sns_topic_arns = [aws_sns_topic.alerts.arn]
    }
  }

  depends_on = [aws_sns_topic_policy.alerts]
}

resource "aws_cloudwatch_metric_alarm" "pilot" {
  for_each = {
    instance-status = {
      namespace  = "AWS/EC2", metric = "StatusCheckFailed", statistic = "Maximum"
      operator   = "GreaterThanThreshold", threshold = 0, period = 60, periods = 5
      missing    = "breaching"
      dimensions = { InstanceId = aws_instance.pilot.id }
    }
    readiness = {
      namespace  = "TechCards", metric = "Ready", statistic = "Minimum"
      operator   = "LessThanThreshold", threshold = 1, period = 300, periods = 2
      missing    = "breaching"
      dimensions = { Pilot = var.name }
    }
    database-storage = {
      namespace  = "AWS/RDS", metric = "FreeStorageSpace", statistic = "Minimum"
      operator   = "LessThanThreshold", threshold = 4 * 1024 * 1024 * 1024, period = 300, periods = 2
      missing    = "missing"
      dimensions = { DBInstanceIdentifier = aws_db_instance.pilot.identifier }
    }
    database-cpu = {
      namespace  = "AWS/RDS", metric = "CPUUtilization", statistic = "Average"
      operator   = "GreaterThanThreshold", threshold = 80, period = 300, periods = 3
      missing    = "missing"
      dimensions = { DBInstanceIdentifier = aws_db_instance.pilot.identifier }
    }
  }

  alarm_name          = "${var.name}-${each.key}"
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  statistic           = each.value.statistic
  comparison_operator = each.value.operator
  threshold           = each.value.threshold
  period              = each.value.period
  evaluation_periods  = each.value.periods
  treat_missing_data  = each.value.missing
  dimensions          = each.value.dimensions
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

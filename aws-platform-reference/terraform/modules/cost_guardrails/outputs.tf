output "budget_alert_topic_arn" {
  description = "SNS topic that receives budget alerts."
  value       = aws_sns_topic.budget_alerts.arn
}

output "scheduler_function_name" {
  description = "Name of the off-hours scheduler Lambda function."
  value       = aws_lambda_function.scheduler.function_name
}

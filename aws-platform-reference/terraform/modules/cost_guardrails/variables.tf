variable "name" {
  description = "Name prefix for guardrail resources."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget for the account, in USD."
  type        = number
}

variable "alert_emails" {
  description = "Addresses notified when spend crosses budget thresholds. Each must confirm the SNS subscription."
  type        = list(string)
}

variable "lambda_source_dir" {
  description = "Directory containing the off-hours scheduler handler."
  type        = string
}

variable "schedule_tag_key" {
  description = "Tag key that opts an EC2 instance into off-hours scheduling."
  type        = string
  default     = "Schedule"
}

variable "schedule_tag_value" {
  description = "Tag value that opts an EC2 instance into off-hours scheduling."
  type        = string
  default     = "office-hours"
}

variable "stop_cron" {
  description = "EventBridge cron (UTC) for stopping instances. Default is 19:00 IST, Monday to Friday."
  type        = string
  default     = "cron(30 13 ? * MON-FRI *)"
}

variable "start_cron" {
  description = "EventBridge cron (UTC) for starting instances. Default is 09:00 IST, Monday to Friday."
  type        = string
  default     = "cron(30 3 ? * MON-FRI *)"
}

variable "dry_run" {
  description = "Log which instances would change without starting or stopping them."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}

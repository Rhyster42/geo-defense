variable "aws_region" {
  description = "Region for the site bucket. Match the state bucket's region."
  type        = string
  default     = "us-east-1"
}

variable "domain_name" {
  description = "Address the game is served at, e.g. geo.example.com or example.com."
  type        = string
}

variable "zone_name" {
  description = "Route 53 hosted zone that domain_name lives in, e.g. example.com."
  type        = string
}

variable "budget_alert_email" {
  description = "Where AWS Budgets sends cost alerts. Empty skips the budget."
  type        = string
  default     = ""
}

variable "monthly_budget_usd" {
  description = "Monthly spend that triggers the budget alerts."
  type        = number
  default     = 5
}

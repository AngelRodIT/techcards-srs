variable "account_id" {
  description = "Approved AWS account for the pilot."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Use a 12-digit AWS account ID."
  }
}

variable "region" {
  description = "Approved AWS region."
  type        = string
}

variable "name" {
  description = "Unique pilot identifier used as the resource name prefix."
  type        = string

  validation {
    condition     = length(var.name) <= 30 && can(regex("^[a-z]([a-z0-9]|-[a-z0-9])*$", var.name))
    error_message = "Use a lowercase letter followed by up to 29 letters, digits, or nonconsecutive hyphens. End with a letter or digit."
  }
}

variable "database_azs" {
  description = "Two distinct Availability Zones in the approved region."
  type        = list(string)

  validation {
    condition     = length(var.database_azs) == 2 && length(distinct(var.database_azs)) == 2
    error_message = "Provide exactly two distinct Availability Zones."
  }
}

variable "final_snapshot_identifier" {
  description = "Unique name reserved for the encrypted final RDS snapshot."
  type        = string
}

variable "alert_email" {
  description = "Inbox for budget and alarm notifications. Set it in ignored tfvars."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+$", var.alert_email))
    error_message = "Use an email address."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly alert ceiling in USD. AWS Budgets reports spend and does not cap it."
  type        = number
  default     = 40

  validation {
    condition     = var.monthly_budget_usd > 0
    error_message = "Use a positive amount."
  }
}

variable "compose_version" {
  description = "Docker Compose release installed on the instance."
  type        = string
  default     = "v5.8.1"
}

variable "compose_sha256" {
  description = "SHA-256 of the linux-aarch64 Compose binary for compose_version."
  type        = string
  default     = "e169103deb35aa6633a78eca0a2a0658275d573dd689a33c839c71badfa00cce"
}

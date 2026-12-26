# Offline checks: the provider is mocked, so no account is contacted.
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  account_id                = "000000000000"
  region                    = "us-east-1"
  name                      = "techcards-test"
  database_azs              = ["us-east-1a", "us-east-1b"]
  final_snapshot_identifier = "techcards-test-final"
  alert_email               = "owner@example.com"
}

run "private_by_default" {
  command = plan

  assert {
    condition = alltrue([
      for rule in aws_vpc_security_group_ingress_rule.postgres :
      rule.from_port == 5432 && rule.cidr_ipv4 == null
    ])
    error_message = "PostgreSQL must be the only ingress and must not use a CIDR."
  }

  assert {
    condition     = !aws_db_instance.pilot.publicly_accessible
    error_message = "RDS must stay private."
  }

  assert {
    condition = (
      aws_instance.pilot.metadata_options[0].http_tokens == "required" &&
      aws_instance.pilot.metadata_options[0].http_put_response_hop_limit == 1
    )
    error_message = "Containers must not reach instance credentials."
  }

  assert {
    condition     = aws_budgets_budget.monthly.limit_amount == "40"
    error_message = "The default budget must stay at 40 USD."
  }

  assert {
    condition     = !aws_budgets_budget.monthly.cost_types[0].include_credit
    error_message = "Credits must not hide spend from the budget."
  }
}

mock_provider "aws" {
  mock_data "aws_eks_cluster" {
    defaults = {
      identity = [{ oidc = [{ issuer = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE" }] }]
    }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { name = "eu-central-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}
mock_provider "helm" {}
mock_provider "grafana" {}
mock_provider "random" {}
mock_provider "time" {}

variables {
  cluster_name                   = "example"
  grafana_admin_password         = "example"
  deploy_grafana_stack_dashboard = false
  eks_monitoring                 = { karpenter = { enabled = false } }
  grafana                        = { enabled = false }
}

run "disk_capacity_alert_honors_overrides" {
  # The rule group output is known after the mocked apply.
  command = apply

  variables {
    alerts = {
      disk_capacity = {
        datasource     = "example-pvc-metrics"
        threshold      = 83
        pending_period = "7m"
      }
    }
  }

  assert {
    condition = alltrue([
      module.this.alerts["storage"].rule[0].name == "Persistent volume disk usage is above 83%",
      module.this.alerts["storage"].rule[0].for == "7m",
      module.this.alerts["storage"].rule[0].data[0].datasource_uid == "example-pvc-metrics",
    ])
    error_message = "The planned disk-capacity alert must retain the datasource, threshold, and pending period passed to the wrapper."
  }
}

run "disk_capacity_alert_preserves_defaults" {
  command = apply

  assert {
    condition = alltrue([
      module.this.alerts["storage"].rule[0].name == "Persistent volume disk usage is above 90%",
      module.this.alerts["storage"].rule[0].for == "5m",
      module.this.alerts["storage"].rule[0].data[0].datasource_uid == "prometheus",
    ])
    error_message = "The planned disk-capacity alert must use its existing defaults when overrides are omitted."
  }
}

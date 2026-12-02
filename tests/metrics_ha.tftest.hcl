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

# Bound this suite to the AWS wrapper contract. The onpremise release owns its
# own rendering tests; mocking it avoids planning hundreds of unrelated panels.
# Consumer integration additionally verifies the actual module input wiring.
override_module {
  target  = module.this
  outputs = { folder_uids = {} }
}

variables {
  cluster_name           = "example"
  grafana_admin_password = "example"
  eks_monitoring         = { karpenter = { enabled = false } }
}

run "defaults_do_not_override_owned_chart" {
  command = plan
  assert {
    condition     = length(local.kube_state_metrics_chart_overrides) == 0
    error_message = "Omitted HA options must not override onpremise chart defaults."
  }
}

run "root_null_preserves_defaults" {
  command = plan
  variables { kube_state_metrics = null }
  assert {
    condition     = length(local.kube_state_metrics_chart_overrides) == 0
    error_message = "Null HA group must behave like omission."
  }
}

run "ha_values_keep_nested_shapes_and_chart_names" {
  command = plan
  variables {
    kube_state_metrics = {
      replicas              = 2
      pod_disruption_budget = { minAvailable = 1 }
      resources             = { requests = { cpu = "100m", memory = "128Mi" }, limits = { memory = "512Mi" } }
      affinity              = { podAntiAffinity = { requiredDuringSchedulingIgnoredDuringExecution = [{ topologyKey = "kubernetes.io/hostname", labelSelector = { matchLabels = { "app.kubernetes.io/name" = "kube-state-metrics" } } }] } }
    }
  }
  assert {
    condition     = local.kube_state_metrics_chart_overrides.replicas == 2 && local.kube_state_metrics_chart_overrides.podDisruptionBudget.minAvailable == 1 && local.kube_state_metrics_chart_overrides.resources.requests.memory == "128Mi"
    error_message = "HA settings must retain types/nested values and map only the PDB chart key."
  }
}

run "fractional_replicas_are_rejected" {
  command = plan
  variables { kube_state_metrics = { replicas = 1.5 } }
  expect_failures = [var.kube_state_metrics]
}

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
    condition     = local.kube_state_metrics.enabled && local.kube_state_metrics.create_namespace && local.kube_state_metrics.chart_version == "7.8.1" && local.kube_state_metrics.release_name == "kube-state-metrics" && local.kube_state_metrics.namespace == null && local.kube_state_metrics.fullname_override == null && length(local.kube_state_metrics.extra_configs) == 0
    error_message = "Omitted HA options must not override onpremise chart defaults."
  }
}

run "root_null_preserves_defaults" {
  command = plan
  variables { kube_state_metrics = null }
  assert {
    condition     = length(local.kube_state_metrics.extra_configs) == 0
    error_message = "Null HA group must behave like omission."
  }
}

run "ha_values_keep_nested_shapes_and_chart_names" {
  command = plan
  variables {
    kube_state_metrics = {
      enabled           = false
      namespace         = "example-monitoring"
      create_namespace  = false
      chart_version     = "7.8.2"
      release_name      = "example-state-metrics"
      fullname_override = "example-exporter"
      configs = {
        replicas              = 2
        pod_disruption_budget = { minAvailable = 1 }
        resources             = { requests = { cpu = "100m", memory = "128Mi" }, limits = { memory = "512Mi" } }
        affinity              = { podAntiAffinity = { requiredDuringSchedulingIgnoredDuringExecution = [{ topologyKey = "kubernetes.io/hostname", labelSelector = { matchLabels = { "app.kubernetes.io/name" = "kube-state-metrics" } } }] } }
      }
      extra_configs = {
        replicas  = 3
        resources = { requests = { memory = "256Mi" } }
      }
    }
  }
  assert {
    condition     = !local.kube_state_metrics.enabled && !local.kube_state_metrics.create_namespace && local.kube_state_metrics.chart_version == "7.8.2" && local.kube_state_metrics.namespace == "example-monitoring" && local.kube_state_metrics.release_name == "example-state-metrics" && local.kube_state_metrics.fullname_override == "example-exporter"
    error_message = "Pass through the independent release lifecycle controls."
  }

  assert {
    condition     = local.kube_state_metrics.extra_configs.replicas == 3 && local.kube_state_metrics.extra_configs.podDisruptionBudget.minAvailable == 1 && local.kube_state_metrics.extra_configs.resources.requests.memory == "256Mi" && local.kube_state_metrics.extra_configs.resources.requests.cpu == "100m" && local.kube_state_metrics.extra_configs.resources.limits.memory == "512Mi" && contains(keys(local.kube_state_metrics.extra_configs), "affinity")
    error_message = "Caller overrides must win while preserving the other nested chart settings."
  }
}

run "fractional_replicas_are_rejected" {
  command = plan
  variables { kube_state_metrics = { configs = { replicas = 1.5 } } }
  expect_failures = [var.kube_state_metrics]
}

locals {
  kube_state_metrics_chart_overrides = provider::deepmerge::mergo(
    {
      for key, value in {
        replicas            = var.kube_state_metrics.configs.replicas
        resources           = var.kube_state_metrics.configs.resources
        affinity            = var.kube_state_metrics.configs.affinity
        podDisruptionBudget = var.kube_state_metrics.configs.pod_disruption_budget
      } : key => value if value != null
    },
    var.kube_state_metrics.extra_configs,
  )

  kube_state_metrics = provider::deepmerge::mergo(
    { for key, value in var.kube_state_metrics : key => value if !contains(["configs", "extra_configs"], key) },
    { extra_configs = local.kube_state_metrics_chart_overrides },
  )
}

module "example" {
  source                 = "../.."
  cluster_name           = "example"
  grafana_admin_password = "replace-with-secret"
  kube_state_metrics = {
    replicas              = 2
    pod_disruption_budget = { minAvailable = 1 }
    affinity              = { podAntiAffinity = { requiredDuringSchedulingIgnoredDuringExecution = [{ topologyKey = "kubernetes.io/hostname", labelSelector = { matchLabels = { "app.kubernetes.io/name" = "kube-state-metrics" } } }] } }
  }
}

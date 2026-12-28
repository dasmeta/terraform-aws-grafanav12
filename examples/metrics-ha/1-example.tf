module "example" {
  source                 = "../.."
  cluster_name           = "example"
  grafana_admin_password = "replace-with-secret"
  kube_state_metrics = {
    configs = {
      resources = { requests = { cpu = "100m", memory = "128Mi" } }
    }
  }
}

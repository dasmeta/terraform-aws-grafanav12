# terraform-aws-grafanav12

This module is created(based on base module [`dasmeta/grafana/onpremise`](https://github.com/dasmeta/terraform-onpremise-grafana)) to manage grafana stack components on aws eks

## Grafana 13 upgrade

This wrapper selects the Grafana community Helm chart `15.5.3`, which packages
Grafana `13.4.1` and fixes
[CVE-2026-142621](https://grafana.com/security/security-advisories/cve-2026-142621/).
The chart repository and version are configurable through
`grafana.chart_repository` and `grafana.chart_version`; to keep the previous
chart during a staged migration, set `chart_version = "14.3.1"`. This wrapper
pins the released `dasmeta/grafana/onpremise` v2.0.9 module.

With VictoriaMetrics enabled, the module (since v2.0.7) merges available replicated storage histories
with query replication factor 2, rejects classified partial responses, and adds
a storage disruption budget and preferred host spreading. Explicit caller
overrides still win. Remove a query replication-factor-1 override only after
accepting the existing-history completeness tradeoff: writes during an outage
may have one copy and are not automatically backfilled. VMSelect arguments and
storage affinity can roll pods; the disruption budget does not control
StatefulSet rollouts or forced Spot loss. Preserve PVCs and validate a generated
plan before rollout. This update also inherits the base module's application
dashboard replica-query deduplication fixes since v2.0.3.

Back up Grafana's database and test sign-in, data sources, dashboards, and
alerting in a nonproduction environment before applying the new wrapper
version to production.

## Tempo service graph

The v2.0.2 base module also enables Tempo service-graph and span-metrics
processors when both Tempo and VictoriaMetrics are enabled. It configures the
Tempo datasource with `tracesToMetrics`, `serviceMap`, and `nodeGraph` so
Grafana can query the generated service-graph metrics.

The wrapper exposes the onpremise module's selectable metrics collector. The
backend flags install components independently, while `metrics_collector`
selects exactly one scraper:

- `prometheus.enabled = true` keeps kube-prometheus-stack installed and owns
  the Prometheus `PodMonitor`/`ServiceMonitor` CRDs.
- `victoria_metrics.enabled = true` installs the VictoriaMetrics storage/query
  cluster without a cluster-wide controller.
- `victoria_metrics.operator.enabled = true` installs the VictoriaMetrics
  Operator chart `0.67.2`, its CRDs/RBAC, and Operator-managed resources. The
  gate defaults to `false`.
- `metrics_collector = "prometheus"` keeps the Prometheus server active and
  remote-writes a validation copy to VictoriaMetrics.
- `metrics_collector = "victoria_metrics"` requires both VictoriaMetrics gates,
  disables Prometheus server scraping, and creates one Operator-managed
  `VMAgent`.

Keep both backends and the VM Operator enabled for the converter-based rollout.
In Victoria-selected mode Prometheus remains installed for CRD ownership, but
is not an active scraper. When only the VictoriaMetrics backend is wanted for
Prometheus remote-write/query validation, leave `operator.enabled = false`.

```hcl
prometheus = {
  enabled = true
}

victoria_metrics = {
  enabled = true
  operator = {
    enabled       = true
    chart_version = "0.67.2"
    release_name  = "victoria-metrics-operator"
    extra_configs = {}
  }
  agent = {
    name                 = "victoria-metrics-agent"
    replica_count        = 1
    extra_scrape_configs = []
    extra_configs        = {}
  }
}

metrics_collector = "prometheus"
```

Apply this Prometheus-first state first. Verify the Prometheus remote-write
queue is drained with
`max(prometheus_remote_storage_samples_pending) == 0` and that failed/retried
counters do not increase. Grafana can query both datasources; use the
VictoriaMetrics datasource to verify the copied application and
kube-state-metrics series.

Then change only `metrics_collector` to `"victoria_metrics"` and apply during
an agreed handoff window. The Operator converts application
`PodMonitor`/`ServiceMonitor` resources, including authorization Secret
selectors, and the module creates a native kube-state-metrics
`VMServiceScrape` named `<Service fullname>-victoria-metrics`, distinct from
the Operator-converted source monitor during handoff. If a caller supplies an inline job named exactly
`kube-state-metrics`, that job is preserved and suppresses the native object.
Do not place token/password values in `agent.extra_scrape_configs`; keep auth
in application-owned monitor Secret selectors.

The pinned Operator chart's chart-owned ClusterRole grants cluster-wide
wildcard verbs on `secrets` and `secrets/finalizers`. Restrict and audit the
Operator service account. Terraform does not read source Secret values; the
Operator writes generated VMAgent configuration to its own Secret at runtime.

After the switch, require
`max(vmagent_remotewrite_pending_data_bytes) == 0`, healthy targets, the
required application metrics, and no increase in VMAgent connection-read,
connection-write, dial, retry, or dropped-packet counters. Confirm exactly one
active scraper. Roll back by changing only the selector to `"prometheus"`
while both flags stay enabled. The cluster release, vmstorage PVC identities,
retention, and historical samples remain unchanged; a switch can create a
bounded overlap/gap and does not backfill missing samples.

The wrapper forwards `metrics_collector` and the complete `victoria_metrics`
object to its pinned `dasmeta/grafana/onpremise` module.
At this moment we support managing
- Grafana stack
  - grafana
  - prometheus
  - loki_stack(with promtail collector)
  - tempo
- Grafana Dashboard with `dashboard` submodule
- Grafana Alerts with `alerts` submodule
- Grafana Contact Points with `contact-points` submodule
- Grafana Notification Policies with `notifications` submodule

Environment-label based routing can be configured via existing `alerts.notifications.policies[*].matchers` rules, with a fallback `contact_point` for unmatched environments.

`application_dashboard` accepts block-specific, heterogeneous row shapes. A
service row, an AWS SES row, and an SLA row can coexist without adding unused
placeholder attributes.

## Dedicated multi-environment routing test

Use `tests/multi-environment-alert-routing` for focused validation of matcher-based routing without modifying `tests/base`.

```bash
cd tests/multi-environment-alert-routing
terraform init
terraform validate
```

Routing example (AWS wrapper context):

```hcl
alerts = {
  notifications = {
    contact_point = "ops-fallback"
    policies = [
      { contact_point = "Slack-dev", matchers = [{ label = "env", match = "=", value = "dev" }] },
      { contact_point = "Slack-stage", matchers = [{ label = "env", match = "=", value = "stage" }] },
      { contact_point = "Slack-prod", matchers = [{ label = "env", match = "=", value = "prod" }] }
    ]
  }
}
```

## S3 public ACL handling

For the module-managed Loki and Tempo buckets, `ignore_public_acls` is exposed directly on the existing bucket-related inputs:

```hcl
tempo = {
  enabled             = true
  ignore_public_acls  = true
}

loki_stack = {
  enabled = true
  send_logs_s3 = {
    ignore_public_acls = true
  }
}
```

## Karpenter monitoring (enabled by default)

`eks_monitoring.karpenter` adds karpenter monitoring to the stack:
- a scrape job for the karpenter metrics service(`karpenter/karpenter`, port `http-metrics`), added to the active metrics collector(prometheus or the victoria-metrics agent)
- a dedicated `Karpenter` dashboard(folder `EKS`) with two rows: the karpenter controller pods as a standard `block/service`(the container is `controller`, the deployment is `karpenter`) and a `block/karpenter` row with nodes, drift, disruption, capacity, cloud provider errors, spot interruption and controller panels
- the alerts of both rows: controller pod alerts(no replicas, unavailable replicas, restarts, memory) and karpenter alerts(node drifted for more than 24 hours, node not initialized, pods pending, pods waiting for a scheduling decision(3m), slow node launch for pending pods(5m), launch errors, interruptions not handled, nodepool limit, metrics not scraped)

All alerts treat "no data" as OK, so clusters without karpenter get no alerts. Everything can be tuned or switched off:

```hcl
eks_monitoring = {
  karpenter = {
    # enabled = false # turns off scrape, dashboard and alerts
    dashboard = {
      # folder_uid    = "abc123" # use an existing grafana folder(for example one managed outside this module) instead of creating `EKS`
      # create_folder = false    # or look up an existing folder by its name(folder_name) instead of creating it
      widgets = { controller = false }                   # karpenter row widget groups: nodes, drift, disruption, capacity, cloud_provider, controller, interruption
      service = { log_widgets = { enabled = false } }    # controller block/service row options
    }
    alerts = {
      service   = { restarts = { enabled = false } }     # controller block/service alerts overrides
      karpenter = {                                      # karpenter alerts overrides, see dasmeta/grafana/onpremise modules/dashboard/modules/alerts/block-karpenter
        node_drift_stuck = { threshold_hours = 48, labels = { priority = "P1" } }
        disruption_rate  = { enabled = true, threshold = 30 }
      }
    }
  }
}
```

## Known issues
Grafana provider sometimes has issues with endpoints behind WAFs: https://github.com/grafana/terraform-provider-grafana/issues/1851


# Release important notes and upgrade guides
- <1.1.0 to >=1.1.0 brings several BREAKING changes which are described in terraform-onpremise-grafana module [<1.27.0 to >=1.27.0 upgrade guide](https://github.com/dasmeta/terraform-onpremise-grafana#:~:text=enable%20apply%20again-,%3C1.27.0%20to%20%3E%3D1.27.0,-In%20this%20release)

## example for dashboard
```hcl
module "this" {
  source  = "dasmeta/grafanav12/aws"
  # version = "x.y.z" # set version constraint when using the module to not have auto upgrade and possible breaks

  name         = "Test-dashboard"
  cluster_name = "eks-dev"

  application_dashboard = {
    rows : [
      { type : "block/sla", sla_ingress_type = "alb", load_balancer_arn = "load_balancer_arn", datasource_uid = "cloudwatch", region = "us-east-2" },
      { type : "block/alb_ingress", load_balancer_arn = "load_balancer_arn", region : "us-east-2" },
      { type : "block/service", name = "worker", show_err_logs = true },
      { type : "block/cloudwatch", region : "us-east-2" }
    ]
    data_source = {
      uid : "cloudwatch"
    }
    variables = [
      {
        "name" : "namespace",
        "options" : [
          {
            "value" : "prod"
          },
          {
            "selected" : true,
            "value" : "dev"
          }
        ],
      }
    ]
  }
  alerts = {
    rules = [
      {
        "datasource" : "prometheus",
        "equation" : "gt",
        "expr" : "avg(increase(nginx_ingress_controller_request_duration_seconds_sum[3m])) / 10",
        "folder_name" : "Nginx Alerts",
        "function" : "mean",
        "name" : "Latency P1",
        "labels" : {
          "priority" : "P1",
        }
        "threshold" : 3

        # we override no-data/exec-error state for this example/test only, it is supposed this values will not be set here so they get their default ones
        "no_data_state" : "OK"
        "exec_err_state" : "OK"
        # "exec_err_state" : "Alerting" # uncomment to trigger new alert
      },
      {
        "datasource" : "prometheus",
        "equation" : "gt",
        "expr" : "avg(increase(nginx_ingress_controller_request_duration_seconds_sum[3m])) / 10",
        "folder_name" : "Nginx Alerts",
        "function" : "mean",
        "name" : "Latency P2",
        "labels" : {
          "priority" : "P2",
        }
        "threshold" : 3

        # we override no-data/exec-error state for this example/test only, it is supposed this values will not be set here so they get their default ones
        "no_data_state" : "OK"
        "exec_err_state" : "OK"
        # "exec_err_state" : "Alerting" # uncomment to trigger new alert
      }
    ]
  }

  grafana = {

    resources = {
      request = {
        cpu = "1"
        mem = "1Gi"
      }
    }
    ingress = {
      type            = "alb"
      tls_enabled     = true
      public          = true
      alb_certificate = "cert_arn"

      hosts = ["grafana.example.com"]
      additional_annotations = {
        "alb.ingress.kubernetes.io/group.name" = "dev-ingress"
      }
    }


  }

  tempo = {
    enabled = true
  }

  loki_stack = {
    enabled = true

  }

  prometheus = {
    enabled = true
  }

  grafana_admin_password = "admin"
}
```

<!-- BEGINNING OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.3 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | ~> 5.0 |
| <a name="requirement_deepmerge"></a> [deepmerge](#requirement\_deepmerge) | ~> 1.1 |
| <a name="requirement_grafana"></a> [grafana](#requirement\_grafana) | ~> 4.0 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | ~> 2.4 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | 5.100.0 |
| <a name="provider_random"></a> [random](#provider\_random) | 3.9.1 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_grafana_cloudwatch_role"></a> [grafana\_cloudwatch\_role](#module\_grafana\_cloudwatch\_role) | dasmeta/iam/aws//modules/role | 1.3.0 |
| <a name="module_karpenter_dashboard"></a> [karpenter\_dashboard](#module\_karpenter\_dashboard) | dasmeta/grafana/onpremise//modules/dashboard | 2.0.3 |
| <a name="module_loki_bucket"></a> [loki\_bucket](#module\_loki\_bucket) | dasmeta/s3/aws | 1.3.2 |
| <a name="module_s3_eks_role"></a> [s3\_eks\_role](#module\_s3\_eks\_role) | dasmeta/iam/aws//modules/role | 1.3.0 |
| <a name="module_tempo_bucket"></a> [tempo\_bucket](#module\_tempo\_bucket) | dasmeta/s3/aws | 1.3.2 |
| <a name="module_this"></a> [this](#module\_this) | dasmeta/grafana/onpremise | 2.0.9 |

## Resources

| Name | Type |
| ---- | ---- |
| [random_string.random](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/string) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_eks_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_cluster) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_alerts"></a> [alerts](#input\_alerts) | Alerting configurations, NOTE: we have also option to create alert rules attached to dashboard widget blocks | <pre>object({<br/>    alert_interval_seconds  = optional(number, 10)       # The interval, in seconds, at which all rules in the group are evaluated. If a group contains many rules, the rules are evaluated sequentially<br/>    disable_provenance      = optional(bool, true)       # Allow modifying resources from other sources than Terraform or the Grafana API<br/>    create_folder           = optional(bool, false)      # whether to create folder to place app dashboard and alerts there, if folder with provided name exist already no need to create it again<br/>    folder_name             = optional(string, null)     # The folder name for dashboard, if not set it defaults to var.application_dashboard.folder_name<br/>    group                   = optional(string, "custom") # The alerts general group name<br/>    enable_message_template = optional(bool, true)       # Whether to enable the message template for the alerts<br/>    # Predefined annotations structure for all alerts<br/>    # These annotations will be applied to all alerts and can be overridden by rule-specific annotations<br/>    # Values provided here will also be available in notification templates<br/>    annotations = optional(object({<br/>      component    = optional(string, "") # Component or service name (e.g., "kubernetes", "database", "api")<br/>      owner        = optional(string, "") # Team or person responsible for the alert (e.g., "Platform Team", "DevOps")<br/>      issue_phrase = optional(string, "") # Brief description of the issue type (e.g., "Service Issue", "Infrastructure Alert")<br/>      impact       = optional(string, "") # Description of the impact (e.g., "Service degradation", "Complete outage")<br/>      runbook      = optional(string, "") # URL to runbook or documentation for resolving the issue<br/>      provider     = optional(string, "") # Cloud provider or platform (e.g., "AWS EKS", "GCP", "Azure")<br/>      account      = optional(string, "") # Account or environment identifier (e.g., "production", "staging")<br/>      threshold    = optional(string, "") # Threshold value that triggered the alert (e.g., "80%", "100ms")<br/>      metric       = optional(string, "") # Metric name or type being monitored (e.g., "cpu-usage", "response-time")<br/>    }), {})<br/><br/>    # Predefined labels structure for all alerts<br/>    labels = optional(object({<br/>      priority = optional(string, "P2")<br/>      severity = optional(string, "warning")<br/>      env      = optional(string, "")<br/>    }), {})<br/>    disk_capacity = optional(object({<br/>      enabled              = optional(bool, true)           # Whether to create the global PVC disk-capacity alert<br/>      folder_name          = optional(string, null)         # The folder name for this alert, if not set it defaults to var.alerts.folder_name<br/>      group                = optional(string, "storage")    # Grafana alert group name for the disk-capacity rule<br/>      datasource           = optional(string, null)         # Datasource UID, defaulting to the active metrics datasource<br/>      datasource_type      = optional(string, "prometheus") # Grafana datasource plugin type<br/>      namespace            = optional(string, ".*")         # Namespace regex for matching PVC metrics<br/>      pvc                  = optional(string, ".*")         # PersistentVolumeClaim regex<br/>      threshold            = optional(number, 90)           # Disk usage percent threshold<br/>      pending_period       = optional(string, "5m")         # How long the threshold must be exceeded before firing<br/>      no_data_state        = optional(string, "NoData")     # Alert state when the query returns no data<br/>      exec_err_state       = optional(string, "Error")      # Alert state when query evaluation fails<br/>      interval_ms          = optional(number, 1000)         # Query interval in milliseconds<br/>      function             = optional(string, "last")       # Grafana reduce function for query results<br/>      settings_mode        = optional(string, "replaceNN")  # How the reducer handles non-numeric samples<br/>      settings_replaceWith = optional(number, 0)            # Replacement value for non-numeric samples<br/>      labels               = optional(map(any), {})         # Additional rule labels<br/>      annotations          = optional(map(string), {})      # Additional rule annotations<br/>    }), {})<br/>    rules = optional(<br/>      list(object({                                 # Describes custom alert rules<br/>        name           = string                     # The name of the alert rule<br/>        folder_name    = optional(string, null)     # The folder name for the alert rule, if not set it defaults to var.alerts.folder_name<br/>        no_data_state  = optional(string, "NoData") # Describes what state to enter when the rule's query returns No Data<br/>        exec_err_state = optional(string, "Error")  # Describes what state to enter when the rule's query is invalid and the rule cannot be executed<br/><br/>        labels               = optional(map(any), {})        # Labels help to define matchers in notification policy to control where to send each alert. Can be any key-value pairs<br/>        annotations          = optional(map(string), {})     # Annotations to set to the alert rule. Annotations will be used to customize the alert message in notifications template. Can be any key-value pairs<br/>        group                = optional(string, "custom")    # Grafana alert group name in which the rule will be created/grouped<br/>        datasource           = string                        # Name of the datasource used for the alert<br/>        expr                 = optional(string, null)        # Full expression for the alert<br/>        metric_name          = optional(string, "")          # Prometheus metric name which queries the data for the alert<br/>        metric_function      = optional(string, "")          # Prometheus function used with metric for queries, like rate, sum etc.<br/>        metric_interval      = optional(string, "")          # The time interval with using functions like rate<br/>        settings_mode        = optional(string, "replaceNN") # The mode used in B block, possible values are Strict, replaceNN, dropNN<br/>        settings_replaceWith = optional(number, 0)           # The value by which NaN results of the query will be replaced<br/>        filters              = optional(any, {})             # Filters object to identify each service for alerting<br/>        function             = optional(string, "mean")      # One of Reduce functions which will be used in B block for alerting<br/>        equation             = string                        # The equation in the math expression which compares B blocks value with a number and generates an alert if needed. Possible values: gt, lt, gte, lte, e<br/>        threshold            = number                        # The value against which B blocks are compared in the math expression<br/>    })), [])<br/>    contact_points = optional(object({<br/>      slack = optional(list(object({                                                         # Slack contact points list<br/>        name                    = string                                                     # The name of the contact point<br/>        endpoint_url            = optional(string, "https://slack.com/api/chat.postMessage") # Use this to override the Slack API endpoint URL to send requests to<br/>        icon_emoji              = optional(string, "")                                       # The name of a Slack workspace emoji to use as the bot icon<br/>        icon_url                = optional(string, "")                                       # A URL of an image to use as the bot icon<br/>        recipient               = optional(string, null)                                     # Channel, private group, or IM channel (can be an encoded ID or a name) to send messages to<br/>        text                    = optional(string, "")                                       # Templated content of the message<br/>        title                   = optional(string, "")                                       # Templated title of the message<br/>        token                   = optional(string, "")                                       # A Slack API token,for sending messages directly without the webhook method<br/>        webhook_url             = optional(string, "")                                       # A Slack webhook URL,for sending messages via the webhook method<br/>        username                = optional(string, "")                                       # Username for the bot to use<br/>        disable_resolve_message = optional(bool, false)                                      # Whether to disable sending resolve messages<br/>      })), [])<br/>      opsgenie = optional(list(object({                                                  # OpsGenie contact points list<br/>        name                    = string                                                 # The name of the contact point<br/>        api_key                 = string                                                 # The OpsGenie API key to use<br/>        auto_close              = optional(bool, false)                                  # Whether to auto-close alerts in OpsGenie when they resolve in the Alert manager<br/>        message                 = optional(string, "")                                   # The templated content of the message<br/>        api_url                 = optional(string, "https://api.opsgenie.com/v2/alerts") # Allows customization of the OpsGenie API URL<br/>        disable_resolve_message = optional(bool, false)                                  # Whether to disable sending resolve messages<br/>      })), [])<br/>      teams = optional(list(object({                    # Teams contact points list<br/>        name                    = string                # The name of the contact point<br/>        url                     = string                # The MS Teams Webhook URL to use<br/>        message                 = optional(string, "")  # The templated content of the message<br/>        disable_resolve_message = optional(bool, false) # Whether to disable sending resolve messages<br/>        section_title           = optional(string, "")  # The templated subtitle for each message section.<br/>        title                   = optional(string, "")  # The templated title of the message<br/>      })), [])<br/>      webhook = optional(list(object({                     # Contact points that send notifications to an arbitrary webhook, using the Prometheus webhook format<br/>        name                      = string                 # The name of the contact point<br/>        url                       = string                 # The URL to send webhook requests to<br/>        authorization_credentials = optional(string, null) # Allows a custom authorization scheme - attaches an auth header with this value. Do not use in conjunction with basic auth parameters<br/>        authorization_scheme      = optional(string, null) # Allows a custom authorization scheme - attaches an auth header with this name. Do not use in conjunction with basic auth parameters<br/>        basic_auth_password       = optional(string, null) # The password component of the basic auth credentials to use<br/>        basic_auth_user           = optional(string, null) # The username component of the basic auth credentials to use<br/>        disable_resolve_message   = optional(bool, false)  # Whether to disable sending resolve messages. Defaults to<br/>        settings                  = optional(any, null)    # Additional custom properties to attach to the notifier<br/>      })), [])<br/>    }), null)<br/>    notifications = optional(object({<br/>      contact_point   = optional(string, "Slack")       # The default contact point to route all unmatched notifications to<br/>      group_by        = optional(list(string), ["..."]) # A list of alert labels to group alerts into notifications by<br/>      group_interval  = optional(string, "5m")          # Minimum time interval between two notifications for the same group<br/>      repeat_interval = optional(string, "4h")          # Minimum time interval for re-sending a notification if an alert is still firing<br/><br/>      mute_timing = optional(object({                  # Mute timing config, which will be applied on all policies<br/>        name = optional(string, "Default mute timing") # the name of mute timing<br/>        intervals = optional(list(object({             # the mute timing interval configs<br/>          weekdays      = optional(string, null)<br/>          days_of_month = optional(string, null)<br/>          months        = optional(string, null)<br/>          years         = optional(string, null)<br/>          location      = optional(string, null)<br/>          times = optional(object({<br/>            start = optional(string, "00:00")<br/>            end   = optional(string, "24:59")<br/>          }), null)<br/>        })), [])<br/>      }), null)<br/><br/>      policies = optional(list(object({<br/>        contact_point = optional(string, null) # The contact point to route notifications that match this rule to<br/>        continue      = optional(bool, true)   # Whether to continue matching subsequent rules if an alert matches the current rule. Otherwise, the rule will be 'consumed' by the first policy to match it<br/>        group_by      = optional(list(string), ["..."])<br/><br/>        matchers = optional(list(object({<br/>          label = optional(string, "priority") # The name of the label to match against<br/>          match = optional(string, "=")        # The operator to apply when matching values of the given label. Allowed operators are = for equality, != for negated equality, =~ for regex equality, and !~ for negated regex equality<br/>          value = optional(string, "P1")       # The label value to match against<br/>        })), [])<br/>        policies = optional(list(object({ # sub-policies(there is also possibility to implement also ability for sub.sub.sub-policies, but for not seems existing configs are enough)<br/>          contact_point = optional(string, null)<br/>          continue      = optional(bool, true)<br/>          group_by      = optional(list(string), ["..."])<br/>          mute_timings  = optional(list(string), [])<br/><br/>          matchers = optional(list(object({<br/>            label = optional(string, "priority")<br/>            match = optional(string, "=")<br/>            value = optional(string, "P1")<br/>          })), [])<br/>        })), [])<br/>      })), [])<br/>    }), null)<br/>  })</pre> | `{}` | no |
| <a name="input_application_dashboard"></a> [application\_dashboard](#input\_application\_dashboard) | Dashboard configuration forwarded to dasmeta/grafana/onpremise. `type = any` is deliberate: dashboards and their rows can have block-specific, heterogeneous shapes that Terraform cannot safely coerce to one object type. Existing AWS wrapper defaults are preserved before forwarding.<br/><br/>Expected dashboard structure (documentation only):<pre>hcl<br/>application_dashboard = [<br/>  {<br/>    name                = string<br/>    defaults            = optional(any, {})<br/>    folder_name         = optional(string, "application-dashboard")<br/>    namespace           = optional(string, "prod")<br/>    rows                = optional(any, [])<br/>    time_range_hours    = optional(number, 6)<br/>    data_source         = optional({ uid = optional(string), type = optional(string, "prometheus") }, {})<br/>    loki_datasource_uid = optional(string, "loki")<br/>    variables = optional(list(object({<br/>      name             = string<br/>      type             = optional(string, "custom")<br/>      hide             = optional(number, 0)<br/>      includeAll       = optional(bool, false)<br/>      multi            = optional(bool, false)<br/>      query            = optional(string, "")<br/>      queryValue       = optional(string, "")<br/>      skipUrlSync      = optional(bool, false)<br/>      allowCustomValue = optional(bool, false)<br/>      options = optional(list(object({<br/>        selected = optional(bool, false)<br/>        value    = string<br/>        text     = optional(string)<br/>      })), [])<br/>    })), [])<br/>    alerts = optional(any, { enabled = true })<br/>  }<br/>]</pre> | `any` | `[]` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | name of the eks cluster | `string` | n/a | yes |
| <a name="input_dashboards_json_files"></a> [dashboards\_json\_files](#input\_dashboards\_json\_files) | Json definition of dashboard. For quickly provisioning the dashboards | `list(string)` | `[]` | no |
| <a name="input_deploy_grafana_stack_dashboard"></a> [deploy\_grafana\_stack\_dashboard](#input\_deploy\_grafana\_stack\_dashboard) | Whether to deploy the grafana stack dashboard | `bool` | `true` | no |
| <a name="input_deployment_name"></a> [deployment\_name](#input\_deployment\_name) | n/a | `string` | `"Main Dashboard"` | no |
| <a name="input_eks_monitoring"></a> [eks\_monitoring](#input\_eks\_monitoring) | EKS cluster level components monitoring, enabled by default. Each component gets its metrics scrape, a dedicated dashboard and alerts | <pre>object({<br/>    karpenter = optional(object({                  # karpenter node autoscaler monitoring: metrics scrape, dedicated dashboard and alerts<br/>      enabled      = optional(bool, true)          # whether karpenter monitoring is enabled, alerts stay silent on clusters without karpenter(no data is treated as OK)<br/>      namespace    = optional(string, "karpenter") # the namespace where karpenter is installed<br/>      service_name = optional(string, "karpenter") # the karpenter metrics service name, it is also used as scrape job name<br/>      scrape = optional(object({                   # karpenter metrics scrape config, added to the active metrics collector(prometheus or victoria_metrics agent)<br/>        enabled = optional(bool, true)             # whether to add scrape config for karpenter metrics, disable if karpenter metrics are already scraped some other way(the job name should then be set in alerts.karpenter.metrics_scrape.job)<br/>        port    = optional(string, "http-metrics") # the karpenter service metrics port name<br/>      }), {})<br/>      dashboard = optional(object({                                                       # the dedicated karpenter dashboard, it contains controller service block and karpenter block rows<br/>        enabled             = optional(bool, true)                                        # whether to create the karpenter dashboard, alerts are created along with dashboard so disabling dashboard disables alerts too<br/>        name                = optional(string, "Karpenter")                               # the dashboard name<br/>        folder_name         = optional(string, "EKS")                                     # the dashboard and its alerts folder<br/>        folder_uid          = optional(string, null)                                      # uid of an existing grafana folder to use(for example one managed outside this module), when set no folder is created or looked up, can not be combined with create_folder = true<br/>        create_folder       = optional(bool, null)                                        # null: reuse the folder if this module's grafana stack manages one with folder_name, otherwise create it; false: use an existing folder found by folder_name; true: always create the folder<br/>        karpenter_row_title = optional(string, "Karpenter exposed metrics based widgets") # the title of the karpenter metrics row, the controller row title can be set with `service = { block_name = "..." }`<br/>        widgets             = optional(any, {})                                           # karpenter block widget groups switches: nodes, drift, disruption, capacity, cloud_provider, controller, interruption(all true here, interruption is turned on by this module as EKS karpenter uses the SQS interruption queue)<br/>        service             = optional(any, {})                                           # extra options for the controller `block/service` row, for example `{ block_name = "Controller", log_widgets = { enabled = false } }`<br/>      }), {})<br/>      alerts = optional(object({         # karpenter alerts configs<br/>        enabled   = optional(bool, true) # whether karpenter alerts are enabled<br/>        service   = optional(any, {})    # controller pod alerts(standard `block/service` alerts) overrides, deep-merged over the module defaults: replicas_no/unavailable_replicas/restarts/memory are on, cpu is off as karpenter runs without cpu limit<br/>        karpenter = optional(any, {})    # karpenter specific alerts(`block/karpenter` alerts) overrides: node_drift_stuck(24h), node_not_initialized(30m), pods_pending(15m), scheduling_undecided(3m), node_launch_slow(5m), launch_errors, interruption_not_handled(turned on by this module for the EKS SQS interruption queue), nodepool_limit(90%), metrics_scrape are on, disruption_rate is off<br/>      }), {})<br/>    }), {})<br/>  })</pre> | `{}` | no |
| <a name="input_grafana"></a> [grafana](#input\_grafana) | Values to construct the values file for Grafana Helm chart | <pre>object({<br/>    enabled          = optional(bool, true)<br/>    namespace        = optional(string, null) # the namespace fallbacks to var.namespace if not specified<br/>    create_namespace = optional(bool, true)   # whether create namespace if not exist<br/>    chart_version    = optional(string, "15.5.3")<br/>    chart_repository = optional(string, "https://grafana-community.github.io/helm-charts")<br/>    resources = optional(object({<br/>      requests = optional(object({<br/>        cpu    = optional(string, "1")<br/>        memory = optional(string, "2Gi")<br/>      }), {})<br/>      limits = optional(object({<br/>        cpu    = optional(string, "2")<br/>        memory = optional(string, "3Gi")<br/>      }), {})<br/>    }), {})<br/>    database = optional(object({           # configure external(or in helm created) database base storing/persisting grafana data<br/>      enabled       = optional(bool, true) # whether database based persistence is enabled<br/>      create        = optional(bool, true) # whether to create mysql databases or use already existing database<br/>      name          = optional(string, "grafana")<br/>      type          = optional(string, "mysql") # when we set external database we can set any sql compatible one like postgresql or ms sql, but when we create database it supports only mysql and changing this field do not affect<br/>      host          = optional(string, null)    # it will set right host for grafana mysql in case create=true<br/>      user          = optional(string, "grafana")<br/>      password      = optional(string, null)     # if not set it will use var.grafana_admin_password<br/>      root_password = optional(string, null)     # if not set it will use var.grafana_admin_password<br/>      persistence = optional(object({            # allows to configure created(when database.create=true) mysql databases storage/persistence configs<br/>        enabled       = optional(bool, true)     # whether to have created in k8s mysql database with persistence<br/>        size          = optional(string, "20Gi") # the size of primary persistent volume of mysql when creating it<br/>        storage_class = optional(string, "gp2")  # default storage class for the mysql database, TODO: consider switching to gp3 or ever better leave empty to use default storage class<br/>      }), {})<br/>      # the size of primary persistent volume of mysql when creating it<br/>      extra_flags = optional(string, "--skip-log-bin") # allows to set extra flags(whitespace separated) on grafana mysql primary instance, we have by default skip-log-bin flag set to disable bin-logs which overload mysql disc and/but we do not use multi replica mysql here<br/>    }), {})<br/>    persistence = optional(object({ # configure pvc base storing/persisting grafana data(it uses sqlite DB in this mode), NOTE: we use mysql database for data storage by default and no need to enable persistence if DB is set, so that we have persistence disable here by default<br/>      enabled       = optional(bool, false)<br/>      type          = optional(string, "pvc")<br/>      size          = optional(string, "20Gi")<br/>      storage_class = optional(string, "gp2") # TODO: consider switching to gp3 or ever better leave empty to use default storage class<br/>    }), {})<br/>    ingress = optional(object({<br/>      additional_annotations = optional(map(string), {})<br/>      hosts                  = optional(list(string), ["grafana.example.com"])<br/>      path                   = optional(string, "/")<br/>      path_type              = optional(string, "Prefix")<br/>      type                   = optional(string, "alb")<br/>      public                 = optional(bool, true)<br/>      tls_enabled            = optional(bool, true)<br/>      alb_certificate        = optional(string, "")<br/>    }), {})<br/><br/>    service_account = optional(object({<br/>      name        = optional(string, "grafana")<br/>      enable      = optional(bool, true)<br/>      annotations = optional(map(string), {})<br/>    }), {})<br/><br/>    redundancy = optional(object({<br/>      enabled      = optional(bool, false)<br/>      max_replicas = optional(number, 4)<br/>      min_replicas = optional(number, 1)<br/>    }), {})<br/><br/>    datasources = optional(list(map(any)), []) # a list of grafana datasource configurations. Based on the type of the datasource the module will fill in the missing configuration for some supported datasources. Mandatory are name and type fields<br/>    trace_log_mapping = optional(object({<br/>      enabled       = optional(bool, false)<br/>      trace_pattern = optional(string, "trace_id=(\\w+)")<br/>    }), {})<br/><br/>    replicas            = optional(number, 1)<br/>    extra_configs       = optional(any, {}) # allows to pass extra/custom configs to grafana helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/grafana/grafana?modal=values<br/>    mysql_extra_configs = optional(any, {}) # allows to pass extra/custom configs to grafana-mysql created helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/bitnami/mysql?modal=values<br/>    sso_settings = optional(map(object({    # SSO settings for Grafana. Supports OAuth2 providers (gitlab, github, google, azuread, okta, generic_oauth), SAML, and LDAP. The map key should be the provider name, NOTE: that multiple providers can be passed but if a user(email is identifier) got logged in by using one of the providers it may fail to login by using another provider.<br/>      oauth2_settings = optional(object({<br/>        name                       = string                # Display name shown on the login page as "Sign in with...". This is different from the provider name (which is the map key like "gitlab", "github", "google", "azuread", "okta", "generic_oauth", "saml", "ldap"). The provider name determines the OAuth2 endpoints, while this name is just the label shown to users (e.g., "GitLab", "GitHub", "Company SSO")<br/>        client_id                  = string                # The client ID of your OAuth2 application<br/>        client_secret              = string                # The client secret of your OAuth2 application<br/>        auth_url                   = optional(string)      # OAuth2 authorization URL (not needed for built-in providers: gitlab, github, google, azuread, okta)<br/>        token_url                  = optional(string)      # OAuth2 token URL (not needed for built-in providers: gitlab, github, google, azuread, okta)<br/>        api_url                    = optional(string)      # OAuth2 API URL (not needed for built-in providers: gitlab, github, google, azuread, okta)<br/>        allow_sign_up              = optional(bool, true)  # If true, new users can automatically create Grafana accounts on first login<br/>        auto_login                 = optional(bool, false) # If true, automatically logs in users, skipping the login screen<br/>        scopes                     = optional(string)      # Comma or space-separated list of OAuth2 scopes (e.g., "openid email profile" for GitLab)<br/>        allowed_groups             = optional(string)      # Comma or space-separated list of GitLab group names (e.g., "org-1", "org-2", "dev-team"). In GitLab, "group" is the organizational unit (like "organization" in GitHub). User must be a MEMBER of at least one of these groups to log in. This checks GROUP MEMBERSHIP, NOT the user's role within the group (Maintainer/Developer/Guest). For GitHub: organization names. Requires OAuth scope "read_api" for GitLab or "read:org" for GitHub.<br/>        allowed_domains            = optional(string)      # Comma or space-separated list of email domains. User must belong to at least one domain to log in. For GitHub: requires "user:email" scope and the user's email must be verified in GitHub. Email privacy settings in GitHub may prevent this from working.<br/>        role_attribute_path        = optional(string)      # JSONPath expression to map OAuth provider groups to Grafana roles. Checks if user is a member of SPECIFIC groups (not org names). Example: "contains(groups[*], 'grafana-admin') && 'Admin' || contains(groups[*], 'grafana-editor') && 'Editor' || 'Viewer'" means: if user is in "grafana-admin" group → Admin role, if in "grafana-editor" group → Editor role, otherwise → Viewer. These groups (e.g., "grafana-admin", "grafana-editor") must exist in your GitLab/GitHub and users must be added to them. Different from allowed_groups which checks org membership.<br/>        role_attribute_strict      = optional(bool)        # If true, requires role_attribute_path to be set and valid<br/>        allow_assign_grafana_admin = optional(bool)        # If true, allows assigning Grafana Admin role via OAuth<br/>        skip_org_role_sync         = optional(bool)        # If true, skips syncing organization roles from OAuth<br/>      }))<br/>      saml_settings = optional(object({<br/>        name             = string                # Display name shown on the login page as "Sign in with..."<br/>        idp_metadata_url = optional(string)      # URL to the SAML Identity Provider metadata XML file<br/>        allow_sign_up    = optional(bool, true)  # If true, new users can automatically create Grafana accounts on first login<br/>        auto_login       = optional(bool, false) # If true, automatically logs in users, skipping the login screen<br/>      }))<br/>      ldap_settings = optional(object({<br/>        allow_sign_up = optional(bool, true) # If true, new users can automatically create Grafana accounts on first login<br/>        config = object({<br/>          servers = list(object({<br/>            host            = string                # LDAP server hostname or IP address<br/>            port            = optional(number, 389) # LDAP server port (default: 389 for LDAP, 636 for LDAPS)<br/>            search_base_dns = list(string)          # Base DNs to search for users (e.g., ["ou=users,dc=example,dc=com"])<br/>            search_filter   = string                # LDAP search filter to find users (e.g., "(cn=%s)" or "(uid=%s)")<br/>          }))<br/>        })<br/>      }))<br/>    })), {})<br/>  })</pre> | `{}` | no |
| <a name="input_grafana_admin_password"></a> [grafana\_admin\_password](#input\_grafana\_admin\_password) | grafana admin user password | `string` | `""` | no |
| <a name="input_kube_state_metrics"></a> [kube\_state\_metrics](#input\_kube\_state\_metrics) | Independent kube-state-metrics release settings. Unset chart settings inherit the pinned defaults. | <pre>object({<br/>    enabled           = optional(bool, true)                   # Install the independent kube-state-metrics release.<br/>    namespace         = optional(string)                       # Namespace override; otherwise use the onpremise default.<br/>    create_namespace  = optional(bool, true)                   # Create the release namespace when required.<br/>    chart_version     = optional(string, "7.8.1")              # Helm chart version.<br/>    release_name      = optional(string, "kube-state-metrics") # Helm release name.<br/>    fullname_override = optional(string)                       # Override the workload and service names.<br/>    configs = optional(object({                                # Common chart settings; omitted fields use the pinned chart defaults.<br/>      replicas              = optional(number)                 # Full replicas; the chart defaults to one.<br/>      resources             = optional(any)                    # Per-replica Kubernetes resource requests and limits.<br/>      affinity              = optional(any)                    # Kubernetes affinity rules.<br/>      pod_disruption_budget = optional(any)                    # Chart disruption-budget configuration.<br/>    }), {})<br/>    extra_configs = optional(any, {}) # Additional chart values, deep-merged after configs.<br/>  })</pre> | `{}` | no |
| <a name="input_loki_stack"></a> [loki\_stack](#input\_loki\_stack) | Values to pass to loki helm chart | <pre>object({<br/>    enabled          = optional(bool, false)<br/>    namespace        = optional(string, null) # the namespace fallbacks to var.namespace if not specified<br/>    create_namespace = optional(bool, true)   # whether create namespace if not exist<br/><br/>    loki = optional(object({<br/>      chart_version    = optional(string, "6.34.0")       # the loki chart version, NOTE: the helm versions >=6.35.0 bring loki-0 pod crash-loops with default configs, makes ure you test things before helm upgrade to newer versions<br/>      release_name     = optional(string, "loki")         # the loki chart release name<br/>      deploymentMode   = optional(string, "SingleBinary") # we have SingleBinary mode by default, and in this mode distributor, ingester, querier, ... and several other components are within single binary loki app<br/>      replicas         = optional(number, 1)              # number of main loki replicas in SingleBinary mode<br/>      auth_enabled     = optional(bool, false)            # should authentication be enabled<br/>      structuredConfig = optional(any, {})                # this provide structured way to pass the loki all configs that available in https://grafana.com/docs/loki/latest/configure/ , for additional field support here code change may be needed or one can use extra_configs option<br/>      commonConfig = optional(object({                    # for more info check https://grafana.com/docs/loki/latest/configuration/#common_config<br/>        replication_factor = optional(number, 1)          # the number of ingesters to write to and read from.<br/>      }), {})<br/>      resources = optional(object({ # resources of loki in SingleBinary mode<br/>        requests = optional(object({<br/>          cpu    = optional(string, "1000m")<br/>          memory = optional(string, "1000Mi")<br/>        }), {})<br/>        limits = optional(object({<br/>          cpu    = optional(string, "1500m")<br/>          memory = optional(string, "2500Mi")<br/>        }), {})<br/>      }), {})<br/>      serviceAccount = optional(object({ # the service account configs that will be assigned to loki main component<br/>        enable      = optional(bool, true)<br/>        name        = optional(string, "loki")<br/>        annotations = optional(map(string), {})<br/>      }), {})<br/>      monitoring = optional(object({ # monitoring related configs<br/>        serviceMonitor = optional(object({<br/>          enabled = optional(bool, true) # whether service monitor is enabled<br/>        }), {})<br/>      }), {})<br/>      ingress = optional(object({ # allows to have loki service accessible from external<br/>        enabled = optional(bool, false)<br/>        type    = optional(string, "alb")<br/>        public  = optional(bool, true)<br/>        tls = optional(object({<br/>          enabled       = optional(bool, true)<br/>          cert_provider = optional(string, null)<br/>        }), {})<br/>        annotations = optional(map(string), {})<br/>        hosts       = optional(list(string), ["loki.example.com"])<br/>        path        = optional(string, "/")<br/>        path_type   = optional(string, "Prefix")<br/>      }), {})<br/>      schemaConfig = optional(list(object({           # Configures the chunk index schema and where it is stored. for more info check https://grafana.com/docs/loki/latest/configure/#schema_config<br/>        from         = optional(string, "2025-01-01") # defines starting at which date this storage schema will be applied        from         = optional(string, "2025-01-01")<br/>        object_store = optional(string, "s3")<br/>        store        = optional(string, "tsdb")<br/>        schema       = optional(string, "v13")<br/>        index = optional(object({<br/>          prefix = optional(string, "index_")<br/>          period = optional(string, "24h")<br/>        }), {})<br/>      })), [{}])<br/>      limits_config = optional(object({                                   # this allows setting limitations and enabling some features for loki. https://grafana.com/docs/loki/latest/configure/#limits_config<br/>        max_query_length          = optional(string, "7d1h")              # the limit to length of chunk store queries. 0 to disable.<br/>        volume_enabled            = optional(bool, true)                  # enables Loki log-volume index queries what can be used in grafana visualize log volume (LogQL → bytes_over_time)<br/>        allow_structured_metadata = optional(bool, true)                  # allow user to send structured metadata in push payload.<br/>        discover_log_levels       = optional(bool, true)                  # discover and add log levels(detected_level) during ingestion, if not present already.<br/>        deletion_mode             = optional(string, "filter-and-delete") # the Deletion mode, Can be one of 'disabled','filter-only', "filter-and-delete". When set to 'filter-only' or 'filter-and-delete', and if retention_enabled=true in the compactor config, then the log entry deletion API endpoints are available<br/>        retention_period          = optional(string, "360h")              # retention period to apply to stored data, only applies if retention_enabled=true in the compactor config. Must be either 0(disabled) or a multiple of 24h, 360h=15days<br/>      }), {})<br/>      compactor_options = optional(object({ # compactor component options, for retention the compactor must run/configured, in "SingleBinary" mode compactor runs in loki single binary and there is no need for compactor separate component so we need only<br/>        retention_enabled    = optional(bool, true)<br/>        working_directory    = optional(string, "/var/loki/compactor")<br/>        delete_request_store = optional(string, "filesystem")<br/>      }), {})<br/>      persistence = optional(object({ # enable persistent disk and configure<br/>        enabled      = optional(bool, true)<br/>        size         = optional(string, "20Gi")<br/>        storageClass = optional(string, "gp2") # TODO: consider switching to gp3 or ever better leave empty to use default storage class<br/>        selector     = optional(string, null)<br/>        annotations  = optional(any, {})<br/>      }), {})<br/>      storage = optional(any, {}) # the storage where loki will place its data, Loki requires a bucket for chunks and the ruler, if no custom configs passed here we create/use s3 storage default configs internally<br/><br/>      # loki stack other components configs(in SingleBinary mode most of them as separate component are disabled)<br/>      chunksCache = optional(object({            # memcached based cache service which being used for chunks caching and improves loki performance when querying data<br/>        enabled         = optional(bool, true)   # whether enabled, we have this enabled by default, but can be disabled manually<br/>        allocatedMemory = optional(number, 8192) # the memory in MBs we attach to this component, the pods requested memory being calculated based on expression round(allocatedMemory * 1.2)<br/>      }), {})<br/>      resultsCache = optional(object({           # memcached based cache service which being used for chunks caching and improves loki performance when querying data<br/>        enabled         = optional(bool, true)   # whether enabled, we have this enabled by default, but can be disabled manually<br/>        allocatedMemory = optional(number, 1024) # the memory in MBs we attach to this component, the pods requested memory being calculated based on expression round(allocatedMemory * 1.2)<br/>      }), {})<br/>      test           = optional(any, { enabled = false })               # helm tests configs<br/>      lokiCanary     = optional(any, { enabled = false })               # the Loki canary pushes logs to and queries from this loki installation to test that it's working correctly<br/>      ruler          = optional(any, { enabled = false, replicas = 0 }) # the internal loki alerting module, which we do not need as we are going to use grafana alerting mechanism<br/>      compactor      = optional(any, { replicas = 0 })                  # compactor component, in SingleBinary mode this included in loki<br/>      read           = optional(any, { replicas = 0 })                  # read component, in SingleBinary mode this included in loki<br/>      write          = optional(any, { replicas = 0 })                  # write component, in SingleBinary mode this included in loki<br/>      backend        = optional(any, { replicas = 0 })                  # backend component, in SingleBinary mode this included in loki<br/>      ingester       = optional(any, { replicas = 0 })                  # ingester component, in SingleBinary mode this included in loki<br/>      querier        = optional(any, { replicas = 0 })                  # querier component, in SingleBinary mode this included in loki<br/>      queryFrontend  = optional(any, { replicas = 0 })                  # queryFrontend component, in SingleBinary mode this included in loki<br/>      queryScheduler = optional(any, { replicas = 0 })                  # queryScheduler component, in SingleBinary mode this included in loki<br/>      distributor    = optional(any, { replicas = 0 })                  # distributor component, in SingleBinary mode this included in loki<br/>      indexGateway   = optional(any, { replicas = 0 })                  # indexGateway component, in SingleBinary mode this included in loki<br/>      bloomBuilder   = optional(any, { replicas = 0 })                  # bloomBuilder component, in SingleBinary mode this included in loki<br/>      bloomPlanner   = optional(any, { replicas = 0 })                  # bloomPlanner component, in SingleBinary mode this included in loki<br/>      bloomGateway   = optional(any, { replicas = 0 })                  # bloomGateway component, in SingleBinary mode this included in loki<br/><br/>      extra_configs = optional(any, {}) # allows to pass extra/custom configs to loki helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/grafana/loki?modal=values<br/>    }), {})<br/><br/>    send_logs_s3 = optional(object({ # aws s3 bucket configs which will be used as storage for loki<br/>      enable                  = optional(bool, true)<br/>      bucket_name             = optional(string, "") # if not passed loki-logs-${var.cluster_name}-${random_string.random.result} format will be used for name<br/>      aws_role_arn            = optional(string, "")<br/>      restrict_public_buckets = optional(bool, true)<br/>      block_public_acls       = optional(bool, true)<br/>      block_public_policy     = optional(bool, true)<br/>      ignore_public_acls      = optional(bool, true)<br/>    }), {})<br/>    # TODO: the promtail deprecated, consider to have this replaced with for example fluent/fluent-bit<br/>    promtail = optional(object({<br/>      enabled               = optional(bool, true)<br/>      chart_version         = optional(string, "6.17.1")<br/>      log_level             = optional(string, "info")<br/>      server_port           = optional(string, "3101")<br/>      clients               = optional(list(string), [])<br/>      log_format            = optional(string, "logfmt")<br/>      extra_scrape_configs  = optional(list(any), [])<br/>      extra_label_configs   = optional(list(map(string)), [])<br/>      extra_pipeline_stages = optional(any, [])<br/>      ignored_containers    = optional(list(string), [])<br/>      ignored_namespaces    = optional(list(string), [])<br/>      extra_configs         = optional(any, {}) # allows to pass extra/custom configs to promtail helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/grafana/promtail?modal=values<br/>    }), {})<br/>  })</pre> | `{}` | no |
| <a name="input_metrics_collector"></a> [metrics\_collector](#input\_metrics\_collector) | Active metrics scraper forwarded to dasmeta/grafana/onpremise. Supported values are prometheus and victoria\_metrics. | `string` | `"prometheus"` | no |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Name Prefix for policy,role ... | `string` | `""` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | n/a | `string` | `"monitoring"` | no |
| <a name="input_prometheus"></a> [prometheus](#input\_prometheus) | values to be used as prometheus's chart values | <pre>object({<br/>    enabled          = optional(bool, true)<br/>    namespace        = optional(string, null) # the namespace fallbacks to var.namespace if not specified<br/>    create_namespace = optional(bool, true)   # whether create namespace if not exist<br/>    chart_version    = optional(string, "75.8.0")<br/>    retention_days   = optional(string, "30d")<br/>    storage_class    = optional(string, "gp2") # TODO: consider switching to gp3 or ever better leave empty to use default storage class<br/>    storage_size     = optional(string, "100Gi")<br/>    access_modes     = optional(list(string), ["ReadWriteOnce"])<br/>    resources = optional(object({<br/>      requests = optional(object({<br/>        cpu    = optional(string, "3")<br/>        memory = optional(string, "4Gi")<br/>      }), {})<br/>      limits = optional(object({<br/>        cpu    = optional(string, "4")<br/>        memory = optional(string, "5Gi")<br/>      }), {})<br/>    }), {})<br/>    ingress = optional(object({<br/>      enabled     = optional(bool, false)<br/>      type        = optional(string, "alb")<br/>      public      = optional(bool, true)<br/>      tls_enabled = optional(bool, true)<br/><br/>      additional_annotations = optional(map(string), {})<br/>      hosts                  = optional(list(string), ["prometheus.example.com"])<br/>      path                   = optional(list(string), ["/"])<br/>      path_type              = optional(string, "Prefix")<br/>    }), {})<br/>    replicas                  = optional(number, 1)<br/>    enable_alertmanager       = optional(bool, true)<br/>    additional_scrape_configs = optional(any, []) # allows to specify additional scrape configs to be added to the prometheus helm chart<br/>    kubelet_metrics = optional(list(string), ["container_cpu_.*", "container_memory_.*", "kube_pod_container_status_.*",<br/>      "kube_pod_container_resource_.*", "container_network_.*", "kube_pod_resource_limit",<br/>      "kube_pod_resource_request", "pod_cpu_usage_seconds_total", "pod_memory_usage_bytes",<br/>      "kubelet_volume_stats.*", "volume_operation_total_seconds.*", "container_fs_.*"]<br/>    ) # allows to specify kubelet metrics to scrape. By default, we scrape the default ones.<br/>    additional_args = optional(list(object({<br/>      name  = string<br/>      value = string<br/>      })), [<br/>      {<br/>        name  = "query.max-concurrency"<br/>        value = "64"<br/>      },<br/>      {<br/>        name  = "query.timeout"<br/>        value = "2m"<br/>      },<br/>      {<br/>        name  = "query.max-samples"<br/>        value = "75000000"<br/>      }<br/>    ])<br/>    extra_configs = optional(any, {}) # allows to pass extra/custom configs to prometheus helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/prometheus-community/prometheus?modal=values<br/>  })</pre> | `{}` | no |
| <a name="input_tempo"></a> [tempo](#input\_tempo) | confgis for tempo deployment | <pre>object({<br/>    enabled                 = optional(bool, false)<br/>    namespace               = optional(string, null) # the namespace fallbacks to var.namespace if not specified<br/>    create_namespace        = optional(bool, true)   # whether create namespace if not exist<br/>    chart_version           = optional(string, "1.23.3")<br/>    bucket_name             = optional(string, "")<br/>    restrict_public_buckets = optional(bool, true)<br/>    block_public_acls       = optional(bool, true)<br/>    block_public_policy     = optional(bool, true)<br/>    ignore_public_acls      = optional(bool, true)<br/>    enable_service_monitor  = optional(bool, true)<br/>    storage = optional(object({<br/>      backend               = optional(string, "s3")<br/>      backend_configuration = optional(map(any), {})<br/>    }), {})<br/>    service_account = optional(object({<br/>      name        = optional(string, "tempo")<br/>      enable      = optional(bool, true)<br/>      annotations = optional(map(string), {})<br/>    }), {})<br/>    metrics_generator = optional(object({<br/>      enabled    = optional(bool, true)<br/>      remote_url = optional(string, "http://prometheus-kube-prometheus-prometheus.monitoring.svc.cluster.local:9090/api/v1/write")<br/>    }))<br/><br/>    persistence = optional(object({<br/>      enabled       = optional(bool, true)<br/>      size          = optional(string, "20Gi")<br/>      storage_class = optional(string, "gp2") # TODO: consider switching to gp3 or ever better leave empty to use default storage class<br/>    }), {})<br/>    extra_configs = optional(any, {}) # allows to pass extra/custom configs to tempo helm chart, this configs will deep-merged with all generated internal configs and can override the default set ones. All available options can be found in for the specified chart version here: https://artifacthub.io/packages/helm/grafana/tempo?modal=values<br/>  })</pre> | `{}` | no |
| <a name="input_victoria_metrics"></a> [victoria\_metrics](#input\_victoria\_metrics) | Values for the VictoriaMetrics cluster, Operator, and selected VMAgent collector. | <pre>object({<br/>    enabled          = optional(bool, false)<br/>    namespace        = optional(string, null) # the namespace fallbacks to var.namespace if not specified<br/>    create_namespace = optional(bool, true)   # whether create namespace if not exist<br/>    chart_version    = optional(string, "0.31.0")<br/>    release_name     = optional(string, "victoria-metrics")<br/>    retention_period = optional(string, "30d")<br/>    vmstorage = optional(object({<br/>      replica_count = optional(number, 3)<br/>      storage_class = optional(string, "")<br/>      storage_size  = optional(string, "100Gi")<br/>      access_modes  = optional(list(string), ["ReadWriteOnce"])<br/>    }), {})<br/>    vminsert = optional(object({<br/>      replica_count = optional(number, 2)<br/>    }), {})<br/>    vmselect = optional(object({<br/>      replica_count = optional(number, 2)<br/>    }), {})<br/>    operator = optional(object({<br/>      enabled       = optional(bool, false)<br/>      chart_version = optional(string, "0.67.2")<br/>      release_name  = optional(string, "victoria-metrics-operator")<br/>      extra_configs = optional(any, {})<br/>    }), {})<br/>    agent = optional(object({<br/>      name                 = optional(string, "victoria-metrics-agent")<br/>      replica_count        = optional(number, 1)<br/>      extra_scrape_configs = optional(any, [])<br/>      extra_configs        = optional(any, {})<br/>    }), {})<br/>    extra_configs = optional(any, {})<br/>  })</pre> | `{}` | no |

## Outputs

No outputs.
<!-- END OF PRE-COMMIT-TERRAFORM DOCS HOOK -->

## Optional metrics-service availability controls

See `examples/metrics-ha` for the independent release configuration. Use `kube_state_metrics.configs` for replicas, resources, affinity and the disruption budget. `extra_configs` overrides matching keys from `configs`. The on-premises module still manages its release identity and scrape integration through the component settings.

The default and example use one kube-state-metrics replica. When Prometheus or VictoriaMetrics scrapes each of two full replicas, both export the same Kubernetes objects with separate `instance` labels. Dashboards and alerts that sum across those labels can show double the deployment replicas, pod phase counts and container restart rates. Keep one replica until the scrape or query configuration produces a single logical dataset.
Local checks use `terraform init -backend=false`, `terraform validate`, and `terraform test -filter=tests/metrics_ha.tftest.hcl`. Run the forwarding check with `uv run --with "python-hcl2==7.3.1" python tests/check_metrics_ha_wiring.py`.

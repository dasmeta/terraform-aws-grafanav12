# Implementation Plan: Adopt storage failover

## Summary and technical context
Existing AWS wrapper pins onpremise2.0.3. Shared fix is released in2.0.7. Upgrade only module.this to2.0.7; leave the independent dashboard pin unchanged to minimize unrelated adoption. Consumer production explicitly overrides query RF1; remove its RF1, denyPartialResponse and skipSlowReplicas values so shared defaults govern, retain dedup30s, lifecycle/drain and ingestion settings.

## Governance and pre-change assessment
Required Spec Kit specify -> plan -> tasks -> implement is executed in both affected repositories. Existing wrapper is preserved; no new module/provider selection, interface widening, new required inputs, provider floor changes, direct resources, capacity or repository restructuring. Local constitution is an unconfigured template; shared constitution infra-execution/module-developer/change-reviewer guidance applies. Standards gaps outside the dependency change are pre-existing and out of scope. Module-change evidence remains available locally; avoid unnecessary generated docs/tests.
CloudBrowser tools are unavailable; repository/release facts are evidence, no CB facts assumed. Repositories are isolated from unrelated user changes.

## Project structure and proposed changes
Wrapper main.tf: upgrade only module.this from2.0.3 to2.0.7; update existing README dependency reference and link rollout limitations. Consumer only1-environments/prod/grafana.yaml: dependency and query overrides. Do not directly edit generated _terraform. Preserve two500Gi gp2 storage PVCs and90d retention.

## Dependency/release strategy
No new AWS wrapper release exists yet. Prepare wrapper PR first. Consumer draft may resolve an immutable published wrapper commit for review validation; BEFORE consumer merge/deployment replace that temporary source with the actually published registry version after wrapper merge/release. Never invent a future version. No production mutation authorized.

Compatibility review: no upstream input type/default or provider-constraint changes in2.0.3..2.0.7. Application dashboards inside module.this inherit the DS-12693 HPA replica-query deduplication corrections; disclose this separately from VM availability. The independent Karpenter dashboard retains2.0.3.

## Validation and rollout
Validate Terraform formatting, init backend-disabled, wrapper validate and existing mocked tests. Validate consumer YAML and compare all unrelated fields. Render actual pinned chart0.31.0 with effective module defaults plus consumer overrides. Run generated driver checks if credentials permit; distinguish committed generated baseline from new source. Review all shared2.0.3..2.0.7 changes for compatibility.
Before production: successful generated plan with no PVC replacement; qualify historical copies and acknowledge fail-open history limitation; inspect placement/capacity and current health; approve rollout window. VMSelect arguments and storage affinity change pod templates. Controller rollout is not governed by PDB. Observe one storage replica at a time with readiness and queries; no forced failure test here. Monitor incomplete replication, HTTP503, >1m telemetry gaps and inconsistent ratios24h then7days.
Rollback through reviewed prior values/version and normal generation/plan; never delete PVCs. RF1 rollback intentionally sacrifices single-node query availability for strict responses.

## Execution evidence
Backend-disabled init and terraform validate pass. Repository-wide pre-commit passes. Two focused actual child-module plans and chart0.31.0 renders pass; effective changes are only storage preferred affinity and query RF1->RF2, preserving PVCs/counts/retention/ingestion/drain/probes. Terraform1.9.8 broad-wrapper tests hit nonresponding deepmerge provider calls. Corrected EKS identity fixture and reran the full consumer-specific AWS wrapper plan on installed Terraform1.15.7: PASS, including rendering its actual Helm values. No Terraform1.9.8 suite success is claimed. Terraform Cloud plan cannot access the organization with current credentials. No generated new-configuration plan or production success is claimed.

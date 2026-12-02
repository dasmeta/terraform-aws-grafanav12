# Validation — 2026-12-02

## Passed

- `terraform init -backend=false` and `terraform validate` completed. Existing Grafana legacy-provisioning deprecation warnings remain.
- Scoped `terraform fmt -check`, `git diff --check` and all repository pre-commit hooks passed. Generated documentation was retained only for changed modules/examples; unrelated baseline table reformatting was excluded.
- 4 wrapper mock tests passed (omission, root null, heterogeneous HA values, fractional replica rejection).
- `uv run --with 'python-hcl2<8' python tests/check_metrics_ha_wiring.py` passed (1 structural forwarding checks).
- Exact chart compatibility was checked with kube-state-metrics 7.8.1: two replicas, minAvailable=1, no simultaneous maxUnavailable, native PDB selector matching the Deployment and required host anti-affinity rendered correctly. Existing exporter executable arguments were retained. These were local Helm renders using captured values, not a cloud plan.
- Independent review found no Required change; its recommended forwarding coverage gap was addressed by the HCL regression checks. New files and public metadata were scanned for private identifiers and credentials.

## Reproduction and limits

The wrapper suite overrides module.this to avoid planning hundreds of unrelated panels. It validates normalization/validation only, not a deployed onpremise integration. The separate HCL check verifies that module.this.kube_state_metrics.extra_configs actually receives the normalized overlay.

Run `terraform test -filter=tests/metrics_ha.tftest.hcl` after initialization with a mock-capable Terraform release. Native checks ran with Terraform 1.15.7. No apply, cloud write, module release, production failover, eviction or live scrape-count comparison was performed.

Chart renders and mock tests do not establish end-to-end availability. Consumers must verify one logical dataset when using full exporter replicas, sufficient eligible hosts, per-replica sizing, PDB behavior and metrics API/consumer freshness before rollout. Released versions and a reviewed consumer plan are required for adoption.

Supporting draft PR published as Adeline: https://github.com/dasmeta/terraform-aws-grafanav12/pull/90 . No merge, tag or deployment was performed.

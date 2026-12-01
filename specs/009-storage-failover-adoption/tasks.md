# Tasks: Storage failover adoption

## Setup
- [x] T001 Verify current release/pins, clean isolated source and spec in spec.md.
- [x] T002 Resolve merge precedence, scope, compatibility and release strategy in plan.md.
## US1 — available monitoring
- [x] T003 [US1] Upgrade only wrapper module.this main.tf pin to published2.0.7; preserve interface and dashboard-only pin.
- [x] T004 [US1] Validate wrapper fmt/init/validate/existing mocked tests; inspect compatibility diff and README.
- [x] T005 [US1] Publish wrapper PR after metadata/source review, retaining real dependency evidence.
- [x] T006 [US1] Prepare consumer production YAML against its current actual registry release for draft review; remove RF1 and retain required old-version query flags, retain dedup30s and all other settings.
- [x] T007 [US1] Validate YAML and effective chart0.31.0 output; semantic comparison must preserve volumes/counts/retention/alerts/Spot eligibility.
## US2 — reviewable delivery
- [x] T008 [US2] Attempt scoped driver validation/plan; record generation and credential limitations in validation.md.
- [ ] T009 [US2] Publish consumer draft PR with wrapper-release blocker, completeness decision, rollout/rollback and validation evidence; update DS-14679.
- [ ] T010 [US2] After separately approved wrapper merge/release, upgrade to the actual new registry version and remove redundant query flags and regenerate/plan before promotion. This remains a release dependency, not permission to merge/release/apply.

## Dependencies and strategy
T001->T002->T003->T004->T005->T006->T007->T008->T009. T010 depends on an external approved merge/release. Independent read-only compatibility research may run alongside implementation; no parallel shared-file edits. Minimum deliverable is two reviewable dependent PRs; no live rollout.

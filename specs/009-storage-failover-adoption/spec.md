# Feature Specification: Adopt replicated storage failover

**Date**: 2026-12-01
**Status**: Ready for implementation
**Input**: DS-14679; adopt the merged shared fix without moving storage off Spot.

## User Scenarios & Testing
### User Story 1 — Keep monitoring available (P1)
As the monitoring operator, I want either of two storage replicas to serve queries during the other replica's outage.
**Independent test**: Resolve the real released dependency, render effective settings, and verify two-copy reads/writes, merged available histories, partial-response errors and separate-host preference.
**Acceptance**: Either survivor can serve fully replicated samples; no new storage capacity or PVC replacement is introduced.
### User Story 2 — Preserve honest recovery limits (P2)
As the monitoring operator, I need reviewable rollout and rollback evidence before production changes.
**Independent test**: Confirm the PR distinguishes configuration/render checks from live failover, and documents missing historical copies.
**Acceptance**: No automatic backfill or complete-history guarantee; forced simultaneous loss remains an error; no deployment is performed by preparation.

## Requirements
- FR-001: Adopt the real released shared module v2.0.7 through the existing AWS wrapper.
- FR-002: Consumer must remove conflicting strict-query RF1 settings while preserving its 30-second deduplication window and lifecycle settings.
- FR-003: Preserve two storage replicas, storage class, size, retention, volume identities and Spot eligibility.
- FR-004: Keep caller overrides authoritative; do not widen inputs or alter providers.
- FR-005: Prepare PRs with release dependencies, rollout/rollback and validation limitations. No production apply, destructive test, merge or release is authorized.
- FR-006: Consumer deployment must use an actually published wrapper release, not an invented future version.

## Edge Cases and Assumptions
History written during an outage may have only one copy. Alternating outages can return incomplete history with HTTP200; qualifying existing history and an explicit completeness decision are rollout gates. A PDB does not control StatefulSet rolling updates or forced Spot loss. Preferred host separation is best effort.

## Success Criteria
- Review shows no volume, capacity, retention, alert or replica-count changes.
- Configuration and pinned-chart checks verify the desired query policy and placement.
- Real dependency releases and all unrun production checks are identified before merge/deployment.

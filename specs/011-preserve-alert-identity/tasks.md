# Tasks: 011-preserve-alert-identity

- [x] T001 Establish Spec Kit and dependency adoption boundary in specs/011-preserve-alert-identity/
- [x] T002 [US1] Forward optional uid/is_paused in variables.tf and document generic usage
- [x] T003 [US1] Verify typed propagation with focused test and validate; leave pins unchanged until fixed release
- [x] T004 Review and publish source preparation with explicit dependency release checklist

## Dependencies
Setup precedes implementation. Verification precedes publication. Source changes and backup procedures can be reviewed independently; no production command is part of preparation.

## Implementation strategy
Implement preservation first, then recovery preparation and review. Tests use isolated mocks; production/recovery acceptance gates remain in the runbook, not checked off as executed work.

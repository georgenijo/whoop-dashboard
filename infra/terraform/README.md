# Retired Oracle infrastructure

These Terraform and cloud-init files describe the former `whoop-vm` Oracle
deployment. They are retained only as migration and audit history.

Do not run `terraform apply` to provision or update production. Current
production runs on Fleet node `opti` behind Cloudflare Tunnel; see
[`docs/operations/environment-and-deploy.md`](../../docs/operations/environment-and-deploy.md).

The VM was not terminated after the 2026-08-10 migration. It is still running
as Fleet node `oracle` and hosts unrelated services (the Margin lesson server
and a T3 Code worker), so **do not `terraform destroy` from this directory**
either. Whoop Dashboard no longer uses it; see the legacy section of the
runbook for its current state.

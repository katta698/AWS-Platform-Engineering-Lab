# Lab 02 hub — agent space

Lab 01's agent space was destroyed by a `terraform destroy --yes` and its state
file is gone, so Phase 2 has nothing to investigate with. This directory
recreates only the hub side.

It is a narrowed copy of lab 01's `terraform/environments/dev/hub`, carrying
`agentspace.tf`, `iam.tf`, `associations.tf`, `providers.tf` and `variables.tf`.
Three files are deliberately absent:

- `skills.tf` — reads `../../skills/*.md`, which were never committed. The
  config cannot even be evaluated with it present, and custom FinOps agents are
  irrelevant to an EBS investigation.
- `transaction_search.tf` — enables X-Ray Transaction Search, which bills per
  GB of spans ingested. There is no instrumented application in this lab.
- `eventbridge.tf` — the investigation-completed Lambda and DLQ belong to lab
  01's reporting path.

The spoke roles `DevOpsAgent-Spoke-ReadOnly` and
`DevOpsAgent-ElevatedAction-Spoke` survived lab 01's teardown, and their trust
policies are scoped to `arn:aws:aidevops:us-east-1:<hub>:agentspace/*`. The
wildcard means a newly created space is trusted with no spoke-side change.

    terraform init
    terraform plan -out=obs02-hub.tfplan
    terraform apply obs02-hub.tfplan

Plan is 13 resources: five IAM roles/policies, their attachments, the agent
space, and two associations. None carries a standing charge — the agent meters
only while it is investigating, at $30/agent-hour.

`workload_account_ids` holds the sandbox alone. Lab 01 measured a wide-scope
investigation at 11m05s ($5.54) against 4m46s ($2.38) for a narrow one on the
same workload, so scope is the main cost control.

# Cost guardrail

A deny-list SCP attached to the organization root, so it is inherited by every
member account and OU that exists now or is created later. Member accounts
cannot detach it; only the management account can.

    Policy   CostGuardrail-DenyExpensive  (p-yd6z0ky3)
    Target   r-yc12  (organization root)
    Source   governance/scp-cost-guardrail.json

## What exists, and whether it blocks or only alerts

| Control | Blocks spend? | What it actually does |
|---|---|---|
| Budget `account-monthly-cost`, $30/mo | **No — alerts only** | Emails at 50/80/100% actual and 100% forecast. Nothing is prevented; it is a smoke alarm, not a sprinkler |
| Cost anomaly monitor | **No — alerts only** | Detects unusual spend after it has happened |
| Service quotas | **Yes, but on count** | 64 standard on-demand vCPUs, 40 RDS instances. Caps how many, never how expensive. 64 vCPUs of m5 is about $3/hour |
| GPU (P-instance) quota = 0 | **Yes, by accident** | The only real price ceiling that existed before this policy |
| `CostGuardrail-DenyExpensive` | **Yes** | Explicit deny, evaluated before the request runs |

## What the policy refuses

1. **Long-term spend commitments.** Reserved instance and reserved node
   purchases across EC2, RDS, ElastiCache, Redshift, OpenSearch and DynamoDB;
   Savings Plans; `shield:CreateSubscription`; Route 53 domain registration,
   transfer and renewal. One `shield:CreateSubscription` call commits $3,000 a
   month for a year — $36,000 — and auto-renews.
2. **Services with a high floor that this lab has never used.** Braket,
   Managed Blockchain, Outposts, Ground Station, Snow family, Direct Connect,
   and EC2 dedicated hosts.
3. **Sizes above a small allow-list.** EC2 limited to t2/t3/t3a/t4g at nano
   through large; RDS to db.t2/t3/t4g at micro through medium; ElastiCache to
   cache.t3/t4g at micro through medium; RDS storage to 100 GB.

The allow-lists were set from what 28 weeks of labs actually used: nothing
above `t3.medium`, `db.t4g.micro` or `dax.t3.small`. They are deliberately
tighter than the quota.

**Not denied, on purpose:** ACM Private CA ($400/month), SageMaker and
Bedrock. Weeks 47, 43 and 42 need them. A guardrail that blocks planned work
gets switched off.

## Proof

Run from the sandbox member account, 2026-11-22:

| Attempt | Result |
|---|---|
| `ec2:RunInstances` m5.24xlarge | `UnauthorizedOperation` — *explicit deny in a service control policy: p-yd6z0ky3* |
| `ec2:RunInstances` t3.micro | `DryRunOperation` — would have succeeded |
| `rds:CreateDBInstance` db.r6g.large | `AccessDenied` — explicit deny |
| `rds:CreateDBInstance` db.t4g.micro | `DBSubnetGroupNotFoundFault` — authorised, failed later on a deliberately fake subnet group |
| `savingsplans:CreateSavingsPlan` | `AccessDeniedException` |
| `ec2:AllocateHosts` | `UnauthorizedOperation` |
| `braket:SearchDevices` | `AccessDeniedException` |
| `ec2:CreateVolume` 200 GiB gp3 | `UnauthorizedOperation` |
| `ec2:CreateVolume` io2, 20,000 IOPS | `UnauthorizedOperation` |
| `ec2:CreateVolume` io1 | `UnauthorizedOperation` |
| `redshift-serverless:CreateReservation` 8 RPU | `AccessDeniedException` — *explicit deny in a service control policy: p-yd6z0ky3* (added 2026-12-17) |

The Redshift reservation attempt used a deliberately invalid offering ID, so
an allow would have failed validation rather than buying a one-year RPU
commitment. Authorization is evaluated before request validation, which is
what makes that test safe to run at all: `AccessDeniedException` proves the
deny, and the alternative outcome purchases nothing.

**An SCP cannot cap Redshift Serverless capacity.** The service defines only
tag and resource-identifier condition keys -- `namespaceId`, `workgroupId`,
`snapshotId` and similar. There is no RPU or base-capacity key, so a statement
written to deny a large workgroup would attach without error and never fire.
The ceiling has to be a Max RPU-hours usage limit on the workgroup itself.
| `ec2:CreateVolume` 8 GiB gp3 | Allowed — the lab size still works |
| `ec2:ModifyVolume` 8 GiB &rarr; 200 GiB | `UnauthorizedOperation` |
| `ec2:CreateVolume` io2a, Adaptive | `UnauthorizedOperation` |
| `ec2:CreateVolume` gp3a, Adaptive | Allowed — the cheap adaptive type still works |

### The size cap did not hold until it was tested

`ec2:VolumeSize` is evaluated on `CreateVolume` but **not** on
`ec2:ModifyVolume`. The first version of the EBS rules denied oversized
creation and left resizing conditional on the same key, so an 8 GiB volume
could be created and then grown to any size, which the proof above caught on
its first run. `ModifyVolume` is now denied outright: nothing in these
accounts needs to grow a volume in place, and a conditional deny on a key the
action ignores is not a control. No AWS documentation states which actions
evaluate the key; only the attempt does.

### A type allow-list goes stale on its own

AWS introduced Adaptive Volumes in November 2026, adding `gp3a` and `io2a`
alongside `gp3` and `io2`. The first version of these rules named `io1` and
`io2`, so `io2a` — the same provisioned IOPS pricing under a new name — was
not denied at all. Any rule that names resource types by hand needs re-reading
whenever the service ships a new one, and nothing warns you that it has.

`shield:CreateSubscription` was **not** tested live. If the deny had failed,
the call itself would have committed $36,000. It sits in the same statement as
`savingsplans:CreateSavingsPlan`, which was tested and denied.

### Why the lab budgets are $5, not $20

A budget only alerts, so its threshold should be set from what the account
actually spends, not copied from another account. The sandbox spent $0.00,
$0.00 and $0.15 in September, October and November; the DR account will spend
less. At $20 the first alert lands at $10, so a forgotten `t3.micro` takes
over a month to trip it and a forgotten 8 GiB volume never does. At $5 the
first alert lands at $2.50 and a forgotten micro instance trips it in about
ten days, while the waste is still pennies.

The management account keeps a higher limit because it genuinely spends
$16-23 a month.

## What this does NOT protect against

**The management account is not covered, and that is where the labs run.**
AWS: *"SCPs don't affect users or roles in the management account"*, and
*"You can't use SCPs to restrict ... any action performed by the management
account"*. Demonstrated: the same `m5.24xlarge` request denied in the sandbox
returns *"Request would have succeeded"* from the management account. **Until
lab work moves to a member account, this policy protects nothing you are
actually using.** That move is the single highest-value change here.

Everything below applies even after that move.

- **Many cheap things.** A unit-price cap says nothing about quantity. The
  quota allows 64 vCPUs, which is 32 t3.micro instances at once — permitted by
  this policy and about $0.33/hour.
- **Anything left running.** This denies creation, never duration. A
  `t4g.micro` forgotten for a month is about $6; a NAT gateway is about $32; an
  ElastiCache Serverless cache sitting idle bills a 100 MB floor forever. Week
  26 proved the failure mode: a DAX cluster that a broken teardown check
  reported as gone while it billed by the hour.
- **Consumption-priced services, which have no size to cap.** Lambda,
  DynamoDB on-demand, S3, CloudWatch, data transfer, Bedrock tokens, Redshift
  Serverless RPUs. Week 27's bill was dominated by a storage floor no
  instance-size rule would have caught.
- **Data transfer**, including cross-region replication, which week 28 paid
  for.
- **Service-linked roles.** SCPs do not restrict them.
- **Anything not on the deny list.** This is a deny-list, so a new expensive
  service is allowed until someone adds it.
- **The management account removing the policy.** By design — somebody has to
  be able to. It cannot be removed from inside a member account.

## Prices before deploying

`scripts/price.py` reads the Price List API for on-demand rates only, and
refuses any row priced per `Quantity`. The same product returns both an
on-demand rate and reservation upfront fees; walking every term and taking the
first number reports `db.r6g.large` as $2,142.00 instead of $0.2250 per hour,
a factor of 9,520.

    python scripts/price.py --self-test
    python scripts/price.py AmazonRDS instanceType=db.t4g.micro \
        databaseEngine=PostgreSQL deploymentOption=Single-AZ regionCode=us-east-1

## Where each week deploys

**Every week deploys into the sandbox member account** (decided 2026-11-26).
The management account cannot be covered by an SCP, so a lab running there has
no ceiling at all.

Use the management account only where the service genuinely requires the payer
or organization management account, and say so in that week's briefing:

| Needs the management account | Why |
|---|---|
| Week 44, FinOps dashboard | Cost and usage data is payer-level |
| Week 46, SCPs at scale | The Organizations API only answers there |
| Week 49, CloudFormation StackSets | Service-managed StackSets need the org management account or a delegated admin |

The blog pipeline, the search indexer and the GitHub Actions deploy role stay
in the management account and remain outside any SCP.

## The DR target account, from week 31

A third member account, `ent-wkld-dr-target`, exists so the disaster recovery
week has somewhere to recover *to*: a different account in a different Region
from the workload. Its root address is an alias on the usual mailbox, so root
recovery and account closure stay possible, which matters because a snapshot
locked in compliance mode can only be escaped by closing the account.

| Piece | State |
|---|---|
| Account | Created and active |
| `OrganizationAccountAccessRole` | Assumable from the management account |
| Cost guardrail | Inherited from the root, verified by a refused 200 GiB volume |
| Budget `dr-monthly-cost` | $5/month, alerts at 50%, 100% and forecast 100% |
| Running resources | None |

An account cannot be deleted, only closed, and a closed account remains for
about 90 days before it disappears. Creating one is not a reversible step.

## Deploying in the sandbox from week 29

Lab work moves to the `ent-wkld-dev-sandbox` account (Workloads-OU
> Dev), which the guardrail above does cover. Prepared 2026-11-22:

| Piece | State |
|---|---|
| OIDC provider `app.terraform.io` | Created, client id `aws.workload.identity` |
| `hcp-terraform-role` | Created, same trust policy as the management account's, `AdministratorAccess` attached |
| Budget `sandbox-monthly-cost` | $5/month, alerts at 50%, 100% and forecast 100% |
| Default VPCs | Present in us-east-1 and us-west-2 |
| Running resources | None |

`AdministratorAccess` on that role is deliberate. The SCP caps it from above,
which is the whole model: full rights inside the account, a ceiling the account
cannot raise. The already-denied `OrganizationAccountAccessRole` is also
`AdministratorAccess`.

The sandbox is tighter than the management account by quota too: **16**
standard on-demand vCPUs against 64, and 0 GPU vCPUs.

### What changes in a week's build

1. Set the HCP workspace variable `TFC_AWS_RUN_ROLE_ARN` to the sandbox role
   rather than the management account's. `TFC_AWS_PROVIDER_AUTH` is unchanged.
2. Read cost filtered by `LINKED_ACCOUNT` = the sandbox, not by service. The
   payer's Cost Explorer sees both accounts, so the whole of the sandbox's
   spend is the lab's spend — no deciding which service lines belonged to it.
3. Expect denials to be real. A week needing something outside the allow-list
   must change `scp-cost-guardrail.json` deliberately, which is the point.

### Still true after the move

The management account keeps running the blog pipeline, the search indexer and
the GitHub Actions role, and remains outside any SCP. The guardrail protects
the lab work, not everything.

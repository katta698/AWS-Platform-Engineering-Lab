# Account departure guardrail — drafted, not attached

    Policy   AccountDeparture-DenyLeaveAndClose   (not created)
    Target   r-yc12  (organization root)  -- proposed
    Source   governance/scp-account-departure.json
    Status   DRAFT, awaiting review. Nothing has been created or attached.

## Why this exists

A member account can remove itself from the organization, or close itself,
with one API call and no involvement from the management account. Either one
takes the account out from under every inherited control at once — the cost
guardrail included — and out of consolidated billing.

AWS now ships this control by default, but only for organizations created in
the console after 10 July 2026:

> "Organizations turns on service control policies (SCPs) and attaches an SCP
> to the root that denies both the `organizations:LeaveOrganization` and
> `account:CloseAccount` actions for all member accounts."

and

> "These controls apply only to organizations created through the AWS
> Organizations console after July 10, 2026, and don't affect existing
> organizations."

This organization dates from 2022, so it never received it. The root
currently carries `FullAWSAccess` and `CostGuardrail-DenyExpensive`, and
neither action is denied anywhere in the tree.

## The policy

Taken verbatim from AWS's published example, not rewritten:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "DenyLeaveOrganizationAndCloseAccount",
            "Effect": "Deny",
            "Action": [
                "organizations:LeaveOrganization",
                "account:CloseAccount"
            ],
            "Resource": "*"
        }
    ]
}
```

## What it does and does not do

| | |
|---|---|
| Stops a member account leaving the organization | **Yes** |
| Stops a member account closing itself | **Yes** |
| Stops the management account closing a member account | **No** — SCPs never apply to the management account |
| Stops `organizations:CloseAccount` called from the management account | **No** — that is how an account is meant to be closed |
| Affects the management account in any way | **No** |

Teardown of a lab account is unaffected: closing a member account is done
from the management account, which this policy cannot restrict.

## Why it is a separate policy

The cost guardrail answers "how expensive can this get". This answers "can an
account walk out of the organization". Different questions, different reasons
to change, different review cadence — and the cost guardrail is already long
enough that adding an unrelated statement to it makes both harder to read.
SCP size limits also apply per policy, so splitting buys headroom.

## To attach it, after review

1. Create the policy from `scp-account-departure.json` and name it
   `AccountDeparture-DenyLeaveAndClose`.
2. Attach it to the organization root, `r-yc12`.
3. Verify it took effect by calling `organizations:LeaveOrganization` from a
   member account and confirming the explicit deny. An attached policy and an
   effective policy are different claims — test it, do not read it.

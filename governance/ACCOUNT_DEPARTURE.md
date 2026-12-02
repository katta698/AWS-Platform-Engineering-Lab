# Account departure guardrail

    Policy   AccountDeparture-DenyLeaveAndClose  (p-10d2h2o9)
    Target   r-yc12  (organization root)
    Source   governance/scp-account-departure.json
    Status   Attached 2026-12-02. Stored content read back and matches the file.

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

## How this one was verified, and what was not tested

The policy was created and attached to the root, then read back from AWS and
compared against this repository's copy: the stored content matches, so
nothing was truncated or silently altered on the way in.

**The end-to-end test was deliberately not run.** Step 3 of the original
draft said to call `organizations:LeaveOrganization` from a member account
and confirm the deny. That instruction was wrong to write down: if the policy
did *not* work, the call would succeed, and the sandbox account would leave
the organization — losing the cost guardrail, dropping out of consolidated
billing, and needing member-account root credentials to be invited back.
A verification whose failure mode is the disaster it is meant to prevent is
not a verification.

Both denied actions are destructive, so there is no safe end-to-end test of
this policy. What can be checked without risk, and was:

- the policy exists and its stored content matches the source file
- it is attached to `r-yc12`, the organization root, so every current and
  future account inherits it
- the root still carries `FullAWSAccess`, so nothing else was displaced

If this ever needs a real test, do it with a throwaway member account created
for the purpose, never with one holding work.

# AWS support case — org-scoped observability provisioning fails

> **Status: never filed.** This was written up for a support case that was
> not submitted, so no AWS engineer has reproduced or acknowledged either
> finding. Read it as "this did not work for me, and here is exactly what I
> ran" -- not as a confirmed AWS defect.

Organization `o-XXXXXXXXXX`, management account `<MGMT-ACCOUNT>`, `us-east-1`.
Prepared 2026-12-06.

## Summary

Three organization-scoped observability operations fail in this organization,
while every account-scoped equivalent succeeds immediately. All documented
prerequisites are in place and have been verified.

| Operation | Symptom |
|---|---|
| `cloudwatch:CreateProvisioningRolesForOrganization` (Omni space) | `AccessDenied` — *"Target account is not a member of the caller's organization"* |
| `observabilityadmin:CreateCentralizationRuleForOrganization` | `ValidationException` — *"Centralization is currently initializing"*, 24+ attempts over 14+ hours |
| `observabilityadmin:StartTelemetryEvaluationForOrganization` | HTTP 200, empty body, status remains `NOT_STARTED` indefinitely |

The account-scoped `StartTelemetryEvaluation` reached `RUNNING` on the first
call and returned a full resource inventory.

## The primary error is factually incorrect

CloudTrail, management account, `2026-12-06T22:54:41Z`:

```
eventSource : cloudwatch.amazonaws.com
eventName   : CreateProvisioningRolesForOrganization
errorCode   : AccessDenied
errorMessage: Target account is not a member of the caller's organization
requestParameters:
  domainId        : d-d526w5emx4yijnjafcge6t06r
  targetAccountId : <DEV-SANDBOX-ACCOUNT>
  spaceDataAccessRoleConfiguration.includePolicies:
      [MODEL_INFERENCE, DEVOPS_AGENT, AWS_INTEGRATION]
```

Account `<DEV-SANDBOX-ACCOUNT>` **is** a member of `o-XXXXXXXXXX`:

```
Id            Name                  Status  JoinedMethod  JoinedTimestamp
<DEV-SANDBOX-ACCOUNT>  ent-wkld-dev-sandbox  ACTIVE  CREATED       2026-05-20T11:46:10-05:00
```

## Verified prerequisites

| Check | Result |
|---|---|
| `organizations describe-organization` → `FeatureSet` | **ALL** |
| Target account status / join method | **ACTIVE / CREATED** |
| Trusted access `observabilityadmin.amazonaws.com` | **enabled** |
| Caller | the organization's **management account** |
| Omni domain `ent-wkld-obs` (`d-d526w5emx4yijnjafcge6t06r`) | **ACTIVE** |
| `ListDomainAccessGrantsForOrganization` | ADMIN grant present for the calling principal |
| SCPs attached to target account | `FullAWSAccess` only |
| SCPs attached to root | `DenyLeaveOrganizationAndCloseAccount`, `CostGuardrail-DenyExpensive` — neither references cloudwatch, iam, sts or observabilityadmin |
| `CloudWatchOmniDomainAccessRole` trust policy | `cloudwatch.amazonaws.com`, with `aws:SourceAccount` and `aws:SourceArn` conditions matching the domain |
| CloudTrail in the **target** account | **no** corresponding CloudWatch or STS event — the request never reaches it |

## Service-linked roles — two gaps found and corrected

Documentation states `AWSServiceRoleForObservabilityAdmin` is created
automatically in member accounts when trusted access is enabled. It was not.

| Account | `AWSServiceRoleForObservabilityAdmin` | `..._TelemetryEnablement` |
|---|---|---|
| `<MGMT-ACCOUNT>` management | present | present |
| `<DEV-SANDBOX-ACCOUNT>` dev sandbox | **was MISSING** | **was MISSING** |
| `<DR-TARGET-ACCOUNT>` DR target | present (2026-12-01) | **was MISSING** |

Both were created manually via `iam:CreateServiceLinkedRole` for
`observabilityadmin.amazonaws.com` and
`telemetry-enablement.observabilityadmin.amazonaws.com`.

**All three operations were retried afterwards and all three still fail
identically.** The missing roles were a real configuration gap but are not the
cause.

## Questions for AWS

1. Why does `CreateProvisioningRolesForOrganization` report the target account
   as a non-member when Organizations reports it ACTIVE and CREATED?
2. Is there an internal organization-membership cache in the CloudWatch
   control plane that can go stale, and can it be refreshed?
3. Why do `StartTelemetryEvaluationForOrganization` and
   `CreateCentralizationRuleForOrganization` fail silently/indefinitely in the
   same organization, while their account-scoped equivalents work?
4. Should the observability service-linked roles have been auto-created in
   member accounts on trusted-access enablement? If so, why were they absent?

## Reproduction

1. From the management account, create an Omni organization domain.
2. Create a space targeting member account `<DEV-SANDBOX-ACCOUNT>`.
3. Provisioning-role step fails with the error above. Retry is idempotent and
   always fails the same way.

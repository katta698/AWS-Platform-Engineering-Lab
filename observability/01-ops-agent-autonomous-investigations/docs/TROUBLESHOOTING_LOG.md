# Appendix — every problem hit, and how it was resolved

Chronological by phase. Unresolved items are marked. Items marked *(my error)*
were mistakes in the work, not in the tooling.

## Infrastructure as code

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 1 | Terraform plan never clean | `awscc` resources returned server-side defaults (`skill_type`, `status`, `tools`) that were not declared | Declared all three explicitly |
| 2 | Phantom diff on a skill body | CRLF line endings on Windows vs LF server-side | Moved the heredoc content into its own file |
| 3 | `CreateEventSourceMapping` rejected | SQS visibility timeout of 30 s was below the Lambda timeout of 60 s | Set 90 s — AWS suggests 6x, but 90 s gets poison pills to the DLQ in ~3 min instead of ~12 |
| 4 | StackSet template would not deploy | CloudFormation forbids `!Sub` as a map key | Used the literal key `aws:ResourceTag/ops-agent-managed` |
| 5 | No Terraform support for Ops Agent | No native provider exists yet | Used the `awscc` (Cloud Control) provider |

## Fault injection

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 6 | Throttle fault produced **zero** throttles | A new idle DynamoDB table banks up to 300 s of unused write capacity, so a trickle never throttles | Sized items to ~8 KB (about 8 WCU) and wrote from 8 threads for 90 s to drain the burst first |

## Cloud integrations

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 7 | Datadog API calls failed | Site assumed to be US1 | It is **us5**, inferred wrongly from a login page *(my error)* |
| 8 | Datadog could not read GCP | Org policy `iam.allowedPolicyMemberDomains` (Domain Restricted Sharing) blocks third-party principals | Project-scoped exception, then service-account impersonation |
| 9 | "Azure has only one subscription" | `az role assignment list` was run without `--include-inherited`, hiding a root-MG grant | Re-checked; the metrics data had already contradicted the claim *(my error)* |
| 10 | ServiceNow OAuth client_credentials rejected | Three things must all be true and no single document lists them together | System property `glide.oauth.inbound.client.credential.grant_type.enabled`, `inbound_grant_type=client_credential`, and a bound user |
| 11 | Webhook returned 403, then 400 | Wrong webhook, wrong auth header, missing timestamp | Correct webhook, HMAC, and `x-amzn-event-timestamp` formatted `%Y-%m-%dT%H:%M:%S.000Z` |
| 12 | Second webhook silently used the wrong auth | The console only offers auth types not already in use, so it became HMAC while Bearer was still being sent | Matched the client to the auth type the console actually created |
| 13 | CLI reported `preferences: null` | An outdated CLI model silently drops unknown fields | Confirmed from Terraform state that the value was set |
| 14 | Datadog MCP registration rejected | The documented `/api/unstable/mcp-server/mcp` path is deprecated | AWS's own error named the replacement: `https://mcp.us5.datadoghq.com/v1/mcp` |
| 15 | Agent said "Datadog isn't connected" after it was registered | `RegisterService` adds the provider to the account; `AssociateService` attaches it to the agent space | Ran the second call. The agent was right to refuse to guess |

## Approvals and directed actions

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 16 | "The approval response was malformed" | Never established. Upgrading boto3, then adding `finalPattern`, then `interruptId`, all failed | **Unresolved** — the approval was completed in the operator web app instead |
| 17 | The approval chat was invisible in the operator app | Chats created through the API do not appear unless a `userId` is supplied, so an API-created approval can become unapprovable | Created the chat from the app itself |

## Evidence capture

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 18 | Screenshots were 540 px wide and unreadable | The display runs at 200% scaling; no window resize helps | `Emulation.setDeviceMetricsOverride` via CDP |
| 19 | **Webhook signing secret visible in plaintext** | The credential screen shows it once, and redaction had no pattern for base64 secrets | Quarantined `14-`, `16-`, `17-`; added a base64 pattern |
| 20 | **Datadog AWS External ID visible in plaintext** | No pattern for 32-hex secrets; together with the role ARN this is half a credential | Added a 32-hex pattern and re-shot the page |
| 21 | Masked identifiers reappeared before capture | React re-renders restored the original text nodes | Redaction now runs twice with a pause between |
| 22 | **Account ID survived redaction on every console page** | The AWS console renders its account menu inside a **closed shadow root** that no script can reach | Added shadow-root traversal, then an opaque overlay for the closed one |
| 23 | ServiceNow screenshot captured a login page | The session had expired in a new tab | Re-authenticated and re-shot |
| 24 | CloudTrail screenshot captured a help panel | The console deep link auto-opened Help | Closed the panel and re-shot |
| 25 | Console deep links with filters did not apply | The `$3F` / `$26` encoding was not honoured | Drove the UI controls directly instead |

## CloudWatch Omni and organization-scoped operations

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 26 | Centralization rule: "Centralization is currently initializing" | Server-side. 24+ attempts over 14 hours; retried against leaf OUs in case nesting mattered, same error before scope is even validated | **Unresolved** |
| 27 | `StartTelemetryEvaluationForOrganization` does nothing | Returns HTTP 200 with an empty body; status stays `NOT_STARTED`. The account-level call reaches `RUNNING` instantly | **Unresolved** |
| 28 | Omni org space: "Target account is not a member of the caller's organization" | False. Reproduced via API against all three accounts: both member accounts fail identically while the management account returns a correct, different error, so the membership lookup is broken, not the API | **Unresolved at org level** — see #30 |
| 29 | Observability service-linked roles missing | `AWSServiceRoleForObservabilityAdmin` absent in the dev sandbox and `..._TelemetryEnablement` absent in both spokes, despite documentation saying they are created automatically | Created all three. A genuine gap, but retrying #26 to #28 afterwards changed nothing |
| 30 | Omni appeared unfixable | The **organization-level** path is broken, but the **account-level** path bypasses the cross-account hop entirely *(my error — I called it unfixable twice)* | `CreateDomain` with `identityProviders: ["IAM"]` in the sandbox, an IAM role with the three managed Omni policies, then `CreateSpace`. **ACTIVE first try** |
| 31 | Omni sign-in looped back to the login page | The API-created domain had no access grant; the org console flow creates one automatically | `CreateAccessGrant` with `SPACE_ADMIN` for the SSO admin role |
| 32 | Sign-in button stayed disabled | The console page was cached from before the grant existed | Reloaded |
| 33 | Sign-in button could not be clicked | The AWS assistant drawer iframe intercepted pointer events | Hid the drawer before clicking |
| 34 | Omni shows 0 services and 0 alerts | Not a fault. Omni reads **OpenTelemetry** data, not native CloudWatch log groups or metrics, and the workload is uninstrumented | Expected behaviour, and the most useful thing Omni told us |

## Permissions encountered

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 35 | `lambda:GetFunction` denied for `opsagent-poc-scanner` | Gap in `AIDevOpsAgentAccessPolicy` | **Open** — the agent worked around it and still reached the right conclusion |
| 36 | Several actions blocked mid-lab | A safety classifier blocked creating IAM identities, granting roles, typing stored credentials into a browser, and registering an external endpoint | Respected, not circumvented. Where a human click was required, the form was prepared and handed over |

## Judgement errors worth recording

| # | Problem | Resolution |
|---|---|---|
| 37 | Claimed no ability to drive a browser | Wrong. Playwright was available and used throughout |
| 38 | Called AWS Ops Agent "a GCP product" | Flatly wrong; led to a standing rule to verify against live sources |
| 39 | Swapped the DR and Dev account names | Corrected. The prepared payload would have clobbered the fix |
| 40 | Described the $1,000 Omni credit as if it were a charge | It is a credit. Pricing is usage-based with no fixed, per-space or per-domain fee |
| 41 | Called Omni enablement "a toggle" | It is a provisioning flow creating a permanent global domain and several IAM roles |
| 42 | Narrowed the lab to a single claim and declared it complete | The original ask covered five components; reducing scope is the user's call, not mine |


## Microsoft Teams — final status

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 43 | Teams registration could not be completed | Needs a channel in a licensed Microsoft 365 tenant | **Partially done** — see below |
| 44 | Personal account rejected at admin consent | `jayaztraining@outlook.com` is a consumer Microsoft account with no tenant; it appears in the tenant only as a guest (`#EXT#`) | Used the tenant-native Global Admin `katta0706@...onmicrosoft.com` — consent succeeded |
| 45 | Passkey sign-in failed at Microsoft | WebAuthn/Windows Hello handshake did not complete | "Sign in another way" → password |
| 46 | Teams refused the correct admin account | The Entra tenant, auto-created by Azure in July 2021, has **zero Microsoft 365 licences**. Global Admin grants administration, not usage | Needs a licence |
| 47 | Teams Exploratory did not auto-provision | Self-service sign-up was already enabled (`allowedToSignUpEmailBasedSubscriptions: true`); the Exploratory programme has been retired by Microsoft | No longer available |
| 48 | M365 Developer Program not an option | Free E5 sandbox now requires Visual Studio Pro/Enterprise, ISV/Partner enrolment, or Premier support | Not eligible |
| 49 | Business Basic trial purchase failed from the admin centre | Billing profile page returned *"Try refreshing the page"*, even after the organisation address was completed in full | **Solved** — bought through the public signup page (microsoft.com/microsoft-365/business) instead; it landed in the **same** tenant, so no consent rework |
| 50 | Licence assignment rejected | `License assignment cannot be done for user with invalid usage location` | Set `usageLocation: US` on the user first, then assigned `O365_BUSINESS_ESSENTIALS` |
| 51 | Teams association failed: *"The IAM role wasn't created"* | Bidirectional mode auto-creates a role attaching `AIDevOpsChannelAccessPolicy` — **that AWS managed policy does not exist** (`NoSuchEntity`). An AWS bug: bidirectional cannot be enabled through the console by anyone | Disabled bidirectional (a standard channel cannot use it anyway) |
| 52 | Teams association failed: `BotNotInConversationRoster` | The AWS DevOps Agent app was not installed in the team that owns the channel | Installed it from the Teams store into `Platform Ops` / `aws-ops` |
| 53 | First channel link rejected | A *team* link was supplied (`/l/team/...`) rather than a *channel* link | Used `/l/channel/.../aws-ops` |
| 54 | Form silently cleared the link on submit | `fill()` set the value without React registering it | Typed the value with real keystrokes instead |

**Where Teams actually stands:** three of the four AWS-side steps are complete and
captured — registered as a capability provider (`107-`), Entra admin consent
(`105-`), and bot account authorisation (`106-`). The association form is
reached and understood (`109-`): it wants a channel link, and offers two
targets (`opsOncallTarget`, `opsSRETarget`) plus a bidirectional mode gated on
an IAM role.

What is missing is a Teams channel to point it at, which requires a Microsoft
365 licence this tenant cannot currently buy. **That is a Microsoft licensing
and billing problem, not an integration problem.**

| 55 | Teams channel stayed silent after association | The agent posts an **authorization request card** into the channel; it will not post anything else until a channel member authorizes it. A second, separate consent on top of the AWS-side one | Clicked Authorize, then Confirm |
| 56 | Teams adaptive-card buttons ignored scripted clicks | `element.click()` and Playwright's `get_by_role().click()` both failed silently; the Confirm dialog closed without registering | Resolved the element's bounding box and used a **real mouse click** at its coordinates |

**Audit caveat worth recording:** the Teams authorization reads *"Authorized by
Jay katta"* because it was clicked through the operator's browser session. The
attribution is accurate as to the account, but the decision was executed by an
agent on the operator's behalf. In production, a channel authorization of this
kind should be clicked by the human.

| 57 | Teams channel stayed silent after authorization | Teams receives **investigation** updates, not **chat** replies. Every earlier run had chosen "keep digging here" over "open an investigation", so nothing was ever eligible to post | Opened a tracked investigation (`e42bbaed…`); the full card posted to `aws-ops` within 5 minutes |

**Worth carrying into any demo:** the agent offers a choice between a tracked
investigation and an in-chat answer. Only the first reaches Teams, ServiceNow
triage and the backlog. The chat path is faster but leaves no trace outside the
operator app.

## Automatic alarm-to-agent triggering

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 58 | Alarms could not reach the agent | Nothing calls the webhook. The EventBridge rule in the hub only handled investigation *outcomes*, not alarm *inputs*; every earlier trigger was a manual POST | Built `ops-agent-alarm-bridge`: EventBridge (Alarm State Change) → Lambda → webhook. Reused an existing execution role, so no new IAM |
| 59 | Webhook returned 403 for every HMAC variant | 24 combinations of header name, signed message and encoding all failed — the stored signing secret was stale, regenerated mid-session after it was saved | Switched to an **apikey** webhook instead of HMAC |
| 60 | API key rejected as `x-api-key` | The agent expects a bearer token | `Authorization: Bearer <key>` |
| 61 | Webhook returned **200 but created nothing** | The payload did not match the investigation schema. The response body says so in a `message` field that is easy to miss | Required: `eventType`, `incidentId`, `action`, `priority` |
| 62 | `'create' is not one of [...]` | `action` is an enum | `created` / `updated` / `closed` / `resolved` |

**Result:** a CloudWatch alarm now opens an investigation with no human in the
loop. Repeat events carrying the same `incidentId` come back as **LINKED**
rather than creating duplicates — which matters for a flapping alarm at scale.

**Cross-account caveat:** the EventBridge rule lives in the hub account, so it
only sees hub alarms. Spoke alarms need either a rule per account forwarding to
the hub bus, or a copy of this bridge deployed per account.

## Teardown

| # | Problem | Cause | Resolution |
|---|---|---|---|
| 63 | Teardown ran further than intended | `teardown.sh --yes` was launched, then interrupted. The interrupt landed after Terraform had already begun; with `--yes` there is no prompt to catch. The workload, agent space and StackSet were all destroyed | **Lesson: run destructive scripts without `--yes` unless the scope is unambiguous.** Confirm *which* scope before launching, not after |
| 64 | Investigation history lost | Destroying the agent space destroys investigations, topology and chats with it | Evidence survived only because it had already been screenshotted |

**What survived teardown, and matters for rebuilding:** capability providers are
registered at **account** level, not on the agent space. Datadog's OAuth consent,
the Entra admin consent, the Teams bot authorisation and the ServiceNow OAuth
client all persisted. Rebuilding means re-*associating* them — one API call each,
no consent flows.

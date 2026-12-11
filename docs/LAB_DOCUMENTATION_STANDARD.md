# Cloud Engineering Lab — Documentation Standard

Issued by Jay, 2026-10-25. **Applies to all three series: AWS, Azure and GCP.**

This supersedes the previous ten-section weekly template for any lab published
from this date. Where the two disagree, this document wins.

**Primary principle: clarity over volume. Technical depth without unnecessary
complexity.**

---

## 1. Target audience

- The reader understands basic cloud computing but may not know the specific
  services used.
- Explain essential concepts without turning the lab into a theory article.
- **The reader should understand the purpose of the lab within the first minute.**

## 1b. Two artifacts, not one

Refined by Jay, 2026-10-25. **An engineering blog and a reproducible GitHub lab
guide are different documents with different jobs.** Do not merge them.

| | **Blog article** | **GitHub lab guide** |
|---|---|---|
| Teaches the problem | yes | no |
| Services and architecture explained | yes | referenced |
| Implementation | **summarised** | exact, step by step |
| Prerequisites | no | **exact** |
| Source files / Terraform | linked | **included** |
| Deployment commands | no | **exact, copyable** |
| Expected outputs | no | **yes** |
| Validation | **actual evidence, with screenshots** | the procedure to run |
| Security, cost, challenges, takeaways | yes | cost and cleanup detail |
| Cleanup | summarised with evidence | **exact commands + verification** |

Two further rules that follow from the split:

- **The blog is not a chronological deployment diary.** Document the final
  successful implementation first; discuss significant failures separately, in
  Troubleshooting.
- **Keep** real-world engineering findings, architectural trade-offs and
  verified measurements. **Remove** repetition and excessive screenshots.

**Review question for every article:** can a reader understand the architecture
within five minutes, and can an engineer reproduce the lab from the linked
GitHub guide? Apply the same structure across AWS, Azure and GCP while
preserving cloud-specific technical requirements.

### What this means for the section list below

The ten sections are the **combined** requirement across both artifacts. In
practice the blog carries Lab Overview, Cloud Services Used, Architecture and
Workflow, a summarised Implementation, Validation and Evidence, Security and
Cost, Troubleshooting, Cleanup, and Key Takeaways and References. **Prerequisites
and the step-by-step implementation live in the GitHub guide**, which the blog
links from its Lab Overview.

## 2. Mandatory document structure

In this order:

| # | Section | Must contain |
|---|---------|--------------|
| 1 | **Lab Overview** | Clear descriptive title; problem being solved; objective and expected outcome; difficulty and approximate completion time; deployment method and source repository |
| 2 | **Cloud Services Used** | A compact table: service name, purpose *in this architecture*, brief plain-English definition. Only services actually used |
| 3 | **Architecture and Workflow** | One clean readable diagram with provider-appropriate names/icons; application, network, identity, security and observability boundaries where relevant; the flow in **4–7 numbered steps**; major architectural decisions and their reasons |
| 4 | **Prerequisites** | Accounts/subscriptions/projects and permissions; software and versions; existing infrastructure dependencies; region assumptions and important quotas; prerequisite work from earlier labs |
| 5 | **Step-by-Step Implementation** | In deployment order. Per step: title, what we are doing, why it is required, the essential command or configuration, expected result / validation checkpoint, screenshot guidance if useful |
| 6 | **Validation and Evidence** | Test command or procedure; expected result; **actual observed result**; supporting screenshot or output; what the evidence proves |
| 7 | **Security and Cost** | Security decisions and cost, per the detail below |
| 8 | **Troubleshooting** | **Problem → Root cause → Resolution → Lesson learned** |
| 9 | **Cleanup** | Destruction commands; how to verify removal; shared infrastructure to preserve; anything that may keep charging |
| 10 | **Key Takeaways and References** | 3–5 specific technical lessons; links to vendor docs, Terraform provider docs, source repo, reference material |

### Section 5 — hard rules

- Use Terraform for provisioning where appropriate.
- **Do NOT paste into the main article:** full Terraform files, lengthy source
  code, full terminal outputs, or repository trees. **Link to the GitHub files
  instead.**
- Small code snippets **only** when they teach a significant architectural or
  implementation decision.

### Section 6 — evidence

- **Distinguish successful deployment from successful functional validation.**
  They are different claims.
- **Never invent test results, screenshots, costs, or deployment evidence.**

### Section 7 — security and cost

Security: IAM/RBAC and least privilege; identity and secrets management; network
exposure; encryption and data protection; logging and observability; risks,
limitations and accepted trade-offs.

Cost: which services charge; estimated cost and pricing assumptions; **actual
measured cost if available**; free-tier dependencies and limits; optimisation
opportunities.

### Section 8 — troubleshooting

Only meaningful problems or real reproducibility risks. **Keep unrelated
implementation history and debugging experiments out of the main deployment
flow.**

## 3. Writing rules

1. Direct, practical engineering language.
2. Short paragraphs, meaningful headings.
3. Define unfamiliar terminology at first use.
4. Explain **why** a service or setting exists, not only what it does.
5. No unnecessary history, repetition, marketing language or broad explanation.
6. One concept at a time.
7. Tables only where they simplify comparison.
8. Keep architecture and implementation connected.
9. Keep troubleshooting separate from the implementation steps.
10. Useful both to readers and to engineers following along.

## 4. Screenshot standards

Use a screenshot only when it is **evidence** or makes a procedure significantly
clearer. Each one needs:

- a clear purpose
- readable content
- a short caption
- an explanation of what it validates

**Prefer cropped screenshots** showing the relevant setting or output. **Avoid
screenshots that merely show navigation, terminal clutter, or unimportant status
messages.** Never fabricate images or results.

> Reconciles with the 2026-10-25 instruction on real terminal captures: when
> terminal output *is* the right evidence, it must be a genuine capture
> (`scripts/screenshots/capture_terminal.py`), cropped and purposeful — not a
> full-session dump, and not typeset.

## 5. Technical accuracy

Prioritise official AWS / Azure / Google Cloud / Terraform / product
documentation. Verify current behaviour, configuration, availability,
permissions, limits and pricing.

**Clearly distinguish:**

- vendor-documented behaviour
- design assumptions
- lab observations
- estimates
- recommendations

**Do not claim something is verified unless it was checked.** Do not treat a lab
configuration as production-ready without explaining the additional controls
required.

## 6. Length and content hierarchy

**Target 1,500–2,500 words** for a typical lab; complex labs may need more.

| Layer | Carries |
|---|---|
| Main article | Essential concepts, architecture, implementation, evidence, takeaways |
| GitHub | Complete code, scripts, configuration |
| Optional appendix | Advanced explanation, extra debugging, detailed output |

**Do not remove essential technical content merely to satisfy a word count.**

## 7. Final editorial review

Read it as an engineer attempting the lab for the first time:

- Is the goal obvious?
- Are all services and their purposes clear?
- Can the architecture be understood quickly?
- Are prerequisites explicit?
- Are implementation steps in executable order?
- Can commands be copied and adapted safely?
- Does each screenshot prove something?
- Are measured results clearly distinguished from claims?
- Are cost and security implications explained?
- Is cleanup complete?
- Are references accurate and accessible?
- Can it be shortened without losing essential information?

**Deliver a practical engineering lab, not an exhaustive record of the
implementation process.**

---

## Two rules about measurements (added Week 31)

The checklist above asks whether measured results are distinguished from
claims. These two make that concrete, because Week 31 needed both and only
had one of them by instinct.

### Say which claims are AWS's and which are yours

A lab makes two kinds of statement and a reader cannot tell them apart
unless you say so:

- **Documented behaviour** — what the vendor says the service does. Quote it,
  link it, and it holds everywhere.
- **Observed behaviour** — what happened on your account, your instance, your
  volume, on one day. It is evidence, not a specification.

Where the two disagree, say so and explain why rather than choosing one.
Week 31 measured a clone running at full speed during initialization, which
appears to contradict AWS's documented baseline cap. It does not: the cap is
the *lowest* of three numbers and the lab's provisioning happened to equal it,
so no penalty could appear. Writing that down is the difference between a
finding and a mistake.

### One measurement is not a guarantee

A number from one lab is one instance type, one volume size, one provisioning
level, one Region, one day. Report it as that.

- Name the conditions next to the number, not in a footnote.
- Say what the lab **cannot** show. Week 31's figure of 11x is a ratio from a
  30 GiB `gp3` volume at baseline throughput read by a `t3.large`; a different
  shape would give a different ratio.
- **Run a control.** If two measurements agree exactly, suspect the instrument
  before believing the result — a benchmark without a control cannot tell you
  which of the two it found. Week 31's source-volume reading is the only
  reason its comparison means anything.

### Where decisions involve more than two options, draw the matrix

If a reader finishes the lab asking "so which do I use", the lab is not
finished. Week 31 compared two ways to copy a volume and shipped without
mentioning the other three, including the one that costs $540 a month. A
short table of every option, what it works with, and what it costs is worth
more than another paragraph of prose.

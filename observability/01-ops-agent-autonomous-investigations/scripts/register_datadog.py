"""Register the Datadog MCP server as an Ops Agent capability provider.

    python scripts/register_datadog.py            # show what would be registered
    python scripts/register_datadog.py --apply
    python scripts/register_datadog.py --remove

Lets the agent query Datadog during an investigation alongside CloudWatch,
which is what makes two-source correlation possible.

The MCP host is tied to the Datadog site; us5 is this org's site and the
wrong host fails to connect even with valid credentials. Registration only
stores the endpoint - authorization is an OAuth consent completed in the
operator app afterwards.
"""

import os
import argparse
import json

import boto3

REGION = "us-east-1"
AGENT_SPACE = os.environ["AGENT_SPACE_ID"]
OPERATOR_APP = f"https://{AGENT_SPACE}.aidevops.global.app.aws"

NAME = "datadog-us5"
# /api/unstable/mcp-server/mcp is deprecated and rejected by RegisterService.
ENDPOINT = "https://mcp.us5.datadoghq.com/v1/mcp"


def client():
    return boto3.client("devops-agent", region_name=REGION)


def existing(c):
    for s in c.list_services(filterServiceType="mcpserverdatadog").get("serviceSummaries", []):
        return s
    return None


def apply(c):
    found = existing(c)
    if found:
        print("already registered:", json.dumps(found, default=str))
        return
    r = c.register_service(
        service="mcpserverdatadog",
        name=NAME,
        serviceDetails={"mcpserverdatadog": {
            "name": NAME,
            "endpoint": ENDPOINT,
            "description": "Datadog MCP (us5) - AWS, Azure and GCP telemetry",
            "authorizationConfig": {
                "authorizationDiscovery": {"returnToEndpoint": OPERATOR_APP}
            },
        }},
    )
    print(json.dumps({k: v for k, v in r.items() if k != "ResponseMetadata"},
                     default=str, indent=2))
    print("\nnext: complete the OAuth consent in the operator app")


def remove(c):
    found = existing(c)
    if not found:
        print("nothing registered")
        return
    c.deregister_service(serviceId=found["serviceId"])
    print("deregistered", found["serviceId"])


def show(c):
    print("endpoint:", ENDPOINT)
    print("return to:", OPERATOR_APP)
    print("currently registered:", json.dumps(existing(c), default=str))
    print("\nre-run with --apply to register")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--remove", action="store_true")
    args = ap.parse_args()
    c = client()
    if args.remove:
        remove(c)
    elif args.apply:
        apply(c)
    else:
        show(c)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

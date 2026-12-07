"""Ask AWS Ops Agent a question and stream its reply.

    python scripts/ask_agent.py "why is the DLQ filling?"
    python scripts/ask_agent.py --execution-id <id> "follow-up question"

This is the on-demand SRE path - the same thing an operator does from Teams.
The alarm-driven path needs an integrated ticketing system (ServiceNow or
PagerDuty); a bare CloudWatch alarm does not reach the agent on its own.

The full transcript is written to poc_evidence/agent-transcripts/.
"""

import os
import argparse
import datetime
import json
import pathlib
import sys

import boto3

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "poc_evidence" / "agent-transcripts"
AGENT_SPACE = os.environ["AGENT_SPACE_ID"]
REGION = "us-east-1"


def render(event):
    """SendMessage returns an event stream; surface the readable parts."""
    for key, payload in event.items():
        if not isinstance(payload, dict):
            continue
        for field in ("content", "text", "delta", "message", "reasoning"):
            v = payload.get(field)
            if isinstance(v, str) and v.strip():
                return key, v
            if isinstance(v, dict):
                inner = v.get("text") or v.get("content")
                if isinstance(inner, str) and inner.strip():
                    return key, inner
    return None, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("question")
    ap.add_argument("--execution-id", help="continue an existing chat")
    ap.add_argument("--agent-space", default=AGENT_SPACE)
    args = ap.parse_args()

    c = boto3.client("devops-agent", region_name=REGION)

    execution_id = args.execution_id
    if not execution_id:
        chat = c.create_chat(agentSpaceId=args.agent_space)
        execution_id = chat["executionId"]
        print(f"chat execution: {execution_id}\n")

    resp = c.send_message(
        agentSpaceId=args.agent_space,
        executionId=execution_id,
        content=args.question,
    )

    OUT.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    path = OUT / f"{stamp}-{execution_id[:8]}.jsonl"

    seen = 0
    with path.open("w", encoding="utf-8") as fh:
        for event in resp["events"]:
            fh.write(json.dumps(event, default=str) + "\n")
            kind, text = render(event)
            if text:
                seen += 1
                print(text, end="", flush=True)
    print(f"\n\n--- {seen} content events; transcript: {path} ---")
    print(f"continue with: python scripts/ask_agent.py --execution-id {execution_id} \"...\"")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

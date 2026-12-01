#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Print shell exports for a fresh sandbox session.

    eval "$(python scripts/sandbox_env.py)"

An assumed-role session lasts an hour. Long console work outlives it, and the
failure is unhelpful: the federation endpoint answers 400 and Playwright
reports a navigation timeout, which reads as a slow console rather than an
expired token. Minting a new one costs a second, so this does it every time
rather than trying to decide whether the old one is still good.

Account comes from LAB_ACCOUNT_ID, or the only member account in the
organization that is not the management account.
"""
from __future__ import annotations

import os
import sys

import boto3

ROLE = "OrganizationAccountAccessRole"

# Run from the BASE identity every time. Sourcing this script exports sandbox
# credentials into the shell, and the next run inherits them -- then the
# Organizations lookup fails with AccessDenied from inside the member account,
# which looks like a permissions problem rather than a stale environment.
for _v in ("AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN"):
    os.environ.pop(_v, None)


def sandbox_account_id():
    if os.environ.get("LAB_ACCOUNT_ID"):
        return os.environ["LAB_ACCOUNT_ID"]
    org = boto3.client("organizations")
    mgmt = org.describe_organization()["Organization"]["MasterAccountId"]
    members = [a for a in org.list_accounts()["Accounts"]
               if a["Id"] != mgmt and a["Status"] == "ACTIVE"
               and "sandbox" in a["Name"]]
    if len(members) != 1:
        sys.exit("echo 'cannot pick a sandbox account; set LAB_ACCOUNT_ID' >&2; false")
    return members[0]["Id"]


def main():
    acct = sandbox_account_id()
    c = boto3.client("sts").assume_role(
        RoleArn="arn:aws:iam::%s:role/%s" % (acct, ROLE),
        RoleSessionName="lab-console")["Credentials"]
    # Single-quoted. A secret access key can begin with "/", and Git Bash
    # rewrites a bare leading slash into a Windows path -- the key arrived as
    # "C:/Program Files/Git/vmOjz..." and every call failed with
    # InvalidSignatureException, which reads as a clock or credential problem
    # rather than a quoting one.
    for name, val in (("AWS_ACCESS_KEY_ID", c["AccessKeyId"]),
                      ("AWS_SECRET_ACCESS_KEY", c["SecretAccessKey"]),
                      ("AWS_SESSION_TOKEN", c["SessionToken"])):
        print("export %s='%s'" % (name, val.replace("'", "'\''")))
    print("# expires %s" % c["Expiration"].isoformat())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

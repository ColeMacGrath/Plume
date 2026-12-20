"""Merge only this workflow's verified CEF revision through a regular GitHub pull request."""
import json
import os
import re
import subprocess

REPO = "ColeMacGrath/Plume"
FILES = {"CEF/include/cef_version.h", "Plume.xcodeproj/project.xcproj", "PlumeEngine/Runtime.json"}


def require(ok):
    if not ok:
        raise ValueError("Unexpected Chromium revision, pull request or main branch. Publication stopped.")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def api(method, path, **fields):
    args = ["gh", "api", "--hostname", "github.com", "--method", method, f"repos/{REPO}/{path}"]
    for key, value in fields.items():
        args.extend(["-f", f"{key}={value}"])
    return json.loads(subprocess.check_output(args))


def push(branch):
    git("-c", "credential.helper=", "-c", "credential.https://github.com.helper=!gh auth git-credential",
        "push", f"https://github.com/{REPO}.git", "HEAD:refs/heads/" + branch)


def merge(base, revision, tree, engine):
    """Require the exact base and head. A different merged tree can never publish."""
    require(api("GET", "commits/main")["sha"] == base)
    branch = "automation/cef-" + revision
    push(branch)
    pulls = api("GET", "pulls", state="open", base="main", head="ColeMacGrath:" + branch)
    if not pulls:
        pulls = [api("POST", "pulls", title="Update Plume to CEF " + engine, head=branch, base="main",
                     body="Chromium navigation, package verification and notarization passed for " + revision + ".")]
    pr, = pulls
    require(pr["user"]["login"] == "github-actions[bot]" and pr["state"] == "open" and pr["draft"] is False)
    for key, name, sha in (("base", "main", base), ("head", branch, revision)):
        ref = pr[key]
        require(ref["repo"]["full_name"] == REPO and ref["sha"] == sha and ref["ref"] == name)
    number = pr["number"]
    require(type(number) is int and number > 0 and api("GET", "commits/main")["sha"] == base)
    result = api("PUT", f"pulls/{number}/merge", sha=revision, merge_method="merge")
    require(result["merged"] is True)
    tip = api("GET", "commits/main")
    require(tip["sha"] == result["sha"] and [p["sha"] for p in tip["parents"]] == [base, revision]
            and tip["commit"]["tree"]["sha"] == tree)
    return tip["sha"]


def main():
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ["GITHUB_REPOSITORY"] == REPO
            and os.environ["GITHUB_REF"] == "refs/heads/main")
    base, revision = os.environ["GITHUB_SHA"], os.environ["REVISION"]
    require(all(re.fullmatch("[0-9a-f]{64}", sha) for sha in [base, revision]) and git("rev-parse", "HEAD") == revision)
    if base == revision:
        print(base)
        return
    require(git("rev-parse", "HEAD^") == base and set(git("diff", "--name-only", base, revision).splitlines()) == FILES)
    print(merge(base, revision, git("rev-parse", "HEAD^{tree}"), os.environ["ENGINE"]))


if __name__ == "__main__":
    main()

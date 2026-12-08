"""Generate a fresh beta changelog, relative to the published beta pointer.

For curated notes, add a unique Markdown file under scripts/beta-notes/
in the same PR as the changes. Never edit an old fragment to announce new work.
"""
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def generate(version, build, repository):
    head = git("rev-parse", "HEAD")
    tag = subprocess.run(
        ["git", "rev-parse", "--verify", "refs/tags/latest-ios-beta^{commit}"],
        capture_output=True, text=True,
    )
    previous = tag.stdout.strip() if tag.returncode == 0 else None
    if previous:
        subprocess.check_call(["git", "merge-base", "--is-ancestor", previous, head])
        commits = git("rev-list", "--first-parent", "--reverse", f"{previous}..{head}").splitlines()
    else:
        commits = [head]
    changes = []
    for commit in commits:
        parents = git("rev-list", "--parents", "-n", "1", commit).split()[1:]
        if parents:
            diff = ["diff", parents[0], commit]
        else:
            diff = ["diff-tree", "--root", "--no-commit-id", "-r", commit]
        fragments = git(*diff, "--name-only", "--diff-filter=A", "--", "scripts/beta-notes/").splitlines()
        fragments = [p for p in fragments if p.endswith(".md")]
        if fragments:
            for fragment in fragments:
                notes = git("show", f"{commit}:{fragment}")
                if notes:
                    changes.append(notes)
        elif git(*diff, "--name-only", "--", "GameStream/", "project.yml", "scripts/", ".github/workflows/build-ipa.yml"):
            subject = git("show", "-s", "--format=%s", commit)
            changes.append(f"- {subject} ({commit[:7]})")
    baseline = f"Previous beta: `{previous[:7]}`." if previous else "No previous beta pointer was found; notes cover this commit only."
    body = "\n".join([
        f"## Arcveil iOS Beta {version} (build {build})",
        "",
        f"Commit: `{head}`. {baseline}",
        "",
        "**Beta only.** The stable release is unchanged.",
        "",
        "## What's changed in this build",
        "",
        "\n\n".join(changes) if changes else "- No new beta changes since the last published build.",
        "",
        "## Installation",
        "",
        "Download **Arcveil-unsigned.ipa** and sideload it.",
        "",
        f"[Latest beta](https://github.com/{repository}/releases/tag/latest-ios-beta)",
        "",
        "_Unsigned. Not affiliated with Microsoft._",
        "",
    ])
    Path("release_notes.md").write_text(body, encoding="utf-8")
    print(body)


if __name__ == "__main__":
    generate(*sys.argv[1:])

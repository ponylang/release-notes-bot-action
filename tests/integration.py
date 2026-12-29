"""Run the release binary against paginated GitHub responses and real Git."""

import base64
import http.server
import json
import os
from pathlib import Path
import ssl
import subprocess
import tempfile
import threading
import unittest


NOTES = Path(".release-notes")
DEST = NOTES / "next-release.md"
FIRST = NOTES / "nested" / "z"
SECOND = NOTES / "a.md"


def pull(number, branch="main", merged=True):
    user = dict.fromkeys("""
        login node_id avatar_url url html_url followers_url following_url
        gists_url starred_url subscriptions_url organizations_url repos_url
        events_url received_events_url type
    """.split(), "")
    user.update(id=1, gravatar_id=None, site_admin=False)
    repo = dict.fromkeys("""
        node_id created_at pushed_at updated_at default_branch url html_url
        archive_url assignees_url blobs_url branches_url comments_url commits_url
        compare_url contents_url contributors_url deployments_url downloads_url
        events_url forks_url git_commits_url git_refs_url git_tags_url
        issue_comment_url issue_events_url issues_url keys_url labels_url
        languages_url merges_url milestones_url notifications_url pulls_url
        releases_url stargazers_url statuses_url subscribers_url subscription_url
        tags_url trees_url clone_url git_url ssh_url svn_url
    """.split(), "")
    repo.update(dict.fromkeys("""
        size forks forks_count open_issues open_issues_count stargazers_count
        watchers watchers_count
    """.split(), 0))
    repo.update(dict.fromkeys("""
        private fork archived disabled has_issues has_pages has_projects has_wiki
    """.split(), False))
    repo.update(id=1, name="test", full_name="org/test", owner=user,
                description=None, homepage=None, language=None, mirror_url=None)
    base = dict(label="", ref=branch, sha="a" * 40, user=user, repo=repo)
    labels = [dict(id=i, node_id="", url="", name="changelog - " + section,
                   color="", default=False, description=None)
              for i, section in enumerate(["unrelated", "added"], 1)]
    return dict(number=number, title="A change", body=None, state="closed",
                labels=labels, base=base, url="", comments_url="",
                html_url=f"https://github.com/org/test/pull/{number}",
                merged_at="2026-01-01T00:00:00Z" if merged else None)


def git(*args, data=None):
    return subprocess.check_output(["git", *args], input=data)


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, data, kind, link=None):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        if link:
            self.send_header("Link", link)
        self.end_headers()
        self.wfile.write(data)

    def commit(self):
        sha = self.path.split("/")[-1].split("?")[0]
        self.server.commits.append(self.path)
        files = [
            ("modified", ".release-notes/changed.md"),
            ("added", str(DEST)), ("added", ".release-notes/0.2.0.md"),
            ("added", "docs/other.md"),
        ]
        link = None
        if self.server.outcome != "direct":
            if sha == "b" * 40:
                if self.path.endswith("?page=2"):
                    files.append(("added", str(FIRST)))
                else:
                    link = f'<https://api.github.com{self.path}?page=2>; rel="next"'
            else:
                files.extend([("added", str(SECOND)), ("added", str(FIRST))])
        if self.server.outcome == "wrong-sha":
            sha = "d" * 40
        if self.server.outcome == "limited" and len(self.server.commits) == 2:
            return self.limited()
        if self.server.outcome == "many" and sha == "a" * 40:
            files.extend(("added", str(NOTES / str(i // 10) / str(i % 10))) for i in range(200))
        person = dict(name="A", email="a@example.org")
        response = dict(sha=sha, url="", html_url="", comments_url="",
                        commit=dict(author=person, committer=person, message="", url=""),
                        files=[dict(status=status, filename=name, sha="f" * 40)
                               for status, name in files])
        self.reply(json.dumps(response).encode(), "application/json", link)

    def limited(self):
        self.send_response(429)
        self.send_header("Retry-After", "1")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def check_request(self):
        if self.path.startswith("/repos/"):
            expected = "Bearer fixture"
        else:
            if not self.path.startswith("/org/test.git/"):
                self.server.errors.append("Unexpected Git path")
            expected = "Basic " + base64.b64encode(b"x-access-token:fixture").decode()
        if self.headers.get("Authorization") != expected:
            self.server.errors.append("Incorrect authorization")

    def do_GET(self):
        self.check_request()
        if "/commits/" in self.path and "/pulls" not in self.path:
            self.commit()
            return
        if "/pulls" in self.path:
            self.server.pr_paths.append(self.path)
        if self.path.endswith("/pulls"):
            self.server.lookups += 1
            if self.server.outcome == "no-pr":
                self.reply(b"[]", "application/json")
                return
            page = [pull(1, "other"), pull(2, merged=False)]
            self.reply(json.dumps(page).encode(), "application/json",
                       f'<https://api.github.com{self.path}?page=2>; rel="next"')
            return
        if self.path.endswith("/pulls?page=2"):
            if self.server.outcome == "pr-limited" and self.server.lookups == 1:
                return self.limited()
            pr = pull(3)
            if self.server.outcome == "unrelated":
                pr["labels"] = pr["labels"][:1]
            if self.server.outcome in ("unlabeled", "symlink", "absent-unlabeled"):
                pr["labels"] = []
            self.reply(json.dumps([pr, pull(4)]).encode(), "application/json")
            return

        service = self.path.partition("?service=")[2]
        if service not in ("git-upload-pack", "git-receive-pack"):
            self.send_error(404)
            return
        if service == "git-upload-pack":
            self.server.fetches += 1
            if self.server.outcome == "verify-error" and self.server.pushes:
                self.send_error(403)
                return
            if self.server.fetches == 1 and isinstance(self.server.outcome, int):
                self.send_error(self.server.outcome)
                return
        if service == "git-receive-pack" and self.server.race:
            self.server.race = False
            if self.server.outcome == "replacement-race":
                SECOND.write_bytes(b"New note")
            else:
                DEST.write_bytes(b"Old\n\nConcurrent edit\n\n")
            git("commit", "-qam", "Concurrent change")
        refs = git(service[4:], "--stateless-rpc", "--advertise-refs", ".")
        header = f"# service={service}\n".encode()
        pkt = f"{len(header) + 4:04x}".encode() + header + b"0000"
        self.reply(pkt + refs, f"application/x-{service}-advertisement")

    def do_POST(self):
        self.check_request()
        service = self.path.rsplit("/", 1)[-1]
        if service not in ("git-upload-pack", "git-receive-pack"):
            self.send_error(404)
            return
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if service == "git-receive-pack":
            self.server.pushes += 1
            if self.server.outcome in ("missing", "verify-error"):
                # The first receive-pack command starts with length, old ID, new ID.
                self.server.attempted = body[4:].split(b" ")[1].decode()
                return
        result = git(service[4:], "--stateless-rpc", ".", data=body)
        if service == "git-receive-pack" and self.server.outcome == "lost":
            # Move the accepted commit beyond the first verification fetch.
            for _ in range(2):
                git("commit", "--allow-empty", "-qm", "Later change")
            return
        self.reply(result, f"application/x-{service}-result")


class Integration(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(directory.name)
        git("init", "-q", "-b", "main")
        git("config", "user.name", "Tester")
        git("config", "user.email", "test@example.org")
        git("config", "receive.denyCurrentBranch", "updateInstead")
        FIRST.parent.mkdir(parents=True)
        FIRST.write_bytes(b"First\r\nline \t\r\n")
        SECOND.write_bytes("Second\u3000".encode())
        DEST.write_bytes(b"Old\n\n")
        git("add", ".release-notes")
        git("commit", "-qm", "Initial")

    def run_bot(self, outcome, exit_code=0, pushes=1, head=None):
        base = git("rev-parse", "HEAD")
        head = head or base.decode().strip()
        Path("event.json").write_text(json.dumps({
            "repository": {"full_name": "org/test"}, "ref": "refs/heads/main",
            "head_commit": {"id": head},
            "commits": [{"id": "b" * 40}, {"id": "a" * 40}]
        }))

        with http.server.HTTPServer(("127.0.0.1", 443), Handler) as server:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.load_cert_chain("/tmp/cert", "/tmp/key")
            server.socket = ctx.wrap_socket(server.socket, server_side=True)
            server.lookups = server.fetches = server.pushes = 0
            server.errors = []
            server.commits = []
            server.pr_paths = []
            server.race = outcome in ("race", "replacement-race")
            server.outcome = outcome
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                result = subprocess.run(
                    ["/usr/local/bin/release-notes-bot"], timeout=100, capture_output=True, text=True,
                    env=dict(os.environ, GITHUB_EVENT_PATH="event.json",
                             API_CREDENTIALS="fixture", SSL_CERT_FILE="/tmp/cert",
                             INPUT_GIT_USER_NAME="Bot",
                             INPUT_GIT_USER_EMAIL="bot@example.org"))
            finally:
                server.shutdown()
                thread.join()
            self.assertEqual(server.errors, [])
            self.assertEqual(server.pushes, pushes)
            if outcome in ("missing", "verify-error"):
                self.assertGreaterEqual(server.fetches, 2)
                self.assertRegex(server.attempted, "^[a-f0-9]{40}$")
                self.assertIn(server.attempted, result.stderr)
            expected = ["/repos/org/test/commits/" + "b" * 40]
            if outcome != "direct":
                expected.append(expected[0] + "?page=2")
            expected.append("/repos/org/test/commits/" + "a" * 40)
            if outcome == "wrong-sha":
                expected = expected[:1]
            if outcome == "limited":
                expected = expected[:2] + expected
            self.assertEqual(server.commits, expected)
            pulls = "/repos/org/test/commits/" + head + "/pulls"
            if outcome in ("direct", "wrong-sha"):
                self.assertEqual(server.pr_paths, [])
                self.assertEqual(server.fetches, 0)
            elif outcome == "no-pr":
                self.assertEqual(server.pr_paths, [pulls] * 3)
            else:
                attempts = 2 if outcome == "pr-limited" else 1
                self.assertEqual(server.pr_paths, [pulls, pulls + "?page=2"] * attempts)
            if outcome in ("direct", "no-pr"):
                self.assertEqual(server.lookups, 0 if outcome == "direct" else 3)
                self.assertEqual(server.fetches, 0)
            if isinstance(outcome, int):
                self.assertEqual(server.fetches, 1 if outcome == 403 else 2)
        self.assertEqual(result.returncode, exit_code, result.stderr)
        if outcome == "limited":
            self.assertIn("Cannot list files for " + "b" * 40 + ". Rate limited", result.stdout)
            self.assertIn("Retrying in 60s.", result.stdout)
        if outcome == "pr-limited":
            self.assertIn("Cannot list PRs for " + head + ". Rate limited", result.stdout)
            self.assertIn("Retrying in 60s.", result.stdout)
        if outcome in ("invalid-target", "long-target"):
            self.assertIn("release note link", result.stderr)
        if outcome == "invalid":
            self.assertIn("UTF-8", result.stderr)
        if outcome == "wrong-sha":
            self.assertIn("b" * 40, result.stderr)
        if outcome in ("replacement-race", "changed-target", "changed-directory"):
            self.assertIn("unchanged release notes", result.stderr)
        if outcome == "replacement-race":
            self.assertEqual(git("rev-parse", "HEAD^"), base)
            self.assertEqual(SECOND.read_bytes(), b"New note")
            self.assertEqual(DEST.read_bytes(), b"Old\n\n")
            return
        if exit_code or not pushes:
            self.assertEqual(git("rev-parse", "HEAD"), base)
            return
        self.assertFalse(FIRST.exists())
        self.assertFalse(SECOND.exists())
        if outcome in ("unlabeled", "unrelated", "symlink"):
            self.assertEqual(DEST.read_bytes(), b"Old\n\n")
            subject = b"Remove release notes from changelog labelless PR #3"
        else:
            old = b"" if outcome == "create" else b"Old\n\n"
            if outcome == "race":
                old += b"Concurrent edit\n\n"
            expected = old + b"First\nline\n\nSecond\n\n"
            if outcome == "max-link":
                expected = old + b"First\nline\n\n" * 2
            if outcome == "many":
                expected += b"".join(f"{i}\n\n".encode() for i in range(200))
            self.assertEqual(DEST.read_bytes(), expected)
            subject = b"Update release notes for PR #3"
        log = git("log", "--format=%s %an <%ae>").splitlines()
        self.assertIn(subject + b" Bot <bot@example.org>", log)

    def test_missing_ca_bundle(self):
        Path("push.json").write_text(json.dumps({
            "repository": {"full_name": "org/test"}, "ref": "refs/heads/main",
            "head_commit": {"id": "c" * 40}, "commits": []}))
        result = subprocess.run(
            ["/usr/local/bin/release-notes-bot"], timeout=10,
            env={"API_CREDENTIALS": "fixture", "SSL_CERT_FILE": "/missing",
                 "GITHUB_EVENT_PATH": "push.json"}, stderr=subprocess.PIPE, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("TLS certificate bundle", result.stderr)

    def test_token_name(self):
        result = subprocess.run(
            ["/usr/local/bin/release-notes-bot"], timeout=10,
            env={"GITHUB_TOKEN": "fixture"}, stderr=subprocess.PIPE, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("API_CREDENTIALS", result.stderr)

    def test_direct_push(self):
        self.run_bot("direct", pushes=0)

    def test_missing_pr(self):
        self.run_bot("no-pr", exit_code=1, pushes=0)

    def test_create_destination(self):
        git("rm", "-q", str(DEST))
        git("commit", "-qm", "No destination")
        self.run_bot("create")

    def test_remove_without_label(self):
        self.run_bot("unlabeled")

    def test_unlabeled_symlink(self):
        SECOND.unlink()
        SECOND.symlink_to(DEST.name)
        git("commit", "-qam", "Link")
        self.run_bot("symlink")
        self.assertFalse(SECOND.is_symlink())

    def test_dangling_link_without_label(self):
        SECOND.unlink()
        SECOND.symlink_to("../../missing")
        git("commit", "-qam", "Broken link")
        self.run_bot("symlink")
        self.assertFalse(SECOND.is_symlink())

    def test_directory_symlink(self):
        FIRST.parent.rename(NOTES / "real")
        FIRST.parent.symlink_to("real")
        git("add", ".release-notes")
        git("commit", "-qm", "Link directory")
        self.run_bot("directory-link", exit_code=1, pushes=0)

    def add_link(self, target):
        SECOND.unlink()
        SECOND.symlink_to(target)
        git("add", str(SECOND))
        git("commit", "-qm", "Link")

    def test_labeled_symlink(self):
        target = Path("text.md")
        target.write_bytes(SECOND.read_bytes())
        git("add", str(target))
        self.add_link("../text.md")
        self.run_bot("labeled-link")
        self.assertFalse(SECOND.is_symlink())
        self.assertEqual(target.read_bytes(), "Second\u3000".encode())

    def test_changed_target(self):
        target = Path("text.md")
        target.write_bytes(SECOND.read_bytes())
        git("add", str(target))
        self.add_link("../text.md")
        head = git("rev-parse", "HEAD").decode().strip()
        target.write_text("New note")
        git("commit", "-qam", "Replaced target")
        self.run_bot("changed-target", exit_code=1, pushes=0, head=head)

    def test_changed_link_directory(self):
        Path("text.md").write_bytes(SECOND.read_bytes())
        Path("dir").write_text("A file")
        git("add", "text.md", "dir")
        self.add_link("../dir/../text.md")
        head = git("rev-parse", "HEAD").decode().strip()
        Path("dir").unlink()
        Path("dir").mkdir()
        Path("dir/child").write_text("A child")
        git("add", "dir")
        git("commit", "-qm", "Directory replaced file")
        self.run_bot("changed-directory", exit_code=1, pushes=0, head=head)

    def test_invalid_targets(self):
        Path("text.md").write_bytes(SECOND.read_bytes())
        git("add", "text.md")
        (NOTES / "alias").symlink_to("nested/z")
        git("add", str(NOTES / "alias"))
        for target in ("alias", "/text.md", "../../text.md", "missing", "a.md",
                       "next-release.md/../nested/z", "nested", "nested/z/",
                       "./" * 63 + "nested/z"):
            with self.subTest(target=target):
                self.add_link(target)
                self.run_bot("invalid-target", exit_code=1, pushes=0)

    def check_resolved_limit(self, valid, invalid):
        # Build long Git paths without asking the filesystem to create them.
        blob = git("hash-object", "-w", "--stdin", data=SECOND.read_bytes()).strip()
        for target in (invalid, valid):
            path = str(NOTES / target)
            git("update-index", "--add", "--cacheinfo", "100644", blob, path)
            git("update-index", "--skip-worktree", path)
        self.add_link(invalid)
        self.run_bot("invalid-target", exit_code=1, pushes=0)
        self.add_link(valid)
        self.run_bot("labeled-link")

    def test_resolved_depth(self):
        self.check_resolved_limit("d/" * 62 + "z", "d/" * 63 + "z")

    def test_resolved_length(self):
        target = ("d" * 254 + "/") * 16 + "z"
        self.assertEqual(len(str(NOTES / target)), 4096)
        self.check_resolved_limit(target, target + "z")

    def test_target_depth_limit(self):
        Path("text.md").write_bytes(SECOND.read_bytes())
        git("add", "text.md")
        self.add_link("./" * 62 + "../text.md")
        self.run_bot("labeled-link")

    def test_long_target(self):
        # Without the byte limit, this resolves to the first note.
        folder = "d" * 142
        (NOTES / folder).mkdir()
        (NOTES / folder / "file").touch()
        git("add", str(NOTES / folder))
        target = ((folder + "/../") * 28 + "nested/z").encode()
        self.assertEqual(len(target), 4096)
        blob = git("hash-object", "-w", "--stdin", data=b"./" + target)
        git("update-index", "--cacheinfo", "120000", blob.strip(), str(SECOND))
        git("commit", "-qm", "Long link")
        self.run_bot("long-target", exit_code=1, pushes=0)

        # Git can store a longer link than the host filesystem can create.
        git("config", "core.symlinks", "false")
        SECOND.write_bytes(target)
        git("add", str(SECOND))
        git("commit", "-qm", "Maximum link")
        self.assertTrue(git("ls-tree", "HEAD", str(SECOND)).startswith(b"120000 "))
        self.run_bot("max-link")

    def test_missing_note(self):
        git("rm", "-q", str(SECOND))
        git("commit", "-qm", "Removed note")
        self.run_bot("absent", exit_code=1, pushes=0)
        self.run_bot("absent-unlabeled", exit_code=1, pushes=0)

    def test_many_notes(self):
        for i in range(200):
            folder = NOTES / str(i // 10)
            folder.mkdir(exist_ok=True)
            (folder / str(i % 10)).write_text(str(i))
        git("add", ".release-notes")
        git("commit", "-qm", "Many notes")
        self.run_bot("many")
        self.assertEqual(list(NOTES.iterdir()), [DEST])

    def test_wrong_commit(self):
        self.run_bot("wrong-sha", exit_code=1, pushes=0)

    def test_limited_second_page(self):
        self.run_bot("limited")

    def test_limited_pr_page(self):
        self.run_bot("pr-limited")

    def test_unrelated_label(self):
        self.run_bot("unrelated")

    def test_invalid_note(self):
        SECOND.write_bytes(b"bad \xff")
        git("commit", "-qam", "Invalid encoding")
        self.run_bot("invalid", exit_code=1, pushes=0)

    def test_destination_symlink(self):
        DEST.unlink()
        DEST.symlink_to(SECOND.name)
        git("commit", "-qam", "Link destination")
        self.run_bot("link-dest", exit_code=1, pushes=0)

    def test_forbidden(self):
        self.run_bot(403, exit_code=1, pushes=0)

    def test_throttled(self):
        self.run_bot(429)

    def test_server_error(self):
        self.run_bot(500)

    def test_replaced_input_on_retry(self):
        self.run_bot("replacement-race", exit_code=1, pushes=0)

    def test_later_pr_reuses_path(self):
        head = git("rev-parse", "HEAD").decode().strip()
        git("rm", "-q", str(SECOND))
        git("commit", "-qm", "First bot run")
        SECOND.write_text("New note")
        git("add", str(SECOND))
        git("commit", "-qm", "Later PR")
        self.run_bot("unlabeled", exit_code=1, pushes=0, head=head)
        self.run_bot("stale", exit_code=1, pushes=0, head=head)

    def test_identical_replacement(self):
        head = git("rev-parse", "HEAD").decode().strip()
        git("rm", "-q", str(FIRST))
        git("commit", "-qm", "First bot run")
        git("checkout", head, "--", str(FIRST))
        git("commit", "-qm", "Restore identical bytes")
        self.run_bot("stale", exit_code=1, pushes=0, head=head)

    def test_changed_mode(self):
        head = git("rev-parse", "HEAD").decode().strip()
        SECOND.chmod(0o755)
        git("commit", "-qam", "Changed executable bit")
        self.run_bot("stale", exit_code=1, pushes=0, head=head)

    def test_event_on_second_parent(self):
        git("switch", "-qc", "topic")
        git("commit", "--allow-empty", "-qm", "Topic")
        head = git("rev-parse", "HEAD").decode().strip()
        git("switch", "-q", "main")
        git("merge", "--no-ff", "-qm", "Merge", "topic")
        self.run_bot("stale", exit_code=1, pushes=0, head=head)

    def test_unrelated_history(self):
        self.run_bot("stale", exit_code=1, pushes=0, head="e" * 40)

    def test_history_limit(self):
        head = git("rev-parse", "HEAD").decode().strip()
        for _ in range(64):
            git("commit", "--allow-empty", "-qm", "Later change")
        self.run_bot("stale", exit_code=1, pushes=0, head=head)
        self.run_bot("boundary", head=git("rev-parse", "HEAD~63").decode().strip())

    def test_recompute_on_new_tip(self):
        self.run_bot("race")

    def test_lost_reply_with_descendants(self):
        self.run_bot("lost")

    def test_failed_verification(self):
        self.run_bot("verify-error", exit_code=1)

    def test_unconfirmed_push(self):
        self.run_bot("missing", exit_code=1)
        self.assertEqual(git("log", "--format=%s"), b"Initial\n")


if __name__ == "__main__":
    unittest.main()

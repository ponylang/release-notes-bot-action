use "pony_test"
use "net"
use https = "git/https"
use git = "git"
use req = "github_rest_api/request"

primitive \nodoc\ _Tests is TestList
  fun tag tests(test: PonyTest) =>
    test(_TestEvent)
    test(_TestPaths)
    test(_TestText)
    test(_TestLimits)
    test(_TestRetry)

class \nodoc\ iso _TestEvent is UnitTest
  fun name(): String => "notes/push"

  fun apply(h: TestHelper) ? =>
    let event =
      _Event.parse(
        """
        {
          "repository": {"full_name": "ponylang/action-testing"},
          "ref": "refs/heads/test/port",
          "commits": [{"id": "68bddfd854b8eec2da96054d37ec18b00700acea"}],
          "head_commit": {
            "id": "68bddfd854b8eec2da96054d37ec18b00700acea",
            "message": "Foo (#197)\n\nDetails"
          }
        }
        """)?
    h.assert_eq[String]("ponylang", event.owner)
    h.assert_eq[String]("action-testing", event.repo)
    h.assert_eq[String]("68bddfd854b8eec2da96054d37ec18b00700acea", event.sha)
    h.assert_eq[String](event.sha, event.commits(0)?)
    h.assert_false(event.matches("main", "2026-04-05"))
    h.assert_false(event.matches("test/port", None))
    h.assert_true(event.matches("test/port", "2026-04-05"))
    h.assert_error({()? => _Event.parse("{}")? })
    let tagged = _Event.parse(_PushJSON("refs/tags/1.0.0"))?
    h.assert_eq[String]("refs/tags/1.0.0", tagged.branch)
    h.assert_error({()? => _Event.parse(_PushJSON("refs/heads/"))? })
    h.assert_error({()? => _Event.parse(_PushJSON("main", "bad"))? })
    let malformed = _PushJSON("main", event.sha, "a/b/c")
    h.assert_error({()? => _Event.parse(malformed)? })

primitive \nodoc\ _PushJSON
  fun apply(
    reference: String,
    sha: String = "68bddfd854b8eec2da96054d37ec18b00700acea",
    name': String = "a/b")
    : String
  =>
    "{\"ref\":\"" + reference + "\",\"repository\":{\"full_name\":\"" + name' +
      "\"},\"head_commit\":{\"id\":\"" + sha + "\"},\"commits\":[]}"

class \nodoc\ iso _TestPaths is UnitTest
  fun name(): String => "notes/paths"

  fun apply(h: TestHelper) =>
    for name' in
      [ "\n"; "nested/note.md"; "1.2.md"; "0.4.1-rc.md"; "note"; ".md"
        "0.5.6.md.extra"; "a.b.c.md"; "1..3.md"; "01.2.3.4.md" ].values()
    do
      h.assert_true(_NotePath(".release-notes/" + name'))
    end
    for path in
      [ "next-release.md"; ".release-notes/next-release.md"
        ".release-notes/sub/00.12.03.md"; ".release-notes/1.0.0.md"
        ".release-notes/x/next-release.md"; ".release-notes2/note.md"
        ".release-notes/١.٢.٣.md"; ".release-notes/１.2.３.md"
        ".release-notes/next-release.md\n"; ".release-notes/0.0.1.md\n"
        "docs/.release-notes/note.md" ].values()
    do
      h.assert_false(_NotePath(path))
    end
    h.assert_true(_ChangelogLabel("changelog - fixed"))
    h.assert_true(_ChangelogLabel("changelog - changed"))
    h.assert_true(_ChangelogLabel("changelog - added"))
    h.assert_false(_ChangelogLabel("changelog - removed"))

class \nodoc\ iso _TestText is UnitTest
  fun name(): String => "notes/text"

  fun apply(h: TestHelper) ? =>
    h.assert_eq[String]("  a\nb\nc", _NoteText("  a\r\nb\rc \t\n\u3000")?)
    h.assert_eq[String]("", _NoteText("\n\t\f\u00a0")?)
    h.assert_eq[String]("é\ufffd", _NoteText("é\ufffd\n\n")?)
    let invalid: String = recover val String .> push(0xff) end
    h.assert_error({()? => _NoteText(invalid)? })

class \nodoc\ iso _TestRetry is UnitTest
  fun name(): String => "notes/retries"

  fun apply(h: TestHelper) ? =>
    let closed = req.ConnectionClosedEarly
    h.assert_eq[U64](60, _Retry.lookup(req.RequestNotSent, 0, 0) as U64)
    h.assert_eq[U64](960, _Retry.lookup(req.RequestTimedOut, 4, 0) as U64)
    h.assert_is[None](None, _Retry.lookup(closed, 5, 0) as None)
    h.assert_is[None](None, _Retry.lookup(req.InvalidJSON, 0, 0) as None)
    let failed = req.ConnectionFailed(ConnectionFailedTimeout)
    let limit = req.RateLimited(429, "", 3_700)
    let huge = req.RateLimited(403, "", I64.max_value())
    h.assert_eq[U64](60, _Retry.lookup(closed, 0, 0) as U64)
    h.assert_eq[U64](120, _Retry.lookup(failed, 1, 0) as U64)
    h.assert_eq[U64](3_600, _Retry.lookup(limit, 0, 100) as U64)
    h.assert_eq[U64](60, _Retry.lookup(limit, 0, 3_699) as U64)
    h.assert_is[None](None, _Retry.lookup(huge, 0, 0) as None)
    h.assert_eq[U64](10, _Retry.write(https.TransportError, 0) as U64)
    h.assert_eq[U64](10, _Retry.write(git.StaleRef, 0) as U64)
    h.assert_eq[U64](160, _Retry.write(git.Rejected, 4) as U64)
    h.assert_is[None](None, _Retry.write(git.Rejected, 5) as None)
    h.assert_is[None](None, _Retry.write(git.UnknownOutcome, 0) as None)
    h.assert_eq[U16](4, _Retry.verify(git.MissingObject, 2) as U16)
    h.assert_true(_Retry.verify(true, 4) as Bool)
    h.assert_false(_Retry.verify(false, 4) as Bool)
    h.assert_false(_Retry.verify(git.MissingObject, 64) as Bool)

class \nodoc\ iso _TestLimits is UnitTest
  fun name(): String => "notes/limits"

  fun apply(h: TestHelper) ? =>
    let input = _Notes(8)
    h.assert_is[None](None, input.append("a   ") as None)
    h.assert_is[None](None, input.append("a   ") as None)
    h.assert_eq[String](
      "Release notes exceed the input limit.", input.append(" ") as String)
    h.assert_eq[String]("a\n\na\n\n", input.finish())
    let output = _Notes(7)
    h.assert_is[None](None, output.append("old\n", true) as None)
    h.assert_is[None](None, output.append("a") as None)
    h.assert_eq[String](
      "Release notes exceed the output limit.", output.append("") as String)
    h.assert_eq[String]("old\na\n\n", output.finish())

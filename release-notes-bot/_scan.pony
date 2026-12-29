use "collections"
use "files"
use "promises"
use "time"
use gh = "github_rest_api"
use req = "github_rest_api/request"

type _FilePage is (gh.PaginatedList[gh.CommitFile] | req.RequestError)

actor _Scan
  let _env: Env
  let _event: _Event
  let _creds: req.Credentials
  let _roots: FilePath
  embed _seen: Set[String] = Set[String]
  var _paths: Array[String] iso = recover iso Array[String] end
  var _index: USize = 0

  new create(
    env: Env,
    event: _Event,
    creds: req.Credentials,
    roots: FilePath)
  =>
    _env = env
    _event = event
    _creds = creds
    _roots = roots
    _next(0)

  be _next(failures: U64) =>
    try
      let sha = _event.commits(_index)?
      let scan: _Scan tag = this
      gh.GetCommit(_event.owner, _event.repo, sha, _creds)
        .next[None](scan~_commit(sha, failures))
    else
      let paths: Array[String] val = _paths = recover iso Array[String] end
      if paths.size() == 0 then
        _env.out.print("No new release notes.")
      else
        _Lookup(_env, _event, _creds, _roots, paths).start()
      end
    end

  be _commit(sha: String, failures: U64, result: gh.CommitOrError) =>
    match \exhaustive\ result
    | let commit: gh.Commit =>
      if commit.sha != sha then
        _Fail(_env, "Expected commit " + sha + " from GitHub.")
        return
      end
      _page(sha, failures, commit.files)
    | let err: req.RequestError => _retry(sha, failures, err)
    end

  be _page(sha: String, failures: U64, result: _FilePage) =>
    match \exhaustive\ result
    | let page: gh.PaginatedList[gh.CommitFile] =>
      for file in page.results.values() do
        let path = file.filename
        if (file.status == "added") and _NotePath(path) and
          not _seen.contains(path)
        then
          _seen.set(path)
          _paths.push(path)
        end
      end
      match page.next_page()
      | let next: Promise[_FilePage] =>
        let scan: _Scan tag = this
        next.next[None](scan~_page(sha, failures))
      else
        _index = _index + 1
        _next(0)
      end
    | let err: req.RequestError => _retry(sha, failures, err)
    end

  fun _retry(sha: String, failures: U64, err: req.RequestError) =>
    let reason: String = "Cannot list files for " + sha + ". " + _Reason(err)
    match _Retry.lookup(err, failures, Time.now()._1)
    | let seconds: U64 =>
      _After(
        _env,
        reason,
        seconds,
        {()(scan: _Scan tag = this) => scan._next(failures + 1) } val)
    else
      _Fail(_env, reason)
    end

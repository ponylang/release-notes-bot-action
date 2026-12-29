use "cli"
use "files"
use "promises"
use "time"
use gh = "github_rest_api"
use req = "github_rest_api/request"
use git = "git"
use https = "git/https"

type _Page is (gh.PaginatedList[gh.PullRequest] | req.RequestError)

class val _Lookup
  let _env: Env
  let _event: _Event
  let _creds: req.Credentials
  let _roots: FilePath
  let _paths: Array[String] val

  new val create(
    env: Env,
    event: _Event,
    creds: req.Credentials,
    roots: FilePath,
    paths: Array[String] val)
  =>
    _env = env
    _event = event
    _creds = creds
    _roots = roots
    _paths = paths

  fun val start(misses: U64 = 0, failures: U64 = 0) =>
    gh.GetCommitPullRequests(_event.owner, _event.repo, _event.sha, _creds)
      .next[None](this~_page(misses, failures))

  fun val _page(misses: U64, failures: U64, result: _Page) =>
    match \exhaustive\ result
    | let page: gh.PaginatedList[gh.PullRequest] =>
      for pr in page.results.values() do
        if _event.matches(pr.base.reference, pr.merged_at) then
          _found(pr)
          return
        end
      end
      match page.next_page()
      | let next: Promise[_Page] =>
        next.next[None](this~_page(misses, failures))
      else
        if misses < 2 then
          _After(
            _env,
            "No merged PR yet.",
            15 * (misses + 1),
            {()(lookup = this) => lookup.start(misses + 1) } val)
        else
          _Fail(_env, "The push adds release notes but has no merged PR.")
        end
      end
    | let err: req.RequestError =>
      let reason: String =
        "Cannot list PRs for " + _event.sha + ". " + _Reason(err)
      match _Retry.lookup(err, failures, Time.now()._1)
      | let seconds: U64 =>
        _After(
          _env,
          reason,
          seconds,
          {()(lookup = this) => lookup.start(misses, failures + 1) } val)
      else
        _Fail(_env, reason)
      end
    end

  fun _found(pr: gh.PullRequest) =>
    var keep = false
    for label in pr.labels.values() do
      if _ChangelogLabel(label.name) then keep = true end
    end
    let change = _Change(pr.number, keep, _paths, _event.sha)

    let vars = EnvVars(_env.vars)
    let author =
      try
        git.Signature(
          vars("INPUT_GIT_USER_NAME")?,
          vars("INPUT_GIT_USER_EMAIL")?,
          Time.now()._1.u64())?
      else
        _Fail(_env, "Check INPUT_GIT_USER_NAME and INPUT_GIT_USER_EMAIL.")
        return
      end
    try
      let token = _creds.token as req.GitHubToken
      let basic = https.Basic("x-access-token", token())?
      let path: String = "/" + _event.owner + "/" + _event.repo + ".git"
      let server =
        https.Server(
          _creds.auth, "github.com", path
          where credentials = basic, roots = _roots)?
      _Writer(_env, server, "refs/heads/" + _event.branch, author, change)
    else
      _Fail(_env, "Cannot configure Git HTTPS for the repository.")
    end

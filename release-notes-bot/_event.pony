use "json"
use git = "git"

class val _Event
  let owner: String
  let repo: String
  let sha: String
  let branch: String
  let commits: Array[String] val

  new val parse(data: String) ? =>
    let event = JSONNav(JSONParser.parse(data) as JSONValue)
    let parts = event("repository")("full_name").as_string()?.split_by("/")
    if parts.size() != 2 then error end
    owner = parts(0)?
    repo = parts(1)?
    let head = event("head_commit")
    sha = git.ObjectId.from_hex(head("id").as_string()?)?.hex
    let ids = recover iso Array[String] end
    for item in event("commits").as_array()?.values() do
      ids.push(git.ObjectId.from_hex(JSONNav(item)("id").as_string()?)?.hex)
    end
    commits = consume ids
    let reference = event("ref").as_string()?
    branch =
      if reference.at("refs/heads/") then
        reference.trim("refs/heads/".size())
      else
        reference
      end
    if (owner == "") or (repo == "") or (branch == "") then error end

  fun matches(base: String, merged_at: (String | None)): Bool =>
    (base == branch) and (merged_at isnt None)

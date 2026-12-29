use "collections"
use git = "git"

class _NoteFiles
  let _snapshot: git.Snapshot
  let _history: Array[git.ObjectId] val
  embed _dirs: Map[String, Map[String, git.Entry]] =
    Map[String, Map[String, git.Entry]]

  new create(snapshot: git.Snapshot, history: Array[git.ObjectId] val) =>
    _snapshot = snapshot
    _history = history

  fun ref destination(path: String): (String | git.GitError) =>
    match \exhaustive\ _entry(path.split("/"))
    | let entry: git.Entry => _snapshot.blob(entry)
    | let err: git.GitError => err
    end

  fun ref source(path: String): (git.Entry | git.GitError) =>
    let parts: Array[String] val = path.split("/")
    let current =
      match \exhaustive\ _entry(parts)
      | let entry: git.Entry => entry
      | let err: git.GitError => return err
      end
    for root in _history.values() do
      match _entry(parts, root)
      | let old: git.Entry if
        (old.mode == current.mode) and (old.id.hex == current.id.hex) =>
        None
      else
        return git.Conflict
      end
    end
    current

  fun ref read(path: String, entry: git.Entry): (String | git.GitError) =>
    if entry.mode != "120000" then return _snapshot.blob(entry) end
    match \exhaustive\ _snapshot.read_object(entry.id)
    | let obj: git.GitObject =>
      if obj.kind isnt git.BlobKind then return git.InvalidData end
      let resolved =
        try _resolve(path, obj.body)?
        else return git.InvalidRequest
        end
      let path' =
        match resolved
        | let name: String => name
        else return git.Conflict
        end
      match \exhaustive\ source(path')
      | let target: git.Entry => _snapshot.blob(target)
      | let err: git.GitError => err
      end
    | let err: git.GitError => err
    end

  fun ref _resolve(path: String, target: String): (String | git.Conflict) ? =>
    // Resolve the target relative to the directory containing the link.
    if (target.size() == 0) or (target.size() > 4096) then error end
    if target.contains("\x00") then error end
    let steps: Array[String] val = target.split("/")
    if steps.size() > 64 then error end
    let parts: Array[String] = path.split("/")
    parts.pop()?
    for (i, step) in steps.pairs() do
      if step == "" then error end
      if (i + 1) == steps.size() then
        if (step == ".") or (step == "..") then error end
        parts.push(step)
      elseif step == ".." then
        // A directory before ".." must exist in every snapshot even
        // though the resolved path omits it.
        if (_entry(parts) as git.Entry).mode != "40000" then error end
        for tree in _history.values() do
          match _entry(parts, tree)
          | let old: git.Entry if old.mode == "40000" => None
          else return git.Conflict
          end
        end
        parts.pop()?
      elseif step != "." then
        parts.push(step)
      end
      if parts.size() > 64 then error end
    end
    let resolved: String = "/".join(parts.values())
    if (resolved.size() > 4096) or (resolved == "") then error end
    resolved

  fun ref _entry(parts: Array[String] box, root: (git.ObjectId | None) = None)
    : (git.Entry | git.GitError)
  =>
    // Repeated path lookups would reparse shared ancestors before the
    // actor can reclaim them.
    var tree = root
    try
      for (i, part) in parts.pairs() do
        let key =
          match tree
          | let id: git.ObjectId => id.hex
          else ""
          end
        if not _dirs.contains(key) then
          match \exhaustive\ _entries(tree)
          | let entries: Array[git.Entry] val =>
            let files = Map[String, git.Entry](entries.size())
            for entry in entries.values() do files(entry.name) = entry end
            _dirs(key) = files
          | let err: git.GitError => return err
          end
        end
        let entry = _dirs(key)?(part)?
        if (i + 1) == parts.size() then return entry end
        if entry.mode != "40000" then return git.InvalidRequest end
        tree = entry.id
      end
    end
    git.MissingPath

  fun _entries(tree: (git.ObjectId | None))
    : (Array[git.Entry] val | git.GitError)
  =>
    match tree
    | let id: git.ObjectId =>
      match \exhaustive\ _snapshot.read_object(id)
      | let obj: git.GitObject =>
        match obj.parse()
        | let entries: Array[git.Entry] val => entries
        else git.InvalidData
        end
      | let err: git.GitError => err
      end
    else _snapshot.entries()
    end

use git = "git"

primitive _ChangelogLabel
  fun apply(name: String): Bool =>
    (name == "changelog - added") or (name == "changelog - changed") or
      (name == "changelog - fixed")

primitive _NotePath
  fun apply(path: String): Bool =>
    try
      let slash = path.rfind("/")?.usize()
      if not path.at(".release-notes/") then return false end
      if path.at("/", -1) then return false end
      // Python's $ anchor also matches before a single final newline.
      let stop = if path.at("\n", -1) then path.size() - 1 else path.size() end
      let name = path.trim(slash + 1, stop)
      if name == "next-release.md" then return false end
      if not name.at(".md", -3) then return true end
      var dots: USize = 0
      var digit = false
      for ch in name.trim(0, name.size() - 3).runes() do
        if _decimal(ch) then
          digit = true
        elseif (ch == '.') and digit then
          dots = dots + 1
          digit = false
        else
          return true
        end
      end
      (dots != 2) or not digit
    else
      false
    end

  fun _decimal(ch: U32): Bool =>
    if ch < 128 then return (ch >= '0') and (ch <= '9') end
    // Version numbers can contain Unicode decimal digits.
    // Each Unicode 15.0 decimal block starts at its zero and has ten digits.
    for zero in
      [ as U32: 0x660; 0x6f0; 0x7c0; 0x966; 0x9e6; 0xa66; 0xae6
        0xb66; 0xbe6; 0xc66; 0xce6; 0xd66; 0xde6; 0xe50
        0xed0; 0xf20; 0x1040; 0x1090; 0x17e0; 0x1810; 0x1946
        0x19d0; 0x1a80; 0x1a90; 0x1b50; 0x1bb0; 0x1c40; 0x1c50
        0xa620; 0xa8d0; 0xa900; 0xa9d0; 0xa9f0; 0xaa50; 0xabf0
        0xff10; 0x104a0; 0x10d30; 0x11066; 0x110f0; 0x11136; 0x111d0
        0x112f0; 0x11450; 0x114d0; 0x11650; 0x116c0; 0x11730; 0x118e0
        0x11950; 0x11c50; 0x11d50; 0x11da0; 0x11f50; 0x16a60; 0x16ac0
        0x16b50; 0x1d7ce; 0x1d7d8; 0x1d7e2; 0x1d7ec; 0x1d7f6; 0x1e140
        0x1e2f0; 0x1e4f0; 0x1e950; 0x1fbf0].values()
    do
      if (ch >= zero) and (ch < (zero + 10)) then return true end
    end
    false

primitive _NoteText
  fun apply(bytes: String): String ? =>
    let text = recover iso String(bytes.size()) end
    var pos: USize = 0
    var start: USize = 0
    while pos < bytes.size() do
      (let ch, let len) = bytes.utf32(pos.isize())?
      if (ch == 0xFFFD) and (len == 1) then error end
      if ch == '\r' then
        text .> append(bytes, start, pos - start) .> push('\n')
        if bytes.at("\n", pos.isize() + 1) then pos = pos + 1 end
        start = pos + 1
      end
      pos = pos + len.usize()
    end
    text.append(bytes, start)
    // Match the whitespace that Python's str.rstrip removes.
    text.rstrip(
      " \t\n\v\f\r\x1c\x1d\x1e\x1f\u0085\u00a0\u1680\u2000\u2001" +
      "\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a" +
      "\u2028\u2029\u202f\u205f\u3000")
    consume text

class _Notes
  var _out: String iso = recover iso String end
  let _limit: USize
  var _left: USize

  new create(limit: USize = 67_108_864) =>
    _limit = limit
    _left = limit

  fun ref append(bytes: String, existing: Bool = false): (None | String) =>
    // Count each path even if several files share one Git blob.
    if bytes.size() > _left then
      return "Release notes exceed the input limit."
    end
    _left = _left - bytes.size()
    if existing then
      _out.append(bytes)
      return None
    end
    let note =
      try _NoteText(bytes)?
      else return "A release note contains invalid UTF-8."
      end
    if (note.size() + 2) > (_limit - _out.size()) then
      return "Release notes exceed the output limit."
    end
    _out .> append(note) .> append("\n\n")
    None

  fun ref finish(): String => _out = recover iso String end

class val _Change
  let _number: I64
  let _publish: Bool
  let _paths: Array[String] val
  let _head: String

  new val create(
    number: I64,
    publish: Bool,
    paths: Array[String] val,
    head: String)
  =>
    _number = number
    _publish = publish
    _paths = paths
    _head = head

  fun apply(snapshot: git.Snapshot, author: git.Signature, depth: U16)
    : (git.Update | git.GitError | String | U16)
  =>
    let history =
      match \exhaustive\ _History(snapshot, _head, depth)
      | let trees: Array[git.ObjectId] val => trees
      | let more: U16 => return more
      | let reason: String => return reason
      | let err: git.GitError => return err
      end
    let files = _NoteFiles(snapshot, history)
    let edits = Array[git.Edit]
    let destination = ".release-notes/next-release.md"
    let notes = _Notes
    if _publish then
      match \exhaustive\ files.destination(destination)
      | let old: String =>
        match notes.append(old, true)
        | let reason: String => return reason
        end
      | git.MissingPath => None
      | let err: git.GitError => return err
      end
    end
    for path in _paths.values() do
      let entry =
        match \exhaustive\ files.source(path)
        | let item: git.Entry => item
        | let err: git.GitError => return err
        end
      if entry.mode == "120000" then
        edits.push(git.Remove.symlink(path))
      else
        edits.push(git.Remove(path))
      end
      if _publish then
        match \exhaustive\ files.read(path, entry)
        | let bytes: String =>
          match notes.append(bytes)
          | let reason: String => return reason
          end
        | git.Conflict => return git.Conflict
        | let err: git.GitError =>
          if entry.mode == "120000" then
            return "Cannot read a release note link. Use a relative link " +
              "to a regular file in the repository."
          end
          return err
        end
      end
    end
    let suffix: String = _number.string() + "\n"
    if _publish then
      edits.push(git.Put(destination, notes.finish()))
      snapshot.edit(edits, author, "Update release notes for PR #" + suffix)
    else
      snapshot.edit(
        edits, author, "Remove release notes from changelog labelless PR #" +
        suffix)
    end

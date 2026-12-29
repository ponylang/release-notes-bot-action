use git = "git"

primitive _History
  fun apply(snapshot: git.Snapshot, head: String, depth: U16)
    : (Array[git.ObjectId] val | U16 | String | git.GitError)
  =>
    if snapshot.commit.hex == head then
      return recover val Array[git.ObjectId] end
    end
    // Include every intervening tree. A removed note can return with the
    // same bytes before a delayed workflow runs.
    match \exhaustive\ snapshot.first_parent_log(depth.usize())
    | let log: Array[git.CommitInfo] val =>
      let trees = recover iso Array[git.ObjectId] end
      for commit in log.values() do
        if commit.id.hex != snapshot.commit.hex then trees.push(commit.tree) end
        if commit.id.hex == head then return consume trees end
        if commit.parents.size() == 0 then
          return "The push commit is absent from first-parent history."
        end
      end
    | git.MissingObject => None
    | let err: git.GitError => return err
    end
    if depth < 64 then
      depth * 2
    else
      "Cannot verify the push commit in the last 64 first-parent commits."
    end

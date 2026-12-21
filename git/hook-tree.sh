# Runs a pre-commit framework hook ($1) over the index alone, in a worktree of its own, so unstaged edits in
# the checkout (another agent's, in a shared one) are neither checked nor stashed; then carries the
# hooks' fixes back, into the index and into whichever working files they apply to cleanly.
hook=$(realpath "$1")
shift
args=()
for a in "$@"; do
  if [[ -f $a ]]; then args+=("$(realpath "$a")"); else args+=("$a"); fi # the message file of commit-msg / prepare-commit-msg
done
top=$(git rev-parse --show-toplevel)
cd "$top"
export V_FLAKES_HOOK_TREE=1 V_FLAKES_HOOK_ORIGIN=$top
staged=$(git write-tree)
if ! head=$(git rev-parse -q --verify HEAD); then
  exec "$hook" "${args[@]}" # unborn branch: nothing tracked yet, so no unstaged edits to protect
fi
index=${GIT_INDEX_FILE-} # git commit's: index.lock, or a temporary one for commit -a / commit <paths>
git_dir=$(git rev-parse --absolute-git-dir)
unset GIT_INDEX_FILE GIT_DIR GIT_WORK_TREE
tree=$git_dir/v_flakes-hook-tree # under .git, so cargo also reads the main checkout's .cargo/config.toml: its local [patch]
exec 9>"$tree.lock"
flock 9
tgit() { git -C "$tree" "$@"; }

[[ -e $tree/.git ]] || git worktree add -q --detach --no-checkout "$tree" "$head"
tgit update-ref --no-deref HEAD "$head"
GIT_LFS_SKIP_SMUDGE=1 tgit read-tree --reset -u "$staged"
tgit clean -fdq
tree_git=$(tgit rev-parse --absolute-git-dir)
for f in MERGE_HEAD MERGE_MSG; do # pre-commit checks only the conflicted files of a merge
  if [[ -e $git_dir/$f ]]; then cp "$git_dir/$f" "$tree_git/$f"; else rm -f "$tree_git/$f"; fi
done
links=(.pre-commit-config.yaml)
while IFS= read -r -d '' d; do
  [[ $d == node_modules/ || $d == */node_modules/ || $d == _.* || $d == */_.* ]] && links+=("${d%/}") # `_.*`: local-only files (_.siblings-local.json) a hook reads
done < <(git ls-files -z -o -i --exclude-standard --directory)
path_re="(^|[^[:alnum:]_-])path[[:space:]]*=[[:space:]]*[\"']([^\"']+)[\"']" # shortcut: one `path =` per line, as cargo's own formatting writes them
while IFS= read -r -d '' m; do # the ignored path dependencies a staged manifest names (a generated `.tb-client`): cargo fails on the whole workspace without them
  while IFS= read -r line; do
    [[ $line =~ $path_re ]] || continue
    p=$(realpath -ms --relative-to="$tree" "$tree/$(dirname "$m")/${BASH_REMATCH[2]}")
    [[ $p != ../* && $p != .. && ! -e $tree/$p ]] || continue
    while [[ ! -e $tree/$(dirname "$p") ]]; do p=$(dirname "$p"); done
    [[ -e $top/$p ]] && git check-ignore -q -- "$p" && links+=("$p")
  done < "$tree/$m"
done < <(tgit ls-files -z -- ':(glob)**/Cargo.toml')
excludes=()
for l in "${links[@]}"; do
  [[ -d $tree/$(dirname "$l") ]] || continue
  ln -sfn "$top/$l" "$tree/$l"
  tgit check-ignore -q -- "$l" || excludes+=(":(exclude,literal)$l") # naming an ignored path fails git add
done

status=0
(cd "$tree" && "$hook" "${args[@]}") 9>&- || status=$? # 9>&-: a hook's detached child would hold the lock

fixed=$(tgit write-tree)
worked_index=$tree_git/index.worked
cp "$tree_git/index" "$worked_index"
GIT_INDEX_FILE=$worked_index tgit add -A -- . "${excludes[@]}"
worked=$(GIT_INDEX_FILE=$worked_index tgit write-tree)

clean=() overlapped=() blocked=()
while IFS= read -r -d '' p; do
  if git --literal-pathspecs diff-tree -r -p --binary "$staged" "$worked" -- "$p" | git apply --check --whitespace=nowarn 2>/dev/null; then
    clean+=("$p")
  else
    overlapped+=("$p")
    [[ -z $(git --literal-pathspecs diff-tree -r --name-only "$staged" "$fixed" -- "$p") ]] || blocked+=("$p")
  fi
done < <(git diff-tree -r -z --name-only "$staged" "$worked")

if ((status == 0 && ${#blocked[@]})); then
  printf 'v_flakes pre-commit: the hooks changed what is staged of these files, and their change overlaps unstaged edits in them; nothing was changed:\n' >&2
  printf '\t%s\n' "${blocked[@]}" >&2
  exit 1
fi
if ((${#clean[@]})); then
  git --literal-pathspecs diff-tree -r -p --binary "$staged" "$worked" -- "${clean[@]}" | git apply --whitespace=nowarn
fi
if ((${#overlapped[@]})); then
  printf 'v_flakes pre-commit: the hooks change these files where they have unstaged edits; left as they are:\n' >&2
  printf '\t%s\n' "${overlapped[@]}" >&2
fi
if ((status == 0)) && [[ $fixed != "$staged" ]]; then
  [[ -z $index ]] || export GIT_INDEX_FILE=$index
  git diff-tree -r -p --binary "$staged" "$fixed" | git apply --cached --whitespace=nowarn
fi
exit "$status"

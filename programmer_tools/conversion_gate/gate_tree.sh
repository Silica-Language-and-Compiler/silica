#!/usr/bin/env bash
# Create, reset and remove the scratch worktree a gate run uses. The real tree is never modified.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage:
  gate_tree.sh create DIR [--commit REF]      git worktree add --detach DIR REF (default HEAD of the repository
                                              holding these scripts) and mark it as a gate scratch tree
  gate_tree.sh reset  DIR [--commit REF]      discard everything untracked/ignored and every edit; with --commit,
                                              check REF out first (goldens installed earlier are lost: reinstall)
  gate_tree.sh remove DIR                     git worktree remove --force DIR (only a marked scratch tree)
Uncommitted changes of the real tree are NOT in the scratch tree: commit them first.
USAGE
    exit 2
}

[ $# -ge 2 ] || usage
cmd=$1; dir=$2; shift 2
commit=HEAD
while [ $# -gt 0 ]; do
    case "$1" in
        --commit) commit=${2:?--commit needs a ref}; shift 2 ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
done

case "$cmd" in
    create)
        [ ! -e "$dir" ] || gate_die "$dir already exists"
        mkdir -p "$(dirname "$dir")"
        git -C "$SELF_REPO" worktree add --detach "$dir" "$commit" >/dev/null
        gd=$(gate_tree_gitdir "$dir")
        printf 'created %s for commit %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(git -C "$dir" rev-parse HEAD)" > "$gd/conversion_gate_scratch"
        gate_info "scratch worktree $dir at $(git -C "$dir" rev-parse --short=10 HEAD)"
        ;;
    reset)
        gate_tree_check "$dir"
        if [ "$commit" != HEAD ]; then
            git -C "$dir" checkout -q -f --detach "$commit"
        else
            git -C "$dir" checkout -q -f -- .
        fi
        git -C "$dir" clean -fdxq
        gate_info "reset $dir to $(git -C "$dir" rev-parse --short=10 HEAD)"
        ;;
    remove)
        gate_tree_check "$dir"
        git -C "$SELF_REPO" worktree remove --force "$dir"
        git -C "$SELF_REPO" worktree prune
        gate_info "removed $dir"
        ;;
    *) usage ;;
esac

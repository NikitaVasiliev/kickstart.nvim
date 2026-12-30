#!/usr/bin/env bash
# USER OVERRIDE of revdiff-planning's launcher: every plan Claude finishes
# (ExitPlanMode) opens in a Neovim tmux popup, and what you do there goes back
# to Claude as the reason the plan was refused.
#
#   launch-plan-review.sh <plan>        first round
#   launch-plan-review.sh <new> <old>   later rounds: nvim diff against the last one
#
# Stdout, both optional: annotation blocks from the `revdiff_review` nvim plugin
# (<leader>rc / <leader>rf), then a diff of any edits saved with :w.
# Empty stdout = no feedback, Claude shows its normal approval prompt.
# Non-zero exit (:cq, no attached tmux client) = not reviewed, same prompt.
set -euo pipefail

plan=$1 old=${2:-}
[ -n "${TMUX:-}" ] || { echo "plan review needs Claude to run inside tmux" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/plan-review-XXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$plan" "$work/before.md"
: >"$work/notes"

cmd=(/usr/bin/env "REVDIFF_REVIEW_OUTPUT=$work/notes" nvim)
[ -z "$old" ] || cmd+=(-d)
cmd+=("$plan")
[ -z "$old" ] || cmd+=("$old")

tmux display-popup ${TMUX_PANE:+-t "$TMUX_PANE"} -E -d "$PWD" \
	-w "${REVDIFF_POPUP_WIDTH:-90%}" -h "${REVDIFF_POPUP_HEIGHT:-90%}" \
	-T " plan: ${PWD##*/} " -- "${cmd[@]}" >&2

# quote the annotated line under each header, so Claude need not count lines
awk 'NR == FNR { line[FNR] = $0; next }
	{ print }
	match($0, /^## .*:[0-9]+ \(line\)$/) {
		n = $0; sub(/ \(line\)$/, "", n); sub(/.*:/, "", n); print "> " line[n]
	}' "$plan" "$work/notes"

if ! cmp -s "$work/before.md" "$plan"; then
	echo "The user also edited the plan directly. Keep these edits:"
	diff -u --label before --label edited "$work/before.md" "$plan" || true
fi

# 2026-12-11: Coach conversation centres in its pane, across the fold

**Decision:** On iPhone Duo's open display the Coach conversation (transcript, notices and composer) is centred in the space beside the thread list, with the same 24 pt edges as before. It no longer starts after the hinge when the list is narrower than the left page or hidden (`ChatLayoutRules.columnStart` is gone).

**Rationale:** With the list dragged narrower than the left page, the conversation sat on the right page only, leaving empty space between the list and the fold and a narrow composer pushed to the right. George compared it with Claude's and T3 Code's apps, which centre the conversation in the pane and run the composer across the crease, and asked for that.

**Supersedes:** the hinge-avoiding column start in the conversation (the 2026-11-15 sidebar decision already allowed the conversation to span the fold when the list is hidden).

**References:** PR #818 (composer at 48 pt), `apps/ios/Sources/ChatView.swift`.

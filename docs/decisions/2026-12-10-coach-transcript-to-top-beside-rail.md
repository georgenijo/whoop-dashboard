# Beside the side rail, the Coach transcript runs to the top edge with no name band

**Date:** 2026-12-10

**Decision:** Beside iPhone Duo's side rail (and at regular width off iPad), the Coach conversation no longer draws its own pinned header (the conversation's name in a canvas band with a fade beneath). The transcript starts 12 pt from the top (`transcriptTopBesideRail`; phones keep 28 pt under their bar) and scrolls cleanly to the top edge, as Claude's iOS app does on the same device. The name is still the navigation title for the system (accessibility, app switcher) and is shown in the thread list; a phone's top bar still draws it.

**Rationale:** The band took about 60 pt of the screen (35 pt band + 24 pt fade). An unnamed conversation kept the band empty from its first question onward (#792, "so the name arriving moves nothing"), so the first question sat well below the top and replies faded out under blank canvas. George compared it against Claude's app and asked for the whole height to be usable. This supersedes #792's page header beside the rail.

**Status:** active

**References:** `apps/ios/Sources/ChatView.swift` (`TranscriptUnderBar`, `ConversationBarTitle`), #792

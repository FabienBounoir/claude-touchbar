// DFRSupport.m
#import "DFRSupport.h"

void ClaudePresentTouchBar(NSTouchBar *bar, NSString *trayIdentifier) {
    // Keep the bar visible and front-most with a close box.
    DFRSystemModalShowsCloseBoxWhenFrontMost(YES);
    if (@available(macOS 10.14, *)) {
        [NSTouchBar presentSystemModalTouchBar:bar systemTrayItemIdentifier:trayIdentifier];
    }
}

void ClaudeDismissTouchBar(NSTouchBar *bar) {
    if (@available(macOS 10.14, *)) {
        [NSTouchBar dismissSystemModalTouchBar:bar];
    }
}

void ClaudeRegisterTrayPresence(NSString *identifier) {
    DFRElementSetControlStripPresenceForIdentifier(identifier, YES);
}

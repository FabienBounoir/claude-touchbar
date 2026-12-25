// DFRSupport.m
#import "DFRSupport.h"

// Private DFRFoundation functions.
extern void DFRElementSetControlStripPresenceForIdentifier(NSTouchBarItemIdentifier identifier, BOOL present);

// Private AppKit methods, declared so we can call them.
@interface NSTouchBarItem (DFRPrivate)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

@interface NSTouchBar (DFRPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar
                         placement:(long long)placement
          systemTrayItemIdentifier:(nullable NSTouchBarItemIdentifier)identifier;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)touchBar;
@end

void ClaudeAddTrayItem(NSTouchBarItem *item) {
    // Remove first: after a wake the Control Strip may have dropped the item,
    // and adding an already-registered one is a no-op.
    [NSTouchBarItem removeSystemTrayItem:item];
    [NSTouchBarItem addSystemTrayItem:item];
    DFRElementSetControlStripPresenceForIdentifier(item.identifier, YES);
}

void ClaudePresentTouchBar(NSTouchBar *bar, BOOL fullWidth, NSString *trayIdentifier) {
    // 0: next to the Control Strip, with a system close box. 1: whole bar, no
    // close box.
    [NSTouchBar presentSystemModalTouchBar:bar placement:fullWidth ? 1 : 0 systemTrayItemIdentifier:trayIdentifier];
}

void ClaudeDismissTouchBar(NSTouchBar *bar) {
    [NSTouchBar dismissSystemModalTouchBar:bar];
}

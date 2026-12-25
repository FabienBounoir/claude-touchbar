// DFRSupport.h
//
// Thin Objective-C bridge over the private Touch Bar SPI so the Swift app can
// present a Touch Bar system-wide (without owning the key window) and keep a
// button in the Control Strip.

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Put `item` in the Control Strip (the always-visible right-hand area).
void ClaudeAddTrayItem(NSTouchBarItem *item);
void ClaudePresentTouchBar(NSTouchBar *bar, BOOL fullWidth, NSString *trayIdentifier);
void ClaudeDismissTouchBar(NSTouchBar *bar);

NS_ASSUME_NONNULL_END

// DFRSupport.h
//
// Thin Objective-C bridge over the private Touch Bar SPI so the Swift app can
// present a Touch Bar system-wide (without owning the key window). These
// symbols live in AppKit / the DFRFoundation private framework. The ObjC
// method calls resolve via objc_msgSend at runtime, and the two C functions
// are satisfied by linking DFRFoundation (see Package.swift).

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// ── Private C functions from DFRFoundation ───────────────────────────────
extern void DFRSystemModalShowsCloseBoxWhenFrontMost(BOOL show);
extern void DFRElementSetControlStripPresenceForIdentifier(NSTouchBarItemIdentifier identifier, BOOL present);

// ── Private AppKit methods (declared so we can call them) ────────────────
@interface NSTouchBarItem (DFRPrivate)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

@interface NSTouchBar (DFRPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar
          systemTrayItemIdentifier:(nullable NSTouchBarItemIdentifier)identifier;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)touchBar;
@end

// ── Swift-friendly wrappers ──────────────────────────────────────────────
void ClaudePresentTouchBar(NSTouchBar *bar, NSString *_Nullable trayIdentifier);
void ClaudeDismissTouchBar(NSTouchBar *bar);
void ClaudeRegisterTrayPresence(NSString *identifier);

NS_ASSUME_NONNULL_END

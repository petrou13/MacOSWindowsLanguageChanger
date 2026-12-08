#import "../Sources/Engine.h"
#import "../Sources/RDPKeys.h"
#import <Cocoa/Cocoa.h>
#include <assert.h>
@interface LanguageEngine (TestEntry)
- (CGEventRef)remapRDP:(CGEventType)type event:(CGEventRef)event;
- (void)observeFlags:(CGEventType)type event:(CGEventRef)event;
- (void)observePointer:(CGEventType)type event:(CGEventRef)event;
@end
@interface TestEngine : LanguageEngine
@property NSMutableArray<NSDictionary *> *sent;
@property BOOL foreground;
@property BOOL allowed;
@property NSUInteger monitoringUpdates;
@end
@implementation TestEngine
- (void)updateMonitoring { self.monitoringUpdates++; }
- (BOOL)isRDPTargetForeground { return self.foreground; }
- (BOOL)rdpPermissionGranted { return self.allowed; }
- (void)frontChanged {} // Never install a real global tap in tests.
- (void)postRDPEvent:(CGEventRef)event {
    [self.sent addObject:@{@"type":@(CGEventGetType(event)),@"flags":@(WSRDPPostedFlags(CGEventGetFlags(event),0)),@"code":@(CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode))}];
}
@end
static BOOL sendEvent(TestEngine *engine,CGEventType type,CGKeyCode code,CGEventFlags flags) {
    CGEventRef event=CGEventCreateKeyboardEvent(NULL,code,type!=kCGEventKeyUp);
    CGEventSetType(event,type); CGEventSetFlags(event,WSRDPNormalize(flags));
    CGEventRef result=[engine remapRDP:type event:event];
    BOOL passed=result==event; CFRelease(event); return passed;
}
static void gesture(TestEngine *e) {
    sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
    sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
    sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand);
    sendEvent(e,kCGEventFlagsChanged,55,0);
}
int main(void) {
    @autoreleasepool {
        // Isolate preferences from the user's real application configuration.
        [NSUserDefaults.standardUserDefaults addSuiteNamed:@"local.mwlc.energy.tests"];
        TestEngine *e=[TestEngine new]; e.sent=[NSMutableArray new]; e.foreground=YES; e.allowed=YES;
        for(int i=0;i<10000;i++) {
            [e observePointer:kCGEventTapDisabledByUserInput event:NULL];
            [e observeFlags:kCGEventTapDisabledByUserInput event:NULL];
            [e remapRDP:kCGEventTapDisabledByUserInput event:NULL];
        }
        assert(e.monitoringUpdates==0); // Deliberate disables must never enter a recovery loop.
        e.enabled=YES; e.rdpRemapEnabled=NO; e.rdpShortcutsEnabled=NO;
        e.rdpLanguageEnabled=YES; e.rdpLanguageShortcut=0; e.rdpLanguageTarget=0;
        assert(sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand));
        assert(!sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift));
        assert(!sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand));
        assert(!sendEvent(e,kCGEventFlagsChanged,55,0));
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        BOOL altShift=NO;
        for(NSDictionary *event in e.sent) {
            CGEventFlags f=[event[@"flags"] unsignedLongLongValue];
            if((f & (kCGEventFlagMaskAlternate|kCGEventFlagMaskShift))==(kCGEventFlagMaskAlternate|kCGEventFlagMaskShift)) altShift=YES;
            assert([event[@"type"] intValue]==kCGEventFlagsChanged);
        }
        assert(altShift);
        assert(([e.sent.lastObject[@"flags"] unsignedLongLongValue] & (kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskShift))==0);
        // Letter shortcuts must cancel layout switching and restore their modifiers.
        [e.sent removeAllObjects];
        sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
        sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        assert(sendEvent(e,kCGEventKeyDown,0,kCGEventFlagMaskCommand|kCGEventFlagMaskShift));
        sendEvent(e,kCGEventKeyUp,0,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand);
        sendEvent(e,kCGEventFlagsChanged,55,0);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        // A key released during the gesture cancels switching even if its
        // press was outside the RDP client.
        sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
        sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        assert(sendEvent(e,kCGEventKeyUp,0,kCGEventFlagMaskCommand|kCGEventFlagMaskShift));
        sendEvent(e,kCGEventFlagsChanged,55,0);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        // Ordinary typing must cause zero synthetic events, including after a gesture.
        [e.sent removeAllObjects];
        for(int i=0;i<50000;i++) {
            assert(sendEvent(e,kCGEventKeyDown,0,0));
            assert(sendEvent(e,kCGEventKeyUp,0,0));
        }
        assert(e.sent.count==0);
        // Pointer cancellation, focus loss and denied access must not switch/send a target chord.
        [e setValue:@12345 forKey:@"rdpPID"];
        sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
        sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        CGEventRef click=CGEventCreate(NULL); CGEventSetFlags(click,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        [e observeFlags:kCGEventLeftMouseDown event:click]; CFRelease(click);
        sendEvent(e,kCGEventFlagsChanged,55,0);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        [e setValue:@0 forKey:@"rdpPID"];
        e.foreground=NO; [e.sent removeAllObjects]; gesture(e); assert(e.sent.count==0);
        e.foreground=YES; e.allowed=NO; gesture(e); assert(e.sent.count==0);
        e.allowed=YES; e.rdpRemapEnabled=YES;
        for(int i=0;i<3;i++) [e setRDPDestination:i source:i];
        for(int i=0;i<2;i++) {
            CGKeyCode key=i==0?0:3; // A and F, using the actual remapping callback.
            [e.sent removeAllObjects];
            sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
            assert(!sendEvent(e,kCGEventKeyDown,key,kCGEventFlagMaskCommand));
            NSDictionary *last=e.sent.lastObject;
            CGEventFlags wire=[last[@"flags"] unsignedLongLongValue];
            assert([last[@"code"] intValue]==key && (wire & kCGEventFlagMaskControl));
            assert((wire & 1) && (wire & kCGEventFlagMaskNonCoalesced) && !(wire & kCGEventFlagMaskCommand));
            sendEvent(e,kCGEventKeyUp,key,kCGEventFlagMaskCommand);
            sendEvent(e,kCGEventFlagsChanged,55,0);
        }
        // A configured Windows window-switch command retains reverse Shift and
        // cancels a pending Command+Shift language gesture before Tab is sent.
        [e configureRDPCommands:@[@{@"source":@{@"code":@48,@"flags":@(kCGEventFlagMaskCommand)},@"steps":@[@{@"code":@48,@"flags":@(kCGEventFlagMaskAlternate)}],@"reverse":@YES}]];
        e.rdpShortcutsEnabled=YES; [e.sent removeAllObjects];
        sendEvent(e,kCGEventFlagsChanged,55,kCGEventFlagMaskCommand);
        sendEvent(e,kCGEventFlagsChanged,56,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        assert(!sendEvent(e,kCGEventKeyDown,48,kCGEventFlagMaskCommand|kCGEventFlagMaskShift));
        CGEventFlags windowFlags=[e.sent.lastObject[@"flags"] unsignedLongLongValue];
        assert((windowFlags & (kCGEventFlagMaskAlternate|kCGEventFlagMaskShift))==(kCGEventFlagMaskAlternate|kCGEventFlagMaskShift));
        sendEvent(e,kCGEventKeyUp,48,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        sendEvent(e,kCGEventFlagsChanged,55,0);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        assert(([e.sent.lastObject[@"flags"] unsignedLongLongValue] & (kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskCommand|kCGEventFlagMaskShift))==0);
        [e setValue:@YES forKey:@"rdpWaitRelease"];
        assert(sendEvent(e,kCGEventKeyDown,0,kCGEventFlagMaskCommand));
        assert(sendEvent(e,kCGEventFlagsChanged,55,0));
        gesture(e);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==1);
        sendEvent(e,kCGEventKeyUp,0,0);
        gesture(e);
        assert([[e valueForKey:@"rdpLanguageSwitches"] unsignedIntegerValue]==2);
        puts("RDP engine integration passed: real callback routing, remote language, letter/pointer cancellation, 100,000 native events with zero reposts, focus and permission guards. No events injected.");
    }
}

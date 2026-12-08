#import "../Sources/Engine.h"
#import <Cocoa/Cocoa.h>
#import <time.h>
#import <objc/runtime.h>
#include <assert.h>

static NSUInteger keyQueries;
static int heldCode=-1;
bool WSMeasuredKeyState(CGEventSourceStateID state,CGKeyCode code) { keyQueries++; return code==heldCode; }
CGEventFlags WSMeasuredFlagsState(CGEventSourceStateID state) { return 0; }
bool WSMeasuredTapEnabled(CFMachPortRef tap) { return tap==(CFMachPortRef)(uintptr_t)1; }
void WSMeasuredTapEnable(CFMachPortRef tap,bool enable) {}
static void fakeTap(LanguageEngine *engine,const char *field,BOOL present) {
    Ivar ivar=class_getInstanceVariable(LanguageEngine.class,field);
    CFMachPortRef value=present?(CFMachPortRef)(uintptr_t)1:NULL;
    memcpy((char *)(__bridge void *)engine+ivar_getOffset(ivar),&value,sizeof(value));
}
@interface LanguageEngine (FocusTests)
- (void)workspaceActivated:(NSNotification *)notification;
- (void)applyFront:(NSRunningApplication *)front;
- (void)updateMonitoring;
- (void)observeFlags:(CGEventType)type event:(CGEventRef)event;
@end
@interface FakeApplication : NSRunningApplication
@property pid_t fakePID;
@property NSString *fakeID;
@end
@implementation FakeApplication
- (pid_t)processIdentifier { return self.fakePID; }
- (NSString *)bundleIdentifier { return self.fakeID; }
@end
@interface FocusEngine : LanguageEngine
@property NSRunningApplication *actual;
@property NSUInteger updates,sourceReads,notifications,remoteUpdates;
@end
@implementation FocusEngine
- (BOOL)permitted { return YES; }
- (NSRunningApplication *)currentApplication { return self.actual; }
- (void)frontChanged { [self applyFront:self.actual]; }
- (void)updateMonitoring { self.updates++; [super updateMonitoring]; }
- (void)updateRDPForFront:(NSRunningApplication *)app { self.remoteUpdates++; }
- (void)readSelectedSource { self.sourceReads++; }
- (void)createTaps {} // Never install a real listener or publish input in this test.
- (void)notify { self.notifications++; }
- (void)postRDPEvent:(CGEventRef)event { abort(); }
@end
static void drain(void) {
    __block BOOL done=NO;
    dispatch_async(dispatch_get_main_queue(),^{done=YES;});
    while(!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
}
static void activate(FocusEngine *e,NSRunningApplication *app) {
    [e workspaceActivated:[NSNotification notificationWithName:NSWorkspaceDidActivateApplicationNotification object:nil userInfo:@{NSWorkspaceApplicationKey:app}]];
}
static void flags(FocusEngine *e,CGEventFlags f) {
    CGEventRef event=CGEventCreateKeyboardEvent(NULL,55,true);
    CGEventSetFlags(event,f); [e observeFlags:kCGEventFlagsChanged event:event]; CFRelease(event);
}
int main(void) { @autoreleasepool {
    FocusEngine *e=[FocusEngine new];
    FakeApplication *a=[FakeApplication new]; a.fakePID=1001; a.fakeID=@"test.local";
    FakeApplication *b=[FakeApplication new]; b.fakePID=1002; b.fakeID=@"test.other";
    FakeApplication *r=[FakeApplication new]; r.fakePID=1003; r.fakeID=@"com.microsoft.rdc.macos";
    e.actual=a;
    keyQueries=0; NSUInteger before=e.updates;
    activate(e,a); drain();
#ifdef WS_BASELINE
    assert(e.updates-before==2); assert(keyQueries==236);
#else
    assert(e.updates-before==1); assert(keyQueries==0);
    // Reconciliation must not reset an already armed modifier-only gesture.
    e.actual=b; activate(e,b);
    flags(e,kCGEventFlagMaskShift); flags(e,kCGEventFlagMaskShift|kCGEventFlagMaskCommand);
    drain(); flags(e,kCGEventFlagMaskShift); flags(e,0); drain();
    assert([[e valueForKey:@"gestures"] unsignedIntegerValue]==1);
    // A phantom key in the global snapshot must not block a clean gesture.
    heldCode=0; e.actual=a; activate(e,a); drain();
    flags(e,kCGEventFlagMaskShift); flags(e,kCGEventFlagMaskShift|kCGEventFlagMaskCommand); flags(e,0); drain();
    assert([[e valueForKey:@"gestures"] unsignedIntegerValue]==2); heldCode=-1;
    // A real key released during the gesture still cancels it, even if its
    // press happened before focus entered this application.
    flags(e,kCGEventFlagMaskShift); flags(e,kCGEventFlagMaskShift|kCGEventFlagMaskCommand);
    CGEventRef release=CGEventCreateKeyboardEvent(NULL,0,false);
    [e observeFlags:kCGEventKeyUp event:release]; CFRelease(release);
    flags(e,0); drain();
    assert([[e valueForKey:@"gestures"] unsignedIntegerValue]==2);
    // The same live tap must remember a genuine press across local focus changes.
    fakeTap(e,"_flagsTap",YES);
    CGEventRef press=CGEventCreateKeyboardEvent(NULL,0,true);
    [e observeFlags:kCGEventKeyDown event:press]; CFRelease(press);
    e.actual=b; activate(e,b); drain();
    flags(e,kCGEventFlagMaskShift); flags(e,kCGEventFlagMaskShift|kCGEventFlagMaskCommand);
    flags(e,0); drain();
    assert([[e valueForKey:@"gestures"] unsignedIntegerValue]==2);
    release=CGEventCreateKeyboardEvent(NULL,0,false);
    [e observeFlags:kCGEventKeyUp event:release]; CFRelease(release);
    flags(e,kCGEventFlagMaskShift); flags(e,kCGEventFlagMaskShift|kCGEventFlagMaskCommand);
    flags(e,0); drain();
    assert([[e valueForKey:@"gestures"] unsignedIntegerValue]==3);
    fakeTap(e,"_flagsTap",NO);
    e.actual=a; activate(e,a); drain();
    // The notification and the settled foreground may disagree: reconcile it.
    e.actual=b; before=e.updates; activate(e,r); drain();
    assert(e.updates-before==2); assert([[e valueForKey:@"frontPID"] intValue]==1002);
    // With exclusion disabled, the just-created RDP tap still suppresses local
    // switching immediately, even before the workspace foreground cache settles.
    e.excludeRDP=NO; fakeTap(e,"_rdpTap",YES); e.actual=r; activate(e,r);
    assert([[e valueForKey:@"_remote"] boolValue]);
    fakeTap(e,"_rdpTap",NO); drain(); e.excludeRDP=YES; e.actual=b; activate(e,b); drain();
    // Repeated notifications for one PID must not repeat keyboard snapshots.
    keyQueries=0; before=e.updates;
    for(int i=0;i<1000;i++) activate(e,b);
    drain(); assert(e.updates==before); assert(keyQueries==0);
    // Stop cancels queued reconciliation; no input work may be restarted later.
    activate(e,b); [e stop]; before=e.updates; drain(); assert(e.updates==before);
#endif
    keyQueries=0; e.updates=0; e.sourceReads=0; [e setValue:@0 forKey:@"frontPID"];
    for(int i=0;i<1000;i++) { @autoreleasepool {
        e.actual=(i%2)?a:b; activate(e,e.actual); drain();
    } }
    printf("{\"transitions\":1000,\"monitoring_updates\":%lu,\"keyboard_queries\":%lu,\"layout_reads\":%lu}\n",(unsigned long)e.updates,(unsigned long)keyQueries,(unsigned long)e.sourceReads);
    puts("PASS: real engine focus path; keyboard state and tap installation stubbed, zero input injection.");
} return 0; }

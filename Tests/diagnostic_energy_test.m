#import <Foundation/Foundation.h>
#import "../Sources/Engine.h"
@interface LanguageEngine (EnergyTest)
- (void)notifyDiagnostics;
@end
static void drain(void) { NSDate *until=[NSDate dateWithTimeIntervalSinceNow:0.2];while([until timeIntervalSinceNow]>0)[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:until]; }
int main(void) { @autoreleasepool {
 LanguageEngine *engine=[LanguageEngine new];
 __block int updates=0;
 id observer=[NSNotificationCenter.defaultCenter addObserverForName:@"LanguageRuntimeChanged" object:engine queue:nil usingBlock:^(NSNotification *n){updates++;}];
 for(int i=0;i<1000;i++)[engine notifyDiagnostics];drain();assert(updates==0);
 engine.diagnosticVisible=YES;updates=0;
 for(int i=0;i<1000;i++)[engine notifyDiagnostics];drain();assert(updates==1);
 [engine notifyDiagnostics];engine.diagnosticVisible=NO;updates=0;drain();assert(updates==0);
 engine.diagnosticVisible=YES;updates=0;[engine notifyDiagnostics];[engine stop];drain();assert(updates==0);
 [NSNotificationCenter.defaultCenter removeObserver:observer];
 puts("PASS: hidden diagnostics do no UI work; visible bursts coalesce; hide/stop cancel pending delivery");
} return 0; }

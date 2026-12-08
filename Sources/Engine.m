#import "Engine.h"
#import "Chord.h"
#import "NativeShortcut.h"
#import "SwitchEvents.h"
#import "AccessPolicy.h"
#import "PermissionCache.h"
#import "EnergyPolicy.h"
#import "RemoteLanguage.h"
#import <time.h>
#import "RDPKeys.h"
#import "RDPCommands.h"
#import "RDPApplications.h"
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
static CGEventRef FlagsCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx);
static CGEventRef RDPCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx);
static CGEventRef PointerCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx);
static const int64_t RDPEventTag=0x4D574C430029;
static const int64_t LanguageSwitchEventTag=0x4D574C430024;
static bool WSReadPermission(int kind,void *context) {
    switch(kind) {
        case WSPermissionListen: return CGPreflightListenEventAccess();
        case WSPermissionAccessibility: return AXIsProcessTrusted();
        case WSPermissionPost: return CGPreflightPostEventAccess();
        default: return false;
    }
}
@interface LanguageEngine () {
    NSMutableArray<NSDictionary *> *_rdpApplications;
    NSString *_rdpApplicationError;
    NSString *_lastRDPAttempt;
    NSUInteger _rdpEventsSeen, _rdpCommandsMatched, _rdpEventsPosted;
    CFMachPortRef _rdpTap;
    CFRunLoopSourceRef _rdpSource;
    pid_t _rdpPID;
    NSMutableDictionary<NSString *,NSDictionary *> *_rdpCustom;
    int _rdpMap[3], _rdpShortcuts[WSRDPActionCount];
    CGEventFlags _rdpSentFlags, _rdpPhysicalFlags;
    BOOL _rdpWaitRelease;
    int _rdpAction;
    CGKeyCode _rdpActionPhysical;
    BOOL _rdpActionKeyHeld;
    BOOL _rdpSuppressedKeys[128];
    WSRemoteLanguage _rdpLanguage;
    BOOL _rdpHeldKeys[128];
    NSUInteger _rdpHeldCount, _rdpLanguageSwitches;
    WSPermissionCache _permissionCache;
    CFMachPortRef _pointerTap;
    CFRunLoopSourceRef _pointerSource;
    BOOL _diagnosticRefreshPending;
    BOOL _pointerMonitoring, _keyboardRecoveryPending, _rdpRecoveryPending, _focusReconcilePending;
    CFMachPortRef _flagsTap;
    CFRunLoopSourceRef _flagsSource;
    WSChord _chord;
    BOOL _remote, _started;
    pid_t _frontPID;
    NSArray *_sources;
    NSMutableArray *_observers;
    NSString *_languageName, *_languageCode, *_currentSourceID, *_message;
    BOOL _heldKeys[128];
    NSUInteger _heldKeyCount;
    WSCommand _commands[WSCommandLimit];
    NSUInteger _commandCount;
    int16_t _commandLookup[128][32];
    NSDictionary *_systemShortcutCache;
    BOOL _systemShortcutLoaded;
    NSUInteger _modifierEvents, _gestures, _changes;
    NSString *_lastEvent;
    NSString *_nativeBefore, *_nativeTarget;
    NSUInteger _nativeSteps;
    pid_t _nativePID;
    NSUInteger _refreshGeneration;
}
@end
@implementation LanguageEngine
- (instancetype)init {
    if((self=[super init])) {
        NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
        [d registerDefaults:@{@"enabled":@YES,@"shortcut":@0,@"excludeRDP":@YES,@"localSwitchEnabled":@YES,@"indicatorEnabled":@YES}];
        [d registerDefaults:@{@"accessMode":@(CGPreflightPostEventAccess() ? 1 : 0)}];
        [d registerDefaults:@{@"rdpLanguageEnabled":@YES,@"rdpLanguageShortcut":@0,@"rdpLanguageTarget":@0}];
        _rdpLanguageEnabled=[d boolForKey:@"rdpLanguageEnabled"];
        _rdpLanguageShortcut=MAX(0,MIN(2,[d integerForKey:@"rdpLanguageShortcut"]));
        _rdpLanguageTarget=MAX(0,MIN(1,[d integerForKey:@"rdpLanguageTarget"]));
        WSRemoteReset(&_rdpLanguage,(int)_rdpLanguageShortcut);
        _accessMode=[d integerForKey:@"accessMode"]==1 ? 1 : 0;
        _localSwitchEnabled=[d boolForKey:@"localSwitchEnabled"]; _indicatorEnabled=[d boolForKey:@"indicatorEnabled"];
        memset(_commandLookup,-1,sizeof(_commandLookup));
        _excludeRDP=[d boolForKey:@"excludeRDP"];
        _rdpRemapEnabled=[d boolForKey:@"rdpRemapEnabled"];
        _rdpShortcutsEnabled=[d boolForKey:@"rdpShortcutsEnabled"];
        NSArray *mapping=[d arrayForKey:@"rdpMapping"];
        BOOL valid=mapping.count==3;
        NSMutableSet *used=[NSMutableSet new];
        for(id n in mapping) { if(![n isKindOfClass:NSNumber.class] || [n integerValue]<0 || [n integerValue]>2) valid=NO; [used addObject:n]; }
        valid=valid && used.count==3;
        for(int i=0;i<3;i++) _rdpMap[i]=valid?[mapping[i] intValue]:i;
        NSArray *shortcuts=[d arrayForKey:@"rdpShortcuts"];
        _rdpCustom=[NSMutableDictionary new];
        NSDictionary *custom=[d dictionaryForKey:@"rdpCustomShortcuts"];
        for(int i=0;i<WSRDPActionCount;i++) {
            NSString *key=[NSString stringWithFormat:@"%d",i]; id item=custom[key];
            if([item isKindOfClass:NSDictionary.class] && [item[@"code"] isKindOfClass:NSNumber.class] && [item[@"flags"] isKindOfClass:NSNumber.class] && [item[@"label"] isKindOfClass:NSString.class] && [item[@"label"] length]<=80 && [item[@"code"] unsignedIntegerValue]<127 && WSRDPValidCustom([item[@"code"] unsignedShortValue],[item[@"flags"] unsignedLongLongValue])) _rdpCustom[key]=item;
        }
        [used removeAllObjects];
        for(int i=0;i<WSRDPActionCount;i++) {
            id n=(NSUInteger)i<shortcuts.count?shortcuts[i]:nil;
            int value=[n isKindOfClass:NSNumber.class]?[n intValue]:WSRDPShortcutActions[i].initial;
            if(value==-1 && !_rdpCustom[[NSString stringWithFormat:@"%d",i]]) value=0;
            if(value < -1 || value>WSRDPSourceCount || (value>0 && [used containsObject:@(value)])) value=0;
            _rdpShortcuts[i]=value; if(value>0) [used addObject:@(value)];
        }
        _rdpAction=-1;
        _rdpApplicationError=@"";
        _rdpApplications=[NSMutableArray new];
        NSArray *saved=[d arrayForKey:@"rdpApplications"];
        if(!saved) saved=@[@{@"id":@"com.microsoft.rdc.",@"name":@"Windows App / Microsoft Remote Desktop",@"enabled":@YES,@"builtin":@YES},@{@"id":@"com.microsoft.windowsapp",@"name":@"Windows App",@"enabled":@YES,@"builtin":@YES}];
        for(id record in saved) {
            if(![record isKindOfClass:NSDictionary.class] || ![record[@"id"] isKindOfClass:NSString.class] || ![record[@"name"] isKindOfClass:NSString.class] || ![record[@"enabled"] isKindOfClass:NSNumber.class]) continue;
            NSString *identifier=record[@"id"];
            BOOL builtin=[identifier isEqualToString:@"com.microsoft.rdc."] || [identifier isEqualToString:@"com.microsoft.windowsapp"];
            if(identifier.length && ![identifier isEqualToString:@"local.maloypictures.WinSwitch"]) [_rdpApplications addObject:@{@"id":identifier,@"name":record[@"name"],@"enabled":record[@"enabled"],@"builtin":@(builtin)}];
        }
        _enabled=[d boolForKey:@"enabled"]; _shortcut=MAX(0,MIN(2,[d integerForKey:@"shortcut"]));
        _observers=[NSMutableArray new]; _languageName=@""; _languageCode=@""; _currentSourceID=@""; _message=@"";
        _lastEvent=@"Ожидание сочетания";
        WSReset(&_chord,[self target]);
    } return self;
}
- (NSArray<NSDictionary<NSString *,id> *> *)rdpApplications { return [_rdpApplications copy]; }
- (NSString *)rdpApplicationError { return WSLocalized(_rdpApplicationError); }
- (BOOL)isRemoteApplication:(NSRunningApplication *)app {
    return WSRDPApplicationMatches(app.bundleIdentifier,_rdpApplications);
}
- (void)saveRDPApplications {
    [NSUserDefaults.standardUserDefaults setObject:_rdpApplications forKey:@"rdpApplications"];
    _rdpApplicationError=@""; [self destroyRDPTap]; [self frontChanged];
}
- (void)setRDPApplicationEnabled:(BOOL)enabled identifier:(NSString *)identifier {
    for(NSUInteger i=0;i<_rdpApplications.count;i++) if([_rdpApplications[i][@"id"] isEqualToString:identifier]) {
        NSMutableDictionary *record=[_rdpApplications[i] mutableCopy]; record[@"enabled"]=@(enabled); _rdpApplications[i]=record; [self saveRDPApplications]; return;
    }
}
- (void)removeRDPApplication:(NSString *)identifier {
    for(NSUInteger i=0;i<_rdpApplications.count;i++) if([_rdpApplications[i][@"id"] isEqualToString:identifier] && ![_rdpApplications[i][@"builtin"] boolValue]) {
        [_rdpApplications removeObjectAtIndex:i]; [self saveRDPApplications]; return;
    }
}
- (void)addRDPApplication:(NSURL *)url {
    NSBundle *bundle=[NSBundle bundleWithURL:url];
    NSString *identifier=bundle.bundleIdentifier.lowercaseString;
    if(![url.pathExtension.lowercaseString isEqualToString:@"app"] || !identifier.length || [identifier isEqualToString:@"local.maloypictures.WinSwitch"]) {
        _rdpApplicationError=@"Выберите приложение .app с идентификатором. Само приложение переключателя добавить нельзя."; [self notify]; return;
    }
    for(NSDictionary *item in _rdpApplications) if([item[@"id"] isEqualToString:identifier] || ([item[@"id"] isEqualToString:@"com.microsoft.rdc."] && [identifier hasPrefix:@"com.microsoft.rdc."])) {
        [self setRDPApplicationEnabled:YES identifier:item[@"id"]]; return;
    }
    NSString *name=[bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [bundle objectForInfoDictionaryKey:@"CFBundleName"] ?: url.lastPathComponent.stringByDeletingPathExtension;
    if(![name isKindOfClass:NSString.class]) name=url.lastPathComponent.stringByDeletingPathExtension;
    [_rdpApplications addObject:@{@"id":identifier,@"name":name,@"enabled":@YES,@"builtin":@NO}]; [self saveRDPApplications];
}
- (uint32_t)target { return WS_SHIFT|(_shortcut==1 ? WS_OPTION : _shortcut==2 ? WS_CONTROL : WS_COMMAND); }
- (BOOL)remote { return (_excludeRDP || self.rdpActive) && [self isRemoteApplication:NSWorkspace.sharedWorkspace.frontmostApplication]; }
- (BOOL)permission:(int)kind {
    struct timespec clock; clock_gettime(CLOCK_MONOTONIC,&clock);
    double now=clock.tv_sec+clock.tv_nsec/1e9;
    return WSCachedPermission(&_permissionCache,kind,now,WSReadPermission,NULL);
}
- (void)invalidatePermissions { memset(&_permissionCache,0,sizeof(_permissionCache)); }
- (BOOL)rdpPermissionGranted { return [self permission:WSPermissionAccessibility] && [self permission:WSPermissionPost]; }
- (BOOL)rdpClientFocused { return [self isRemoteApplication:NSWorkspace.sharedWorkspace.frontmostApplication]; }
- (NSString *)rdpDiagnostic {
    NSString *status=[self permission:WSPermissionAccessibility] && ![self permission:WSPermissionPost] ? WSLocalized(@"После изменения разрешения перезапустите приложение.") : (_lastRDPAttempt ?: WSLocalized(@"Сеанс RDP ещё не обнаружен"));
    return [NSString stringWithFormat:@"%@\n%@ · %lu\n%@ · %lu\n%@ · %lu",[status stringByAppendingFormat:@"\n%@: %lu",WSLocalized(@"Отправлено переключений языка"),(unsigned long)_rdpLanguageSwitches],WSLocalized(@"Получено событий RDP"),(unsigned long)_rdpEventsSeen,WSLocalized(@"Распознано команд RDP"),(unsigned long)_rdpCommandsMatched,WSLocalized(@"Отправлено событий RDP"),(unsigned long)_rdpEventsPosted];
}
- (BOOL)rdpActive { return _rdpTap && CGEventTapIsEnabled(_rdpTap) && [self isRemoteApplication:NSWorkspace.sharedWorkspace.frontmostApplication]; }
- (void)setRdpLanguageEnabled:(BOOL)value {
    _rdpLanguageEnabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"rdpLanguageEnabled"];
    [self destroyRDPTap]; [self frontChanged];
}
- (void)setRdpLanguageShortcut:(NSInteger)value {
    _rdpLanguageShortcut=MAX(0,MIN(2,value)); [NSUserDefaults.standardUserDefaults setInteger:_rdpLanguageShortcut forKey:@"rdpLanguageShortcut"];
    [self destroyRDPTap]; [self frontChanged];
}
- (void)setRdpLanguageTarget:(NSInteger)value {
    _rdpLanguageTarget=MAX(0,MIN(1,value)); [NSUserDefaults.standardUserDefaults setInteger:_rdpLanguageTarget forKey:@"rdpLanguageTarget"];
    [self destroyRDPTap]; [self frontChanged];
}
- (void)setRdpRemapEnabled:(BOOL)value {
    _rdpRemapEnabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"rdpRemapEnabled"];
    [self destroyRDPTap]; [self frontChanged];
}
- (void)setRdpShortcutsEnabled:(BOOL)value {
    _rdpShortcutsEnabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"rdpShortcutsEnabled"];
    [self destroyRDPTap]; [self frontChanged];
}
- (NSInteger)rdpDestination:(NSInteger)source { return source>=0 && source<3?_rdpMap[source]:0; }
- (void)setRDPDestination:(NSInteger)destination source:(NSInteger)source {
    if(source<0 || source>2 || destination<0 || destination>2) return;
    [self destroyRDPTap];
    int old=_rdpMap[source];
    for(int i=0;i<3;i++) if(i!=source && _rdpMap[i]==destination) _rdpMap[i]=old;
    _rdpMap[source]=(int)destination;
    [NSUserDefaults.standardUserDefaults setObject:@[@(_rdpMap[0]),@(_rdpMap[1]),@(_rdpMap[2])] forKey:@"rdpMapping"];
    [self frontChanged];
}
- (NSArray<NSDictionary<NSString *,id> *> *)rdpActions {
    NSMutableArray *items=[NSMutableArray new];
    for(int i=0;i<WSRDPActionCount;i++) {
        WSRDPShortcutAction a=WSRDPShortcutActions[i];
        [items addObject:@{@"id":@(i),@"title":@(a.title),@"group":@(a.group),@"target":@(a.target)}];
    }
    return items;
}
- (NSArray<NSDictionary<NSString *,id> *> *)rdpShortcutChoices:(NSInteger)action {
    if(action<0 || action>=WSRDPActionCount) return @[];
    NSMutableArray *items=[NSMutableArray new];
    NSMutableIndexSet *seen=[NSMutableIndexSet new];
    for(int i=0;i<7;i++) {
        int source=i<6?WSRDPShortcutActions[action].choices[i]:_rdpShortcuts[action];
        if(source<=0 || source>WSRDPSourceCount || [seen containsIndex:source]) continue;
        [seen addIndex:source]; [items addObject:@{@"id":@(source),@"label":@(WSRDPShortcutSources[source-1].label)}];
    }
    NSDictionary *custom=_rdpCustom[[NSString stringWithFormat:@"%ld",(long)action]];
    if(custom) [items addObject:@{@"id":@(-1),@"label":custom[@"label"]}];
    return items;
}
- (void)configureRDPCommands:(NSArray<NSDictionary<NSString *,id> *> *)commands {
    [self destroyRDPTap]; _commandCount=0;
    memset(_commandLookup,-1,sizeof(_commandLookup));
    for(id value in commands) {
        WSCommand command; if(_commandCount>=WSCommandLimit || !WSReadCommand(value,&command)) continue;
        _commands[_commandCount++]=command;
    }
    WSBuildCommandLookup(_commands,_commandCount,_commandLookup);
    [self frontChanged];
}
- (int)rdpActionForCode:(CGKeyCode)code flags:(CGEventFlags)physical {
    return WSFindCommand(_commandLookup,code,physical);
}
- (CGKeyCode)commandCode:(int)action { return _commands[action].steps[_commands[action].count-1].code; }
- (CGEventFlags)commandFlags:(int)action physical:(CGEventFlags)flags { return WSCommandTargetFlags(_commands[action],flags); }
- (NSInteger)rdpShortcut:(NSInteger)action { return action>=0 && action<WSRDPActionCount?_rdpShortcuts[action]:0; }
- (void)setExcludeRDP:(BOOL)value {
    _excludeRDP=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"excludeRDP"];
    [self frontChanged];
}
- (BOOL)permitted {
    return WSModeHasAccess(_accessMode,_accessMode==0 && [self permission:WSPermissionListen],
        _accessMode==1 && [self permission:WSPermissionAccessibility]);
}
- (void)setLocalSwitchEnabled:(BOOL)value {
    _localSwitchEnabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"localSwitchEnabled"];
    _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++; [self updateMonitoring]; [self notify];
}
- (void)setIndicatorEnabled:(BOOL)value {
    _indicatorEnabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"indicatorEnabled"];
    _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++; [self notify];
}
- (void)setAccessMode:(NSInteger)value {
    _accessMode=value==1 ? 1 : 0;
    [NSUserDefaults.standardUserDefaults setInteger:_accessMode forKey:@"accessMode"];
    _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++;
    [self destroyTaps]; [self updateMonitoring]; [self notify];
}
- (BOOL)listening { return _flagsTap && CGEventTapIsEnabled(_flagsTap); }
- (BOOL)systemSwitchPermitted { return [self permission:WSPermissionPost]; }
// Read the user's enabled system shortcut, including custom key assignments.
// Reading the system shortcut never changes system preferences.
- (NSDictionary *)systemShortcut {
    if(_systemShortcutLoaded) return _systemShortcutCache;
    _systemShortcutLoaded=YES;
    CFPreferencesAppSynchronize(CFSTR("com.apple.symbolichotkeys"));
    NSDictionary *all=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"),CFSTR("com.apple.symbolichotkeys")));
    _systemShortcutCache=WSNativeShortcut(all); return _systemShortcutCache;
}
- (NSString *)systemSwitchStatus {
    if(_accessMode==0 || !_indicatorEnabled) return WSLocalized(@"Базовый режим: прямая смена раскладки. Системный значок возле курсора может отставать.");
    if(!self.systemSwitchPermitted) return WSLocalized(AXIsProcessTrusted() ? @"После изменения разрешения перезапустите приложение." : @"Для синхронизации значка возле курсора разрешите «Универсальный доступ».");
    if(![self systemShortcut]) return WSLocalized(@"Включите системное сочетание выбора источника ввода в настройках клавиатуры.");
    return WSLocalized(@"Системное переключение: раскладку и значок возле курсора обновляет macOS.");
}
- (BOOL)postSystemSwitch {
    NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
    if(_accessMode!=1 || !_enabled || self.remote || !self.systemSwitchPermitted) return NO;
    NSDictionary *shortcut=[self systemShortcut];
    if(!shortcut) return NO;
    CGEventFlags physical=CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState);
    if(physical & (kCGEventFlagMaskShift|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskCommand|kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp)) return NO;
    CGKeyCode code=[shortcut[@"code"] unsignedShortValue];
    CGEventFlags flags=[shortcut[@"flags"] unsignedLongLongValue];
    // Complete the modifier lifecycle. A key-up with modifiers still set leaves
    // the cursor accessory stale until the next physical modifier event.
    WSSwitchEvents events=WSCreateSwitchEvents(code,flags,physical);
    if(!events.count) return NO;
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=front.processIdentifier) {
        WSReleaseSwitchEvents(&events); return NO;
    }
    _nativeBefore=[_currentSourceID copy]; _nativePID=front.processIdentifier;
    for(NSUInteger i=0;i<events.count;i++) {
        CGEventSetIntegerValueField(events.items[i],kCGEventSourceUserData,LanguageSwitchEventTag);
        CGEventPost(kCGHIDEventTap,events.items[i]);
    }
    WSReleaseSwitchEvents(&events);
    _message=@"";
    [self scheduleSourceRefresh];
    return YES;
}
// Only a bounded refresh following a switch; no idle polling and no timing
// threshold on recognition. Notifications remain the primary update path.
- (void)scheduleSourceRefresh {
    NSUInteger generation=++_refreshGeneration;
    pid_t origin=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    __weak LanguageEngine *weakSelf=self;
    for(NSNumber *delay in @[@0,@0.04,@0.12,@0.3]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            LanguageEngine *engine=weakSelf;
            if(!engine || generation!=engine->_refreshGeneration || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=origin) return;
            [engine readSelectedSource];
        });
    }
}
- (NSString *)languageName { return WSLocalized(_languageName); }
- (NSString *)languageCode { return _languageCode; }
- (NSString *)currentSourceID { return _currentSourceID; }
- (NSString *)message { return WSLocalized(_message); }
- (NSString *)diagnostic {
    return [NSString stringWithFormat:WSLocalized(@"События модификаторов: %lu · Распознано сочетаний: %lu · Смен раскладки: %lu\n%@"),(unsigned long)_modifierEvents,(unsigned long)_gestures,(unsigned long)_changes,WSLocalized(_lastEvent)];
}
- (void)setDiagnosticVisible:(BOOL)value { _diagnosticVisible=value; if(value) [self notifyRuntime]; }
- (void)notify { [NSNotificationCenter.defaultCenter postNotificationName:@"LanguageEngineChanged" object:self]; }
// Layout confirmations and diagnostic counters only affect small live labels.
// Keep configuration/focus/permission notifications on the full settings path.
- (void)notifyRuntime { [NSNotificationCenter.defaultCenter postNotificationName:@"LanguageRuntimeChanged" object:self]; }
- (void)notifyDiagnostics {
    if(!_diagnosticVisible || _diagnosticRefreshPending) return;
    _diagnosticRefreshPending=YES;
    __weak LanguageEngine *weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        LanguageEngine *engine=weakSelf;
        if(!engine) return;
        engine->_diagnosticRefreshPending=NO;
        if(engine->_diagnosticVisible) [engine notifyRuntime];
    });
}
- (void)setShortcut:(NSInteger)value {
    _shortcut=MAX(0,MIN(2,value)); [NSUserDefaults.standardUserDefaults setInteger:_shortcut forKey:@"shortcut"];
    [self reset]; [self notify];
}
- (void)setEnabled:(BOOL)value {
    _enabled=value; [NSUserDefaults.standardUserDefaults setBool:value forKey:@"enabled"];
    if(!value) { _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++; }
    [self frontChanged]; [self notify];
}
- (void)reset {
    CGEventFlags mask=kCGEventFlagMaskShift|kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp;
    WSResetAfterFocus(&_chord,[self target],(CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState)&mask)!=0);
    [self updatePointerMonitoring];
}
- (void)loadSources {
    NSDictionary *filter=@{(__bridge NSString *)kTISPropertyInputSourceCategory:(__bridge NSString *)kTISCategoryKeyboardInputSource,
        (__bridge NSString *)kTISPropertyInputSourceIsSelectCapable:@YES,
        (__bridge NSString *)kTISPropertyInputSourceIsEnabled:@YES};
    _sources=CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter,false)) ?: @[];
}
- (NSArray<NSDictionary<NSString *,NSString *> *> *)inputSources {
    NSMutableArray *items=[NSMutableArray new];
    for(id obj in _sources) {
        TISInputSourceRef source=(__bridge TISInputSourceRef)obj;
        NSString *identifier=(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyInputSourceID);
        NSString *name=(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyLocalizedName);
        if(identifier) [items addObject:@{@"id":identifier,@"name":name ?: identifier}];
    } return items;
}
- (void)readSelectedSource {
    NSString *before=_currentSourceID; NSString *oldName=_languageName;
    BOOL confirmation=_nativeBefore!=nil;
    TISInputSourceRef source=TISCopyCurrentKeyboardInputSource();
    if(source) {
        _languageName=[(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyLocalizedName) copy] ?: @"Раскладка";
        _currentSourceID=[(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyInputSourceID) copy] ?: @"";
        NSArray *languages=(__bridge NSArray *)TISGetInputSourceProperty(source,kTISPropertyInputSourceLanguages);
        NSString *code=[[languages.firstObject componentsSeparatedByString:@"-"].firstObject uppercaseString];
        _languageCode=code ?: @"";
        CFRelease(source);
    }
    if(![before isEqualToString:_currentSourceID]) _refreshGeneration++;
    if(_nativeBefore && ![_nativeBefore isEqualToString:_currentSourceID]) {
        _nativeBefore=nil; _changes++; _lastEvent=@"Системная смена раскладки подтверждена macOS";
        if(_nativeTarget && ![_nativeTarget isEqualToString:_currentSourceID] && _nativeSteps>0 && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==_nativePID) {
            _nativeSteps--;
            if(![self postSystemSwitch]) _nativeTarget=nil;
        } else _nativeTarget=nil;
    }
    if(confirmation || ![before isEqualToString:_currentSourceID] || ![oldName isEqualToString:_languageName]) [self notifyRuntime];
}
- (void)selectSource:(NSString *)identifier {
    if(self.remote || !_enabled || !_localSwitchEnabled) return;
    if([identifier isEqualToString:_currentSourceID]) return;
    if(_accessMode==1 && _indicatorEnabled) {
        if(!self.permitted || !self.systemSwitchPermitted || ![self systemShortcut]) { _message=@"Проверьте выбранный режим доступа и системное сочетание в настройках."; [self notify]; return; }
        BOOL exists=NO;
        for(NSDictionary *item in self.inputSources) if([item[@"id"] isEqualToString:identifier]) exists=YES;
        if(!exists) return;
        _nativeTarget=[identifier copy]; _nativeSteps=_sources.count;
        if([self postSystemSwitch]) return;
        _nativeTarget=nil;
        _message=@"Отпустите модификаторы и повторите переключение."; [self notify]; return;
    }
    for(id obj in _sources) {
        TISInputSourceRef source=(__bridge TISInputSourceRef)obj;
        NSString *candidate=(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyInputSourceID);
        if([candidate isEqualToString:identifier]) {
            OSStatus result=TISSelectInputSource(source);
            [self scheduleSourceRefresh];
            _message=result==noErr ? @"" : [NSString stringWithFormat:WSLocalized(@"macOS не разрешила изменить раскладку (код %d)."),(int)result];
            // Never predict the selected language; use TIS state after the native change.
            NSString *expected=[identifier copy];
            dispatch_async(dispatch_get_main_queue(),^{
                [self readSelectedSource];
                if(result==noErr && [self->_currentSourceID isEqualToString:expected]) {
                    self->_changes++; self->_lastEvent=@"Смена раскладки подтверждена macOS";
                } else if(result==noErr) {
                    self->_message=@"macOS не подтвердила выбранную раскладку. Проверьте поле ввода.";
                    self->_lastEvent=@"Смена раскладки не подтверждена";
                }
                [self notifyRuntime];
            });
            return;
        }
    }
    _message=@"Раскладка больше не доступна. Проверьте настройки клавиатуры."; [self notify];
}
- (void)switchLanguage {
    if(self.remote || !_enabled || !_localSwitchEnabled) return;
    if(_sources.count<2) { _message=@"Добавьте ещё одну раскладку в настройках клавиатуры."; [self notify]; return; }
    if(_accessMode==1 && _indicatorEnabled) {
        if(!self.permitted || !self.systemSwitchPermitted || ![self systemShortcut]) { _message=@"Проверьте выбранный режим доступа и системное сочетание в настройках."; [self notify]; return; }
        _nativeTarget=nil;
        if(![self postSystemSwitch]) { _message=@"Отпустите модификаторы и повторите переключение."; [self notify]; }
        return;
    }
    TISInputSourceRef source=TISCopyCurrentKeyboardInputSource();
    NSString *identifier=source ? [(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyInputSourceID) copy] : nil;
    if(source) CFRelease(source);
    NSUInteger index=NSNotFound;
    for(NSUInteger i=0;i<_sources.count;i++) {
        NSString *candidate=(__bridge NSString *)TISGetInputSourceProperty((__bridge TISInputSourceRef)_sources[i],kTISPropertyInputSourceID);
        if(identifier && [candidate isEqualToString:identifier]) { index=i; break; }
    }
    TISInputSourceRef next=(__bridge TISInputSourceRef)_sources[index==NSNotFound ? 0 : (index+1)%_sources.count];
    NSString *nextID=(__bridge NSString *)TISGetInputSourceProperty(next,kTISPropertyInputSourceID);
    [self selectSource:nextID];
}
- (void)applyFront:(NSRunningApplication *)front {
    [self updateRDPForFront:front];
    // The activation notification can precede NSWorkspace's foreground cache.
    // Derive this transition from the supplied app and the tap just installed.
    _remote=(_excludeRDP || (_rdpTap && CGEventTapIsEnabled(_rdpTap))) && [self isRemoteApplication:front];
    if(_frontPID!=front.processIdentifier) { _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++; }
    _frontPID=front.processIdentifier;
    [self updateMonitoring]; [self readSelectedSource]; [self notify];
}
- (NSRunningApplication *)currentApplication { return NSWorkspace.sharedWorkspace.frontmostApplication; }
- (void)frontChanged { _systemShortcutLoaded=NO; [self applyFront:[self currentApplication]]; }
- (void)workspaceActivated:(NSNotification *)notification {
    NSRunningApplication *front=notification.userInfo[NSWorkspaceApplicationKey];
    if(front && front.processIdentifier!=_frontPID) {
        _systemShortcutLoaded=NO;
        [self applyFront:front];
    }
    // Still reconcile the real foreground after activation, but never repeat
    // key snapshots/TIS reads for the same PID or reset an in-progress chord.
    if(_focusReconcilePending) return;
    _focusReconcilePending=YES;
    __weak LanguageEngine *weakSelf=self;
    dispatch_async(dispatch_get_main_queue(),^{
        LanguageEngine *engine=weakSelf;
        if(!engine || !engine->_focusReconcilePending) return;
        engine->_focusReconcilePending=NO;
        NSRunningApplication *actual=[engine currentApplication];
        if(actual.processIdentifier!=engine->_frontPID) [engine frontChanged];
        else [engine notify]; // Refresh the menu after NSWorkspace has settled.
    });
}
- (void)sourceChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(),^{ [self readSelectedSource]; });
}
- (void)sourcesChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(),^{ [self loadSources]; [self readSelectedSource]; });
}
- (void)updatePointerMonitoring {
    // No scroll/click delivery in the common case where a modifier gesture is idle.
    // Keys are still observed continuously to reject a gesture begun while typing.
    if(!_pointerTap) return;
    BOOL wanted=(_rdpPID && _rdpLanguageEnabled && !_rdpLanguage.chord.cancelled && _rdpLanguage.chord.previous) || WSPointerMonitoringWanted(_enabled,_localSwitchEnabled,_remote,
        _flagsTap && CGEventTapIsEnabled(_flagsTap),_chord.cancelled ? 0 : _chord.previous);
    if(wanted!=_pointerMonitoring) {
        CGEventTapEnable(_pointerTap,wanted);
        _pointerMonitoring=wanted;
    }
}
- (void)createPointerTap {
    if(_pointerTap) return;
    CGEventTapOptions options=WSTapOptions(_accessMode);
    CGEventMask pointerMask=CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventRightMouseDown)|CGEventMaskBit(kCGEventOtherMouseDown)|CGEventMaskBit(kCGEventScrollWheel);
    _pointerTap=CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,options,pointerMask,PointerCallback,(__bridge void *)self);
    if(!_pointerTap) { [self destroyTaps]; return; }
    CGEventTapEnable(_pointerTap,false); _pointerMonitoring=NO;
    _pointerSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,_pointerTap,0);
    if(!_pointerSource) { [self destroyTaps]; return; }
    CFRunLoopAddSource(CFRunLoopGetMain(),_pointerSource,kCFRunLoopCommonModes);
}
- (void)createTaps {
    if(_flagsTap || !self.permitted) return;
    CGEventMask mask=CGEventMaskBit(kCGEventFlagsChanged)|CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventKeyUp);
    // Accessibility authorizes an active tap; its callback still returns every
    // original event unchanged. Basic mode uses a strictly passive listener.
    CGEventTapOptions options=WSTapOptions(_accessMode);
    _flagsTap=CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,options,mask,FlagsCallback,(__bridge void *)self);
    if(!_flagsTap) return;
    _flagsSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,_flagsTap,0);
    if(!_flagsSource) { [self destroyTaps]; return; }
    CFRunLoopAddSource(CFRunLoopGetMain(),_flagsSource,kCFRunLoopCommonModes);
    [self createPointerTap];
}
- (void)clearLocalHeldKeys {
    memset(_heldKeys,0,sizeof(_heldKeys)); _heldKeyCount=0;
}
- (void)updateMonitoring {
    [self reset];
    BOOL wanted=_enabled && _localSwitchEnabled && !_remote && self.permitted;
    // Preserve observed keys across local focus changes only while the tap
    // keeps receiving their releases. Do not seed from a global key snapshot.
    if(!wanted || !_flagsTap || !CGEventTapIsEnabled(_flagsTap)) [self clearLocalHeldKeys];
    if(wanted) [self createTaps];
    if(_flagsTap) CGEventTapEnable(_flagsTap,wanted);
    [self updatePointerMonitoring];
}
- (void)suspend {
    [self invalidatePermissions];
    _nativeBefore=nil; _nativeTarget=nil; _refreshGeneration++;
    [self destroyRDPTap];
    [self clearLocalHeldKeys]; [self reset]; if(_flagsTap) CGEventTapEnable(_flagsTap,false);
    if(_pointerTap) CGEventTapEnable(_pointerTap,false);
    _pointerMonitoring=NO;
}
- (void)start {
    if(_started) return; _started=YES;
    [self loadSources];
    __weak LanguageEngine *weakSelf=self;
    NSNotificationCenter *workspace=NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self selector:@selector(workspaceActivated:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
    for(NSString *name in @[NSWorkspaceDidWakeNotification,NSWorkspaceSessionDidBecomeActiveNotification]) {
        [_observers addObject:[workspace addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){ [weakSelf invalidatePermissions]; [weakSelf frontChanged]; }]];
    }
    [_observers addObject:[workspace addObserverForName:NSWorkspaceWillSleepNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){ [weakSelf suspend]; }]];
    NSDistributedNotificationCenter *distributed=NSDistributedNotificationCenter.defaultCenter;
    [distributed addObserver:self selector:@selector(sourceChanged:) name:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [distributed addObserver:self selector:@selector(sourcesChanged:) name:(__bridge NSString *)kTISNotifyEnabledKeyboardInputSourcesChanged object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [self frontChanged];
}
- (void)stop {
    _diagnosticVisible=NO;
    _focusReconcilePending=NO;
    [self invalidatePermissions]; [self destroyRDPTap]; [self destroyTaps];
}
- (void)recheck { [self invalidatePermissions]; [self loadSources]; [self frontChanged]; [self notify]; }
- (void)refreshLocalization { _message=@""; [self notify]; }
- (void)requestPermission {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]];
}
- (void)requestSystemSwitchPermission {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)observePointer:(CGEventType)type event:(CGEventRef)event {
    if(type==kCGEventTapDisabledByUserInput) return; // Expected on intentional disable.
    if(type==kCGEventTapDisabledByTimeout) {
        WSInterrupt(&_chord);
        if(_rdpLanguageEnabled) WSRemoteInterrupt(&_rdpLanguage);
        if(_pointerTap) CGEventTapEnable(_pointerTap,false);
        _pointerMonitoring=NO;
        return;
    }
    [self observeFlags:type event:event];
    [self updatePointerMonitoring];
    if(_diagnosticVisible) [self notifyDiagnostics];
}
- (void)observeFlags:(CGEventType)type event:(CGEventRef)event {
    if(type==kCGEventTapDisabledByUserInput) return;
    if(type==kCGEventTapDisabledByTimeout) {
        if(_keyboardRecoveryPending || !_enabled || !_localSwitchEnabled || _remote) return;
        _keyboardRecoveryPending=YES;
        dispatch_async(dispatch_get_main_queue(),^{
            self->_keyboardRecoveryPending=NO;
            if(!self->_enabled || !self->_localSwitchEnabled || self->_remote) return;
            [self clearLocalHeldKeys]; [self reset]; [self invalidatePermissions];
            if(self->_flagsTap && self.permitted) CGEventTapEnable(self->_flagsTap,true);
            self->_lastEvent=@"Мониторинг восстановлен после приостановки macOS";
            [self updatePointerMonitoring]; [self notifyDiagnostics];
        });
        return;
    }
    if(CGEventGetIntegerValueField(event,kCGEventSourceUserData)==LanguageSwitchEventTag || CGEventGetIntegerValueField(event,kCGEventSourceUserData)==RDPEventTag) return;
    if(_rdpPID && _rdpLanguageEnabled && type!=kCGEventFlagsChanged && type!=kCGEventKeyDown && type!=kCGEventKeyUp) {
        if(WSRemoteInterrupt(&_rdpLanguage)) {
            const int identity[3]={2,1,0};
            [self transitionRDPFlags:WSRDPMapFlags(CGEventGetFlags(event),_rdpRemapEnabled ? _rdpMap : identity)];
        }
        [self updatePointerMonitoring]; return;
    }
    // Keep the active event tap fast: use the focus cache maintained by workspace
    // notifications. The queued switch checks the real foreground again.
    if(!_enabled || !_localSwitchEnabled || _remote) return;
    if(type==kCGEventKeyDown || type==kCGEventKeyUp) {
        CGKeyCode code=(CGKeyCode)CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode);
        if(code>=54 && code<=63) return;
        if(type==kCGEventKeyDown) {
            if(code<128 && !_heldKeys[code]) { _heldKeys[code]=YES; _heldKeyCount++; }
        } else if(code<128 && _heldKeys[code]) { _heldKeys[code]=NO; _heldKeyCount--; }
        if(_chord.previous) { WSInterrupt(&_chord); _lastEvent=@"Сочетание отменено: добавлена другая клавиша"; [self updatePointerMonitoring]; }
        return;
    }
    if(type!=kCGEventFlagsChanged) {
        if(_chord.previous) { WSInterrupt(&_chord); _lastEvent=@"Сочетание отменено: щелчок или прокрутка"; }
        return;
    }
    _modifierEvents++;
    CGEventFlags f=CGEventGetFlags(event); uint32_t flags=0;
    if(f & kCGEventFlagMaskShift) flags|=WS_SHIFT;
    if(f & kCGEventFlagMaskCommand) flags|=WS_COMMAND;
    if(f & kCGEventFlagMaskAlternate) flags|=WS_OPTION;
    if(f & kCGEventFlagMaskControl) flags|=WS_CONTROL;
    if(f & (kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp)) flags|=WS_OTHER;
    BOOL beginning=_chord.previous==0 && flags!=0;
    BOOL fire=WSFlags(&_chord,flags);
    [self updatePointerMonitoring];
    if(beginning) {
        _lastEvent=@"Начато сочетание";
        if(_heldKeyCount) { WSInterrupt(&_chord); _lastEvent=@"Сочетание отменено: другая клавиша ещё удерживается"; }
    }
    if(fire) {
        _gestures++; _lastEvent=@"Сочетание распознано";
        pid_t origin=_frontPID;
        // Leave the event callback and release native modifiers before changing TIS.
        // This queues work, with no timed delay or debounce threshold.
        dispatch_async(dispatch_get_main_queue(),^{
            if(self->_enabled && self->_localSwitchEnabled && !self.remote && self->_frontPID==origin && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==origin) [self switchLanguage];
        });
    }
    if(_diagnosticVisible) [self notifyDiagnostics];
}
// A separate active tap is only installed while the RDP client is foreground.
// Basic local switching keeps its passive permission policy.
- (BOOL)isRDPTargetForeground { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==_rdpPID; }
- (void)postRDPEvent:(CGEventRef)event {
    _rdpEventsPosted++;
    CGEventSetFlags(event,WSRDPPostedFlags(CGEventGetFlags(event),_rdpPhysicalFlags));
    CGEventSetIntegerValueField(event,kCGEventSourceUserData,RDPEventTag);
    // RDP clients can consume the session keyboard stream before AppKit delivery.
    // PID-only posting bypasses that stream. Tagged HID posting re-enters it;
    // both of our taps ignore this tag, preventing recursive translation.
    // Cleanup after a focus change must never inject into the newly focused app.
    if([self isRDPTargetForeground])
        CGEventPost(kCGHIDEventTap,event);
    else
        CGEventPostToPid(_rdpPID,event);
}
- (void)transitionRDPFlags:(CGEventFlags)target {
    if(target==_rdpSentFlags) return;
    WSRDPTransition transitions[18];
    int count=WSRDPTransitions(_rdpSentFlags,target,transitions);
    for(int i=0;i<count;i++) {
        CGEventRef event=CGEventCreateKeyboardEvent(NULL,transitions[i].code,transitions[i].down);
        if(event) { CGEventSetType(event,kCGEventFlagsChanged); CGEventSetFlags(event,transitions[i].flags); [self postRDPEvent:event]; CFRelease(event); }
    }
    _rdpSentFlags=target;
}
- (void)destroyRDPTap {
    if(_rdpPID) {
        if(_rdpAction>=0 && _rdpActionKeyHeld) {
            CGEventRef release=CGEventCreateKeyboardEvent(NULL,[self commandCode:_rdpAction],false);
            if(release) { CGEventSetFlags(release,_rdpSentFlags); [self postRDPEvent:release]; CFRelease(release); }
        }
        [self transitionRDPFlags:0];
    }
    WSRemoteReset(&_rdpLanguage,(int)_rdpLanguageShortcut);
    memset(_rdpHeldKeys,0,sizeof(_rdpHeldKeys)); _rdpHeldCount=0;
    memset(_rdpSuppressedKeys,0,sizeof(_rdpSuppressedKeys));
    _rdpAction=-1; _rdpActionKeyHeld=NO; _rdpPID=0; _rdpSentFlags=0;
    if(_rdpSource) { CFRunLoopRemoveSource(CFRunLoopGetMain(),_rdpSource,kCFRunLoopCommonModes); CFRelease(_rdpSource); _rdpSource=NULL; }
    if(_rdpTap) { CFMachPortInvalidate(_rdpTap); CFRelease(_rdpTap); _rdpTap=NULL; }
    [self updatePointerMonitoring];
}
- (void)updateRDPForFront:(NSRunningApplication *)front {
    BOOL wanted=_enabled && (_rdpLanguageEnabled || _rdpRemapEnabled || (_rdpShortcutsEnabled && _commandCount>0)) && self.rdpPermissionGranted && [self isRemoteApplication:front];
    if(_rdpPID && (!wanted || _rdpPID!=front.processIdentifier)) [self destroyRDPTap];
    if(wanted && _rdpTap && !CGEventTapIsEnabled(_rdpTap)) [self destroyRDPTap];
    if(!wanted || _rdpTap) return;
    CGEventMask mask=CGEventMaskBit(kCGEventFlagsChanged)|CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventKeyUp);
    _rdpPID=front.processIdentifier;
    WSRemoteReset(&_rdpLanguage,(int)_rdpLanguageShortcut);
    memset(_rdpHeldKeys,0,sizeof(_rdpHeldKeys)); _rdpHeldCount=0;
    _rdpWaitRelease=(CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState)&(kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskShift))!=0;
    _rdpTap=CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,kCGEventTapOptionDefault,mask,RDPCallback,(__bridge void *)self);
    if(!_rdpTap) {
        _lastRDPAttempt=[NSString stringWithFormat:@"%@ (%@): %@",front.localizedName,front.bundleIdentifier,WSLocalized(@"macOS не разрешила запустить обработчик RDP")];
        _rdpPID=0; return;
    }
    _rdpSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,_rdpTap,0);
    if(!_rdpSource) { [self destroyRDPTap]; return; }
    CFRunLoopAddSource(CFRunLoopGetMain(),_rdpSource,kCFRunLoopCommonModes);
    if(_rdpLanguageEnabled) { [self createPointerTap]; if(!_pointerTap) { [self destroyRDPTap]; return; } }
    _lastRDPAttempt=[NSString stringWithFormat:@"%@ (%@): %@ · %lu",front.localizedName,front.bundleIdentifier,WSLocalized(@"Обработчик RDP запущен. Назначений"),(unsigned long)_commandCount];
}
- (CGEventRef)remapRDP:(CGEventType)type event:(CGEventRef)event {
    if(type==kCGEventTapDisabledByUserInput) return event;
    if(type==kCGEventTapDisabledByTimeout) {
        if(!_rdpRecoveryPending) {
            _rdpRecoveryPending=YES;
            dispatch_async(dispatch_get_main_queue(),^{
                self->_rdpRecoveryPending=NO;
                [self destroyRDPTap]; [self frontChanged];
            });
        }
        return event;
    }
    int64_t tag=CGEventGetIntegerValueField(event,kCGEventSourceUserData);
    if(tag==RDPEventTag || tag==LanguageSwitchEventTag) return event;
    if(!_enabled || !self.rdpPermissionGranted || ![self isRDPTargetForeground]) {
        [self destroyRDPTap]; return event;
    }
    _rdpEventsSeen++;
    if(_diagnosticVisible) [self notifyDiagnostics];
    CGEventFlags physical=CGEventGetFlags(event);
    _rdpPhysicalFlags=physical;
    CGKeyCode code=(CGKeyCode)CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode);
    BOOL ordinaryKey=code<128 && !(code>=54 && code<=63) && (type==kCGEventKeyDown || type==kCGEventKeyUp);
    if(_rdpLanguageEnabled && ordinaryKey) {
        if(type==kCGEventKeyDown) {
            if(!_rdpHeldKeys[code]) { _rdpHeldKeys[code]=YES; _rdpHeldCount++; }
        } else if(_rdpHeldKeys[code]) { _rdpHeldKeys[code]=NO; _rdpHeldCount--; }
    }
    if(_rdpWaitRelease) {
        if(!(physical & (kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskShift))) {
            _rdpWaitRelease=NO;
        }
        return event;
    }
    const int identity[3]={2,1,0};
    const int *map=_rdpRemapEnabled?_rdpMap:identity;
    CGEventFlags mapped=WSRDPMapFlags(physical,map);
    if(_rdpLanguageEnabled) {
        if(ordinaryKey) {
            if(WSRemoteInterrupt(&_rdpLanguage)) [self transitionRDPFlags:mapped];
        } else if(type==kCGEventFlagsChanged) {
            uint32_t flags=0;
            if(physical & kCGEventFlagMaskShift) flags|=WS_SHIFT;
            if(physical & kCGEventFlagMaskCommand) flags|=WS_COMMAND;
            if(physical & kCGEventFlagMaskAlternate) flags|=WS_OPTION;
            if(physical & kCGEventFlagMaskControl) flags|=WS_CONTROL;
            if(physical & (kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp)) flags|=WS_OTHER;
            WSRemoteResult result=WSRemoteFlags(&_rdpLanguage,flags,_rdpHeldCount!=0);
            [self updatePointerMonitoring];
            if(result==WSRemoteHold) return NULL;
            if(result==WSRemoteFlush) { [self transitionRDPFlags:mapped]; return NULL; }
            if(result==WSRemoteFire) {
                // Prevent a lone Win/Alt release from opening Start/the menu.
                if((_rdpSentFlags & (kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate)) && !(_rdpSentFlags & kCGEventFlagMaskControl)) [self transitionRDPFlags:_rdpSentFlags|kCGEventFlagMaskControl];
                [self transitionRDPFlags:physical & kCGEventFlagMaskAlphaShift];
                CGEventFlags target=kCGEventFlagMaskShift|(_rdpLanguageTarget==1 ? kCGEventFlagMaskControl : kCGEventFlagMaskAlternate)|(physical & kCGEventFlagMaskAlphaShift);
                [self transitionRDPFlags:target];
                [self transitionRDPFlags:physical & kCGEventFlagMaskAlphaShift];
                _rdpLanguageSwitches++;
                return NULL;
            }
        }
    }
    if(type==kCGEventFlagsChanged) {
        if(code==57) { // Preserve Caps Lock even during a translated shortcut.
            CGEventFlags caps=physical & kCGEventFlagMaskAlphaShift;
            _rdpSentFlags=(_rdpSentFlags & ~kCGEventFlagMaskAlphaShift)|caps;
            if(_rdpAction<0 && mapped==physical) return event;
            CGEventSetFlags(event,_rdpAction>=0 ? _rdpSentFlags : mapped); [self postRDPEvent:event]; return NULL;
        }
        if(_rdpAction>=0) {
            BOOL released=(physical & WSCommandMask)==0;
            [self transitionRDPFlags:released ? physical & kCGEventFlagMaskAlphaShift : [self commandFlags:_rdpAction physical:physical]];
            if(released && !_rdpActionKeyHeld) _rdpAction=-1;
            return NULL;
        }
        CGKeyCode mappedCode=WSRDPMapCode(code,map);
        if(mappedCode==code && mapped==physical) { _rdpSentFlags=mapped; return event; }
        CGEventSetIntegerValueField(event,kCGKeyboardEventKeycode,mappedCode);
        CGEventSetFlags(event,mapped); _rdpSentFlags=mapped;
        [self postRDPEvent:event]; return NULL;
    }
    if(type!=kCGEventKeyDown && type!=kCGEventKeyUp) return event;
    if(code<128 && _rdpSuppressedKeys[code]) {
        if(type==kCGEventKeyUp) _rdpSuppressedKeys[code]=NO;
        return NULL;
    }
    if(_rdpAction>=0 && type==kCGEventKeyDown && code!=_rdpActionPhysical) {
        if(_rdpActionKeyHeld) {
            CGEventRef release=CGEventCreateKeyboardEvent(NULL,[self commandCode:_rdpAction],false);
            if(!release) return NULL;
            CGEventSetFlags(release,_rdpSentFlags); [self postRDPEvent:release]; CFRelease(release);
            if(_rdpActionPhysical<128) _rdpSuppressedKeys[_rdpActionPhysical]=YES;
        }
        _rdpAction=-1; _rdpActionKeyHeld=NO;
    }
    if(_rdpAction<0 && type==kCGEventKeyDown && _rdpShortcutsEnabled) {
        int action=[self rdpActionForCode:code flags:physical];
        if(action>=0) {
            _rdpCommandsMatched++;
            WSCommand definition=_commands[action];
            if(definition.count>1 && CGEventGetIntegerValueField(event,kCGKeyboardEventAutorepeat)) return NULL;
            // Allocate every prefix event before posting any part of a sequence.
            CGEventRef prefix[2*(WSStepLimit-1)]={0}; BOOL complete=YES;
            for(NSUInteger i=0;i+1<definition.count;i++) for(int side=0;side<2;side++) {
                prefix[i*2+side]=CGEventCreateKeyboardEvent(NULL,definition.steps[i].code,side==0);
                if(!prefix[i*2+side]) complete=NO;
            }
            if(!complete) { for(int i=0;i<2*(WSStepLimit-1);i++) if(prefix[i]) CFRelease(prefix[i]); return event; }
            CGEventFlags firstFlags=definition.steps[0].flags;
            CGEventFlags menuModifiers=kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate;
            if((_rdpSentFlags & menuModifiers & ~firstFlags) && !(_rdpSentFlags & kCGEventFlagMaskControl)) {
                [self transitionRDPFlags:_rdpSentFlags|kCGEventFlagMaskControl];
            }
            for(NSUInteger i=0;i+1<definition.count;i++) {
                CGEventFlags stepFlags=definition.steps[i].flags|(physical & kCGEventFlagMaskAlphaShift);
                [self transitionRDPFlags:stepFlags];
                for(int side=0;side<2;side++) { CGEventSetFlags(prefix[i*2+side],WSCommandKeyFlags(definition.steps[i].code,stepFlags)); [self postRDPEvent:prefix[i*2+side]]; CFRelease(prefix[i*2+side]); }
            }
            _rdpAction=action; _rdpActionPhysical=code; _rdpActionKeyHeld=YES; [self transitionRDPFlags:[self commandFlags:action physical:physical]]; }
    }
    if(_rdpAction>=0 && code!=_rdpActionPhysical) {
        [self transitionRDPFlags:mapped]; if(mapped==physical) return event; CGEventSetFlags(event,mapped); [self postRDPEvent:event]; return NULL;
    }
    if(_rdpAction>=0) {
        [self transitionRDPFlags:(physical & WSCommandMask) ? [self commandFlags:_rdpAction physical:physical] : physical & kCGEventFlagMaskAlphaShift];
        if(_commands[_rdpAction].count>1 && type==kCGEventKeyDown && CGEventGetIntegerValueField(event,kCGKeyboardEventAutorepeat)) return NULL;
        // The original is suppressed, so it can be posted directly without an extra copy.
        CGEventRef copy=event;
        CGEventSetFlags(copy,WSCommandKeyFlags([self commandCode:_rdpAction],_rdpSentFlags));
        if(code==_rdpActionPhysical) { CGEventSetIntegerValueField(copy,kCGKeyboardEventKeycode,[self commandCode:_rdpAction]); CGEventKeyboardSetUnicodeString(copy,0,NULL); }
        [self postRDPEvent:copy];
        if(code==_rdpActionPhysical) {
            _rdpActionKeyHeld=type==kCGEventKeyDown;
            if(!_rdpActionKeyHeld && !(physical & WSCommandMask)) { _rdpAction=-1; [self transitionRDPFlags:physical & kCGEventFlagMaskAlphaShift]; }
        }
        return NULL;
    }
    [self transitionRDPFlags:mapped]; if(mapped==physical) return event; CGEventSetFlags(event,mapped); [self postRDPEvent:event]; return NULL;
}
- (void)destroyTaps {
    [self clearLocalHeldKeys];
    _pointerMonitoring=NO;
    if(_pointerSource) { CFRunLoopRemoveSource(CFRunLoopGetMain(),_pointerSource,kCFRunLoopCommonModes); CFRelease(_pointerSource); _pointerSource=NULL; }
    if(_pointerTap) { CFMachPortInvalidate(_pointerTap); CFRelease(_pointerTap); _pointerTap=NULL; }
    if(_flagsSource) { CFRunLoopRemoveSource(CFRunLoopGetMain(),_flagsSource,kCFRunLoopCommonModes); CFRelease(_flagsSource); _flagsSource=NULL; }
    if(_flagsTap) { CFMachPortInvalidate(_flagsTap); CFRelease(_flagsTap); _flagsTap=NULL; }
}
- (void)dealloc {
    [self destroyRDPTap]; [self destroyTaps];
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    for(id token in _observers) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:token];
}
@end
static CGEventRef FlagsCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx) {
    @autoreleasepool { [(__bridge LanguageEngine *)ctx observeFlags:t event:e]; } return e;
}

static CGEventRef RDPCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx) {
    @autoreleasepool { return [(__bridge LanguageEngine *)ctx remapRDP:t event:e]; }
}

static CGEventRef PointerCallback(CGEventTapProxy p,CGEventType t,CGEventRef e,void *ctx) {
    @autoreleasepool { [(__bridge LanguageEngine *)ctx observePointer:t event:e]; } return e;
}

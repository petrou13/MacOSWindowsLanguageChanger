#import <Foundation/Foundation.h>
#import "Localization.h"
NS_ASSUME_NONNULL_BEGIN
@interface LanguageEngine : NSObject
@property(nonatomic) NSInteger shortcut;
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL localSwitchEnabled;
@property(nonatomic) BOOL indicatorEnabled;
- (void)configureRDPCommands:(NSArray<NSDictionary<NSString *,id> *> *)commands;
@property(nonatomic) BOOL diagnosticVisible;
@property(nonatomic) BOOL excludeRDP;
@property(nonatomic) NSInteger accessMode;
@property(nonatomic) BOOL rdpLanguageEnabled;
@property(nonatomic) NSInteger rdpLanguageShortcut;
@property(nonatomic) NSInteger rdpLanguageTarget;
@property(nonatomic) BOOL rdpRemapEnabled;
@property(nonatomic) BOOL rdpShortcutsEnabled;
@property(nonatomic,readonly) BOOL rdpActive;
@property(nonatomic,readonly) BOOL rdpClientFocused;
@property(nonatomic,readonly) NSString *rdpDiagnostic;
@property(nonatomic,readonly) NSArray<NSDictionary<NSString *,id> *> *rdpApplications;
@property(nonatomic,readonly) NSString *rdpApplicationError;
- (void)setRDPApplicationEnabled:(BOOL)enabled identifier:(NSString *)identifier;
- (void)removeRDPApplication:(NSString *)identifier;
- (void)addRDPApplication:(NSURL *)url;
@property(nonatomic,readonly) BOOL rdpPermissionGranted;
- (NSInteger)rdpDestination:(NSInteger)source;
- (void)setRDPDestination:(NSInteger)destination source:(NSInteger)source;
@property(nonatomic,readonly) NSArray<NSDictionary<NSString *,id> *> *rdpActions;
- (NSArray<NSDictionary<NSString *,id> *> *)rdpShortcutChoices:(NSInteger)action;
- (NSInteger)rdpShortcut:(NSInteger)action;
@property(nonatomic,readonly) BOOL remote;
@property(nonatomic,readonly) BOOL permitted;
@property(nonatomic,readonly) BOOL listening;
@property(nonatomic,readonly) BOOL systemSwitchPermitted;
@property(nonatomic,readonly) NSString *systemSwitchStatus;
@property(nonatomic,readonly) NSString *languageName;
@property(nonatomic,readonly) NSString *languageCode;
@property(nonatomic,readonly) NSString *message;
@property(nonatomic,readonly) NSString *diagnostic;
@property(nonatomic,readonly) NSArray<NSDictionary<NSString *,NSString *> *> *inputSources;
@property(nonatomic,readonly) NSString *currentSourceID;
- (void)start;
- (void)stop;
- (void)recheck;
- (void)refreshLocalization;
- (void)requestPermission;
- (void)requestSystemSwitchPermission;
- (void)selectSource:(NSString *)identifier;
- (void)switchLanguage;
@end
NS_ASSUME_NONNULL_END

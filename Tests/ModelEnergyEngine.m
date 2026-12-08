#import "ModelEnergyBridge.h"
@implementation ModelEnergyEngine
- (NSString *)languageCode { return self.testLanguageCode ?: @"EN"; }
- (NSString *)currentSourceID { return [self.languageCode isEqual:@"RU"] ? @"test.ru" : @"test.en"; }
- (NSArray *)inputSources { return @[@{@"id":@"test.en",@"name":@"English"},@{@"id":@"test.ru",@"name":@"Русская"}]; }
- (void)start {}
- (void)recheck {}
- (void)frontChanged {}
- (void)configureRDPCommands:(NSArray *)commands {}
- (BOOL)permitted { return YES; }
- (BOOL)systemSwitchPermitted { return YES; }
- (BOOL)rdpPermissionGranted { return YES; }
@end

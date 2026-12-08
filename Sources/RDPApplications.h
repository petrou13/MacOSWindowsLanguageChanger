#import <Foundation/Foundation.h>
static BOOL WSRDPApplicationMatches(NSString *identifier,NSArray<NSDictionary *> *applications) {
    identifier=identifier.lowercaseString ?: @"";
    if(!identifier.length) return NO;
    for(NSDictionary *item in applications) {
        if(![item[@"enabled"] boolValue]) continue;
        NSString *selected=[item[@"id"] lowercaseString];
        if(!selected.length) continue;
        if([selected isEqualToString:@"com.microsoft.rdc."] && [identifier hasPrefix:selected]) return YES;
        if([selected isEqualToString:@"com.microsoft.windowsapp"] && ([identifier isEqualToString:selected] || [identifier hasPrefix:[selected stringByAppendingString:@"."]])) return YES;
        if([identifier isEqualToString:selected]) return YES;
    }
    return NO;
}

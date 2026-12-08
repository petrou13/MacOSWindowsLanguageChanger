#import <ApplicationServices/ApplicationServices.h>
#import <Foundation/Foundation.h>
#define WSCommandLimit 128
#define WSStepLimit 5
typedef struct { CGKeyCode code; CGEventFlags flags; } WSCommandStep;
typedef struct { CGKeyCode source; CGEventFlags modifiers; BOOL reverse; NSUInteger count; WSCommandStep steps[WSStepLimit]; } WSCommand;
static const CGEventFlags WSCommandMask=kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn;
static inline BOOL WSReadStep(id value,WSCommandStep *step,BOOL source) {
    if(![value isKindOfClass:NSDictionary.class] || ![value[@"code"] isKindOfClass:NSNumber.class] || ![value[@"flags"] isKindOfClass:NSNumber.class]) return NO;
    NSInteger code=[value[@"code"] integerValue]; CGEventFlags flags=[value[@"flags"] unsignedLongLongValue];
    if(code<0 || code>=127 || (code>=54 && code<=63) || (flags & ~WSCommandMask)) return NO;
    if(source && !(flags & (kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl))) return NO;
    *step=(WSCommandStep){(CGKeyCode)code,flags}; return YES;
}
static inline BOOL WSReadCommand(id value,WSCommand *command) {
    if(![value isKindOfClass:NSDictionary.class]) return NO;
    WSCommandStep source; if(!WSReadStep(value[@"source"],&source,YES)) return NO;
    id steps=value[@"steps"]; if(![steps isKindOfClass:NSArray.class] || ![steps count] || [steps count]>WSStepLimit) return NO;
    if(value[@"reverse"] && ![value[@"reverse"] isKindOfClass:NSNumber.class]) return NO;
    WSCommand parsed={.source=source.code,.modifiers=source.flags,.reverse=[value[@"reverse"] boolValue],.count=[steps count]};
    for(NSUInteger i=0;i<parsed.count;i++) if(!WSReadStep(steps[i],&parsed.steps[i],NO)) return NO;
    *command=parsed; return YES;
}
static inline unsigned WSModifierIndex(CGEventFlags flags) {
    return (!!(flags & kCGEventFlagMaskCommand)) | ((!!(flags & kCGEventFlagMaskAlternate))<<1) | ((!!(flags & kCGEventFlagMaskControl))<<2) | ((!!(flags & kCGEventFlagMaskShift))<<3) | ((!!(flags & kCGEventFlagMaskSecondaryFn))<<4);
}
static inline CGEventFlags WSCommandTargetFlags(WSCommand command,CGEventFlags physical) {
    CGEventFlags flags=command.steps[command.count-1].flags|(physical & kCGEventFlagMaskAlphaShift);
    if(command.reverse) flags |= physical & kCGEventFlagMaskShift;
    return flags;
}
static inline void WSBuildCommandLookup(const WSCommand commands[WSCommandLimit],NSUInteger count,int16_t lookup[128][32]) {
    memset(lookup,-1,128*32*sizeof(int16_t));
    for(NSUInteger i=0;i<count && i<WSCommandLimit;i++) {
        unsigned flags=WSModifierIndex(commands[i].modifiers);
        if(lookup[commands[i].source][flags]<0) lookup[commands[i].source][flags]=(int16_t)i;
        if(commands[i].reverse && !(commands[i].modifiers & kCGEventFlagMaskShift) && lookup[commands[i].source][flags|8]<0) lookup[commands[i].source][flags|8]=(int16_t)i;
    }
}
static inline int WSFindCommand(const int16_t lookup[128][32],CGKeyCode code,CGEventFlags flags) {
    if(code>=128 || (flags & kCGEventFlagMaskHelp)) return -1;
    return lookup[code][WSModifierIndex(flags)];
}
static inline CGEventFlags WSCommandKeyFlags(CGKeyCode code,CGEventFlags modifiers) {
    BOOL keypad=code==65 || code==67 || code==69 || code==71 || code==75 || code==76 || code==78 || code==81 || (code>=82 && code<=89) || code==91 || code==92;
    return modifiers | (keypad ? kCGEventFlagMaskNumericPad : 0);
}

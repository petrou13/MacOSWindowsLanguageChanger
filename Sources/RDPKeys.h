#import <ApplicationServices/ApplicationServices.h>
#import "RDPShortcutCatalog.h"
// Index order: Command, Option, Control. Destination order: Control, Alt, Windows.
static const CGEventFlags WSRDPFlags[3]={kCGEventFlagMaskControl,kCGEventFlagMaskAlternate,kCGEventFlagMaskCommand};
static const CGKeyCode WSRDPCodes[3][2]={{59,62},{58,61},{55,54}};
static const CGEventFlags WSRDPSides[3][2]={{1,0x2000},{0x20,0x40},{8,0x10}};
static inline int WSRDPSource(CGKeyCode code,int *side) {
    for(int i=0;i<3;i++) for(int s=0;s<2;s++) {
        int source=i==0?2:i==2?0:1;
        if(WSRDPCodes[source][s]==code) { if(side) *side=s; return i; }
    }
    return -1;
}
static inline CGEventFlags WSRDPMapFlags(CGEventFlags flags,const int map[3]) {
    CGEventFlags result=flags & ~(kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|0x2079ULL);
    for(int i=0;i<3;i++) {
        int src=i==0?2:i==2?0:1;
        if(!(flags & WSRDPFlags[src])) continue;
        result|=WSRDPFlags[map[i]];
        CGEventFlags sides=flags & (WSRDPSides[src][0]|WSRDPSides[src][1]);
        for(int s=0;s<2;s++) if((sides & WSRDPSides[src][s]) || (!sides && s==0)) result|=WSRDPSides[map[i]][s];
    }
    return result;
}
static inline CGKeyCode WSRDPMapCode(CGKeyCode code,const int map[3]) {
    int side=0,source=WSRDPSource(code,&side);
    return source<0 ? code : WSRDPCodes[map[source]][side];
}
static inline int WSRDPAction(CGKeyCode code,CGEventFlags flags,const int shortcuts[WSRDPActionCount]) {
    CGEventFlags mask=kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp;
    for(int i=0;i<WSRDPActionCount;i++) {
        int source=shortcuts[i]-1;
        if(source<0 || source>=WSRDPSourceCount) continue;
        CGEventFlags actionMask=WSRDPShortcutActions[i].reverse ? mask & ~kCGEventFlagMaskShift : mask;
        if(code==WSRDPShortcutSources[source].code && (flags & actionMask)==(WSRDPShortcutSources[source].flags & actionMask)) return i;
    }
    return -1;
}
static inline bool WSRDPSourceHeld(int source,CGEventFlags flags) {
    if(source<0 || source>=WSRDPSourceCount) return false;
    CGEventFlags required=WSRDPShortcutSources[source].flags;
    return required && (flags & required)==required;
}
static inline CGKeyCode WSRDPActionCode(int action) { return WSRDPShortcutActions[action].code; }
static inline CGEventFlags WSRDPActionFlags(int action,CGEventFlags physical) {
    CGEventFlags target=WSRDPShortcutActions[action].flags | (physical & kCGEventFlagMaskAlphaShift);
    if(WSRDPShortcutActions[action].reverse) target |= physical & (kCGEventFlagMaskShift|6);
    return target;
}

static inline CGEventFlags WSRDPNormalize(CGEventFlags flags) {
    for(int i=0;i<3;i++) {
        CGEventFlags sides=WSRDPSides[i][0]|WSRDPSides[i][1];
        if(!(flags & WSRDPFlags[i])) flags &= ~sides;
        else if(!(flags & sides)) flags |= WSRDPSides[i][0];
    }
    if(!(flags & kCGEventFlagMaskShift)) flags &= ~6ULL;
    else if(!(flags & 6)) flags |= 2;
    return flags;
}
// RDP clients inspect device-side flags on key events as well as flagsChanged.
// Logical command flags intentionally omit these bits; restore them only at delivery.
static inline CGEventFlags WSRDPPostedFlags(CGEventFlags flags,CGEventFlags physical) {
    CGEventFlags logical=kCGEventFlagMaskAlphaShift|kCGEventFlagMaskShift|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskCommand|kCGEventFlagMaskNumericPad|kCGEventFlagMaskHelp|kCGEventFlagMaskSecondaryFn;
    CGEventFlags base=physical & ~(logical|0x207fULL);
    return WSRDPNormalize(flags)|base|kCGEventFlagMaskNonCoalesced;
}
typedef struct { CGKeyCode code; CGEventFlags flags; bool down; } WSRDPTransition;
static inline int WSRDPTransitions(CGEventFlags before,CGEventFlags after,WSRDPTransition out[18]) {
    CGEventFlags current=WSRDPNormalize(before),target=WSRDPNormalize(after);
    int count=0;
    for(int pass=0;pass<2;pass++) for(int i=0;i<9;i++) {
        CGEventFlags bit,aggregate; CGKeyCode code;
        if(i<6) { int m=i/2,side=i%2; bit=WSRDPSides[m][side]; aggregate=WSRDPFlags[m]; code=WSRDPCodes[m][side]; }
        else if(i<8) { bit=i==6?2:4; aggregate=kCGEventFlagMaskShift; code=i==6?56:60; }
        else { bit=aggregate=kCGEventFlagMaskSecondaryFn; code=63; }
        if(!!(current & bit)==!!(target & bit) || !!(target & bit)!=pass) continue;
        current=pass?(current|bit):(current&~bit);
        CGEventFlags both=i<6?(WSRDPSides[i/2][0]|WSRDPSides[i/2][1]):i<8?6:bit;
        if(current & both) current |= aggregate; else current &= ~aggregate;
        out[count++]=(WSRDPTransition){code,current,pass};
    }
    return count;
}

static inline bool WSRDPValidCustom(CGKeyCode code,CGEventFlags flags) {
    CGEventFlags modifiers=kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl;
    return code<127 && !(code>=54 && code<=63) && (flags & modifiers) && !(flags & ~(modifiers|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn));
}
static inline bool WSRDPChordMatches(CGKeyCode code,CGEventFlags flags,CGKeyCode expected,CGEventFlags required,bool reverse) {
    CGEventFlags mask=kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn|kCGEventFlagMaskHelp;
    if(reverse && !(required & kCGEventFlagMaskShift)) mask &= ~kCGEventFlagMaskShift;
    return code==expected && (flags & mask)==required;
}
static inline bool WSRDPChordsOverlap(CGKeyCode a,CGEventFlags af,bool ar,CGKeyCode b,CGEventFlags bf,bool br) {
    return WSRDPChordMatches(a,af,b,bf,br) || WSRDPChordMatches(b,bf,a,af,ar);
}

static inline int WSRDPCreatePrefixEvents(int action,CGEventFlags physical,CGEventRef events[2]) {
    events[0]=NULL; events[1]=NULL;
    if(action<0 || action>=WSRDPActionCount || !WSRDPShortcutActions[action].hasPrefix) return 0;
    WSRDPShortcutAction definition=WSRDPShortcutActions[action];
    for(int i=0;i<2;i++) {
        events[i]=CGEventCreateKeyboardEvent(NULL,definition.prefixCode,i==0);
        if(!events[i]) { if(events[0]) CFRelease(events[0]); events[0]=NULL; return 0; }
        CGEventSetFlags(events[i],definition.prefixFlags|(physical & kCGEventFlagMaskAlphaShift));
    }
    return 2;
}

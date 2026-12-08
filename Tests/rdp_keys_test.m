#import "../Sources/RDPKeys.h"
#import "../Sources/RDPApplications.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    @autoreleasepool {
        NSArray *apps=@[@{@"id":@"com.microsoft.rdc.",@"enabled":@YES},@{@"id":@"com.microsoft.windowsapp",@"enabled":@YES},@{@"id":@"test.custom.rdp",@"enabled":@YES},@{@"id":@"test.disabled",@"enabled":@NO}];
        assert(WSRDPApplicationMatches(@"com.microsoft.rdc.macos",apps));
        assert(WSRDPApplicationMatches(@"com.microsoft.rdc.macos.beta",apps));
        assert(WSRDPApplicationMatches(@"COM.MICROSOFT.WINDOWSAPP",apps));
        assert(WSRDPApplicationMatches(@"com.microsoft.windowsapp.beta",apps));
        assert(WSRDPApplicationMatches(@"test.custom.rdp",apps));
        assert(!WSRDPApplicationMatches(@"test.custom.rdp.helper",apps));
        assert(!WSRDPApplicationMatches(@"test.disabled",apps));
        assert(!WSRDPApplicationMatches(@"com.microsoft.windowsapplication",apps));
        assert(!WSRDPApplicationMatches(@"com.apple.finder",apps));
        assert(!WSRDPApplicationMatches(@"",apps));
        assert(!WSRDPApplicationMatches(@"com.microsoft.rdc.macos",@[]));
    }
    const CGEventFlags mask=kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskControl;
    const int identity[3]={2,1,0};
    int cycles=0;
    for(int a=0;a<3;a++) for(int b=0;b<3;b++) for(int c=0;c<3;c++) {
        if(a==b || a==c || b==c) continue;
        int map[3]={a,b,c};
        for(int flags=0;flags<256;flags++) {
            CGEventFlags physical=kCGEventFlagMaskAlphaShift|kCGEventFlagMaskNumericPad;
            for(int i=0;i<3;i++) {
                int src=i==0?2:i==2?0:1;
                if(flags & (1<<i)) physical |= WSRDPFlags[src]|WSRDPSides[src][(flags>>(i+3))&1];
            }
            if(flags & 64) physical |= kCGEventFlagMaskShift|4;
            if(flags & 128) physical |= kCGEventFlagMaskSecondaryFn;
            CGEventFlags mapped=WSRDPMapFlags(physical,map);
            assert((WSRDPMapFlags(physical,identity))==physical);
            for(int i=0;i<3;i++) {
                int src=i==0?2:i==2?0:1;
                assert(!!(mapped & WSRDPFlags[map[i]])==!!(physical & WSRDPFlags[src]));
                for(int side=0;side<2;side++) assert(WSRDPMapCode(WSRDPCodes[src][side],map)==WSRDPCodes[map[i]][side]);
            }
            assert((mapped & ~(mask|0x2079ULL))==(physical & ~(mask|0x2079ULL)));
            WSRDPTransition events[18];
            int count=WSRDPTransitions(mapped,0,events);
            CGEventFlags last=mapped;
            for(int i=0;i<count;i++) { assert(!events[i].down); last=events[i].flags; }
            assert(!(last & (mask|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn|0x207fULL)));
            last=mapped;
            count=WSRDPTransitions(mapped,physical,events);
            int presses=0;
            for(int i=0;i<count;i++) {
                if(events[i].down) presses=1; else assert(!presses);
                last=events[i].flags;
            }
            assert(WSRDPNormalize(last)==WSRDPNormalize(physical));
            cycles++;
        }
    }
    int shortcuts[WSRDPActionCount];
    for(int i=0;i<WSRDPActionCount;i++) shortcuts[i]=WSRDPShortcutActions[i].initial;
    for(int i=0;i<WSRDPSourceCount;i++) for(int j=i+1;j<WSRDPSourceCount;j++)
        assert(WSRDPShortcutSources[i].code!=WSRDPShortcutSources[j].code || WSRDPShortcutSources[i].flags!=WSRDPShortcutSources[j].flags);
    for(int action=0;action<WSRDPActionCount;action++) {
        WSRDPShortcutAction a=WSRDPShortcutActions[action];
        int src=shortcuts[action]-1;
        WSRDPShortcutSource source=WSRDPShortcutSources[src];
        assert(WSRDPAction(source.code,source.flags,shortcuts)==action);
        assert(WSRDPAction(source.code,source.flags|kCGEventFlagMaskSecondaryFn,shortcuts)==-1);
        assert(WSRDPSourceHeld(src,source.flags));
        assert(!WSRDPSourceHeld(src,0));
        assert(WSRDPActionCode(action)==a.code);
        CGEventFlags physical=source.flags|kCGEventFlagMaskAlphaShift;
        CGEventFlags expected=a.flags|kCGEventFlagMaskAlphaShift;
        if(a.reverse) expected|=physical & kCGEventFlagMaskShift;
        assert(WSRDPActionFlags(action,physical)==expected);
        if(a.reverse) assert(WSRDPAction(source.code,source.flags|kCGEventFlagMaskShift,shortcuts)==action);
        for(int choice=0;choice<6;choice++) {
            int n=a.choices[choice]; if(!n) continue;
            assert(n>0 && n<=WSRDPSourceCount);
            int assigned[WSRDPActionCount]={0}; assigned[action]=n;
            WSRDPShortcutSource custom=WSRDPShortcutSources[n-1];
            assert(WSRDPAction(custom.code,custom.flags,assigned)==action);
        }
    }
    // Shift must distinguish undo/redo, next/previous match, and find/find-in-files.
    assert(WSRDPAction(6,kCGEventFlagMaskCommand,shortcuts)==8);
    assert(WSRDPAction(6,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,shortcuts)==9);
    assert(WSRDPActionFlags(9,kCGEventFlagMaskCommand|kCGEventFlagMaskShift)==kCGEventFlagMaskControl);
    assert(WSRDPAction(5,kCGEventFlagMaskCommand,shortcuts)==21);
    assert(WSRDPAction(5,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,shortcuts)==22);
    assert(WSRDPAction(3,kCGEventFlagMaskCommand,shortcuts)==10);
    assert(WSRDPAction(3,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,shortcuts)==23);
    assert(WSRDPActionCount==30);
    assert(WSRDPShortcutActions[29].hasPrefix);
    assert(WSRDPShortcutActions[29].prefixCode==40);
    assert(WSRDPShortcutActions[29].prefixFlags==kCGEventFlagMaskControl);
    assert(WSRDPActionCode(29)==32);
    CGEventRef prefix[2];
    assert(WSRDPCreatePrefixEvents(0,0,prefix)==0);
    assert(WSRDPCreatePrefixEvents(29,kCGEventFlagMaskAlphaShift,prefix)==2);
    for(int i=0;i<2;i++) {
        assert(CGEventGetType(prefix[i])==(i==0?kCGEventKeyDown:kCGEventKeyUp));
        assert(CGEventGetIntegerValueField(prefix[i],kCGKeyboardEventKeycode)==40);
        assert(CGEventGetFlags(prefix[i])==(kCGEventFlagMaskControl|kCGEventFlagMaskAlphaShift));
        CFRelease(prefix[i]);
    }
    assert(WSRDPValidCustom(11,kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate));
    assert(WSRDPValidCustom(53,kCGEventFlagMaskCommand));
    assert(WSRDPValidCustom(96,kCGEventFlagMaskCommand|kCGEventFlagMaskSecondaryFn));
    assert(!WSRDPValidCustom(11,0));
    assert(!WSRDPValidCustom(11,kCGEventFlagMaskShift));
    assert(!WSRDPValidCustom(55,kCGEventFlagMaskCommand));
    assert(!WSRDPValidCustom(127,kCGEventFlagMaskCommand));
    assert(WSRDPChordMatches(11,kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate,11,kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate,false));
    assert(!WSRDPChordMatches(11,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,11,kCGEventFlagMaskCommand,false));
    assert(WSRDPChordsOverlap(48,kCGEventFlagMaskCommand,true,48,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,false));
    assert(!WSRDPChordsOverlap(48,kCGEventFlagMaskCommand,false,48,kCGEventFlagMaskCommand|kCGEventFlagMaskShift,false));
    assert(!WSRDPChordsOverlap(8,kCGEventFlagMaskCommand,false,9,kCGEventFlagMaskCommand,false));
    int disabled[WSRDPActionCount]={0};
    assert(WSRDPAction(48,kCGEventFlagMaskCommand,disabled)==-1);
    assert(WSRDPMapCode(13,identity)==13);
    puts("RDP mappings passed: 6 permutations, 1536 flag combinations, both sides, full releases, 30 actions and all alternative bindings, exact Shift matching and reverse direction.");
    assert(cycles==1536);
    return 0;
}

#import "../Sources/RDPCommands.h"
#import "../Sources/RDPKeys.h"
#import "../Sources/Chord.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    @autoreleasepool {
        CGEventFlags cmd=kCGEventFlagMaskCommand,ctrl=kCGEventFlagMaskControl,shift=kCGEventFlagMaskShift;
        // Output events must carry target-side device bits, never source-side ones.
        CGEventFlags physical=cmd|8|kCGEventFlagMaskNonCoalesced;
        CGEventFlags wire=WSRDPPostedFlags(ctrl,physical);
        assert((wire & ctrl) && (wire & 1) && !(wire & (cmd|8)));
        assert(wire & kCGEventFlagMaskNonCoalesced);
        assert((WSRDPPostedFlags(0,physical) & (cmd|ctrl|0x207f))==0);
        assert(WSRDPPostedFlags(ctrl|0x2000,physical) & 0x2000); // Right Control retained.
        assert(!(WSRDPPostedFlags(ctrl|0x2000,physical) & 1));
        assert(WSRDPPostedFlags(ctrl|kCGEventFlagMaskNumericPad,physical) & kCGEventFlagMaskNumericPad);
        WSCommand commands[WSCommandLimit]={0}; int16_t lookup[128][32];
        NSDictionary *step=@{@"code":@48,@"flags":@(kCGEventFlagMaskAlternate)};
        NSDictionary *window=@{@"source":@{@"code":@48,@"flags":@(cmd)},@"steps":@[step],@"reverse":@YES};
        assert(WSReadCommand(window,&commands[0]));
        NSDictionary *sequence=@{@"source":@{@"code":@44,@"flags":@(cmd|kCGEventFlagMaskAlternate)},@"steps":@[@{@"code":@40,@"flags":@(ctrl)},@{@"code":@32,@"flags":@(ctrl)}]};
        assert(WSReadCommand(sequence,&commands[1]));
        NSDictionary *uncomment=@{@"source":@{@"code":@44,@"flags":@(cmd)},@"steps":@[@{@"code":@75,@"flags":@(ctrl|shift)}]};
        assert(WSReadCommand(uncomment,&commands[2]));
        assert(WSCommandKeyFlags(75,ctrl)==(ctrl|kCGEventFlagMaskNumericPad));
        assert(WSCommandKeyFlags(44,ctrl)==ctrl);
        assert(commands[2].steps[0].code==75); // Keypad divide, distinct from slash (44).
        WSBuildCommandLookup(commands,3,lookup);
        assert(WSFindCommand(lookup,48,cmd)==0);
        assert(WSFindCommand(lookup,48,cmd|shift)==0);
        assert(WSFindCommand(lookup,48,cmd|ctrl)==-1);
        assert(WSFindCommand(lookup,48,cmd|kCGEventFlagMaskAlphaShift)==0);
        assert(WSFindCommand(lookup,44,cmd|kCGEventFlagMaskAlternate)==1);
        assert(WSFindCommand(lookup,44,cmd|kCGEventFlagMaskAlternate|shift)==-1);
        assert(WSFindCommand(lookup,44,cmd|kCGEventFlagMaskHelp)==-1);
        assert(WSFindCommand(lookup,65535,cmd)==-1);
        CGEventFlags target=WSCommandTargetFlags(commands[0],cmd|shift|kCGEventFlagMaskAlphaShift);
        assert(target==(kCGEventFlagMaskAlternate|shift|kCGEventFlagMaskAlphaShift));
        WSRDPTransition transitions[18]; int count=WSRDPTransitions(target,0,transitions);
        assert(count>0 && transitions[count-1].flags==kCGEventFlagMaskAlphaShift);
        assert(commands[1].count==2 && commands[1].steps[0].code==40 && commands[1].steps[1].code==32);
        WSCommand invalid;
        assert(!WSReadCommand(@{},&invalid));
        assert(!WSReadCommand(@{@"source":@{@"code":@56,@"flags":@(cmd)},@"steps":@[step]},&invalid));
        assert(!WSReadCommand(@{@"source":@{@"code":@0,@"flags":@0},@"steps":@[step]},&invalid));
        assert(!WSReadCommand(@{@"source":window[@"source"],@"steps":@[step],@"reverse":@[]},&invalid));
        assert(!WSReadCommand(@{@"source":window[@"source"],@"steps":@[step,step,step,step,step,step]},&invalid));
        for(int i=0;i<1000000;i++) {
            assert(WSFindCommand(lookup,48,cmd|((i&1)?shift:0))==0);
            assert(WSFindCommand(lookup,44,cmd|kCGEventFlagMaskAlternate)==1);
            assert(WSFindCommand(lookup,8,ctrl)==-1);
        }
        WSChord chord; WSReset(&chord,WS_SHIFT|WS_COMMAND);
        for(int i=0;i<1000000;i++) {
            assert(!WSFlags(&chord,WS_SHIFT)); assert(!WSFlags(&chord,WS_SHIFT|WS_COMMAND));
            assert(!WSFlags(&chord,WS_COMMAND)); assert(WSFlags(&chord,0));
        }
        WSResetAfterFocus(&chord,WS_SHIFT|WS_COMMAND,true);
        assert(!WSFlags(&chord,WS_SHIFT|WS_COMMAND)); assert(!WSFlags(&chord,WS_COMMAND)); assert(!WSFlags(&chord,0));
        assert(!WSFlags(&chord,WS_SHIFT)); assert(!WSFlags(&chord,WS_SHIFT|WS_COMMAND)); assert(WSFlags(&chord,0));
        puts("Compiled RDP commands passed: 3 million lookups, 1 million language gestures, sequences, keypad divide, reverse Shift, Caps Lock, invalid configurations and modifier release. No events posted.");
    }
}

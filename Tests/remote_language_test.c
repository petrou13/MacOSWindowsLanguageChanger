#include "../Sources/RemoteLanguage.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    WSRemoteLanguage s;
    for(int choice=0;choice<3;choice++) for(int order=0;order<2;order++) {
        uint32_t target=WSRemoteTarget(choice), other=target & ~WS_SHIFT;
        for(int i=0;i<10000;i++) {
            WSRemoteReset(&s,choice);
            assert(WSRemoteFlags(&s,order?other:WS_SHIFT,false)==WSRemotePass);
            assert(WSRemoteFlags(&s,target,false)==WSRemoteHold);
            assert(WSRemoteFlags(&s,order?WS_SHIFT:other,false)==WSRemoteHold);
            assert(WSRemoteFlags(&s,0,false)==WSRemoteFire);
            assert(WSRemoteFlags(&s,0,false)==WSRemotePass);
        }
        WSRemoteReset(&s,choice);
        WSRemoteFlags(&s,target,false);
        assert(WSRemoteInterrupt(&s)); // A letter, click or scroll restores original modifiers.
        assert(WSRemoteFlags(&s,0,false)==WSRemotePass);
        WSRemoteReset(&s,choice);
        assert(WSRemoteFlags(&s,target,true)==WSRemotePass); // Already typing.
        assert(WSRemoteFlags(&s,0,false)==WSRemotePass);
        WSRemoteReset(&s,choice);
        WSRemoteFlags(&s,target,false);
        assert(WSRemoteFlags(&s,target|WS_OTHER,false)==WSRemoteFlush);
        assert(WSRemoteFlags(&s,0,false)==WSRemotePass);
        WSRemoteReset(&s,choice);
        WSRemoteFlags(&s,target,false);
        WSRemoteReset(&s,choice); // Focus change, sleep, pause or settings change cancels.
        assert(WSRemoteFlags(&s,0,false)==WSRemotePass);
    }
    puts("Remote layout gesture passed: 60,000 gestures, both orders, no timeout, typing/pointer/focus cancellation, exactly once.");
}

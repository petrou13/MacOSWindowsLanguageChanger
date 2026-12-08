#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../Sources/PermissionCache.h"
#include "../Sources/EnergyPolicy.h"
#include "../Sources/Chord.h"
typedef struct { int calls[WSPermissionCount]; bool allow; } Probe;
static bool query(int kind,void *context) { Probe *p=context;p->calls[kind]++;return p->allow; }
int main(void) {
 WSPermissionCache c={0};Probe p={.allow=true};
 for(int i=0;i<100000;i++)assert(WSCachedPermission(&c,WSPermissionPost,10.0,query,&p));
 assert(p.calls[WSPermissionPost]==1);
 p.allow=false;
 assert(WSCachedPermission(&c,WSPermissionPost,10.999,query,&p));
 assert(!WSCachedPermission(&c,WSPermissionPost,11.0,query,&p));
 assert(p.calls[WSPermissionPost]==2);
 p.allow=true;assert(!WSCachedPermission(&c,WSPermissionPost,11.5,query,&p));
 assert(WSCachedPermission(&c,WSPermissionPost,12,query,&p));
 assert(WSCachedPermission(&c,WSPermissionListen,12,query,&p));
 assert(p.calls[WSPermissionListen]==1);
 p.allow=false;assert(!WSCachedPermission(&c,WSPermissionListen,1,query,&p)); // clock reset
 memset(&c,0,sizeof(c));assert(!WSCachedPermission(&c,WSPermissionPost,12.001,query,&p)); // explicit invalidate
 assert(!WSCachedPermission(&c,-1,1,query,&p));
 assert(!WSCachedPermission(&c,WSPermissionCount,1,query,&p));
 // A typing burst spanning 10 seconds never schedules idle work and queries at most 10 times.
 memset(&c,0,sizeof(c));memset(&p,0,sizeof(p));
 for(int i=0;i<10000;i++)WSCachedPermission(&c,WSPermissionAccessibility,i/1000.0,query,&p);
 assert(p.calls[WSPermissionAccessibility]==10);
 WSChord chord;WSReset(&chord,WS_SHIFT|WS_COMMAND);
 assert(!WSPointerMonitoringWanted(true,true,false,true,chord.previous));
 assert(!WSFlags(&chord,WS_SHIFT));assert(WSPointerMonitoringWanted(true,true,false,true,chord.previous));
 assert(!WSFlags(&chord,WS_SHIFT|WS_COMMAND));WSInterrupt(&chord);
 assert(!WSFlags(&chord,0));assert(!WSPointerMonitoringWanted(true,true,false,true,chord.previous));
 for(int mask=0;mask<16;mask++)assert(WSPointerMonitoringWanted(mask&1,mask&2,mask&4,mask&8,1)==(mask==11));
 puts("PASS: permission expiry/revoke/regrant/invalidation, 100000-event burst, pointer lifecycle and gesture cancellation");
}

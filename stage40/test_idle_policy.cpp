#include "idle_policy.h"
#include <iostream>
using namespace recovery_policy;
int main() {
    unsigned count=0;
    for(unsigned mask=0;mask<128;++mask) {
        const bool known=mask&1, hardware=mask&2, down=mask&4, media=mask&8,
                   routes=mask&16, unsafe=mask&32, addresses=mask&64;
        const bool expected=mask==(1u|4u|16u|64u);
        if(dormantInterface(known,hardware,down,media,routes,unsafe,addresses)!=expected)return 1;
        ++count;
    }
    for(unsigned prefix: {0u,1u,2u,15u,24u,32u,64u,128u}) {
        for(bool local:{false,true}) for(bool synthetic:{false,true}) {
            if(unsafeRoute(local,prefix,synthetic)!=(!local||prefix<2||synthetic))return 2;
            ++count;
        }
    }
    std::cout<<"Recovery idle policy: "<<count<<" decision cases PASS\n";
}

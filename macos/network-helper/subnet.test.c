#include <assert.h>
#include "subnet.h"

int main(void) {
    char gateway[INET_ADDRSTRLEN];
    assert(subnet_gateway("10.77.1.0/24", gateway) && !strcmp(gateway, "10.77.1.1"));
    assert(subnet_gateway("10.77.2.0/24", gateway) && !strcmp(gateway, "10.77.2.1"));
    assert(subnet_gateway("172.31.255.0/24", gateway));
    assert(subnet_gateway("192.168.0.0/24", gateway));
    const char *invalid[] = {"", "en0", "10.0.0.1/24", "10.0.0.0/16", "10.0.256.0/24",
        "172.32.0.0/24", "8.8.8.0/24", "10.0.0.0/24\n", "10.0.0.0/24 --help"};
    for (size_t i = 0; i < sizeof(invalid)/sizeof(*invalid); i++) assert(!subnet_gateway(invalid[i], gateway));
}

#pragma once
#include <arpa/inet.h>
#include <stdbool.h>
#include <string.h>

static inline bool subnet_gateway(const char *cidr, char gateway[INET_ADDRSTRLEN]) {
    size_t length = strlen(cidr);
    if (length < 10 || length >= INET_ADDRSTRLEN + 3 || strcmp(cidr + length - 3, "/24")) return false;
    char address[INET_ADDRSTRLEN];
    memcpy(address, cidr, length - 3);
    address[length - 3] = 0;
    struct in_addr network;
    if (inet_pton(AF_INET, address, &network) != 1) return false;
    uint32_t value = ntohl(network.s_addr);
    if ((value & 255) || ((value >> 24) != 10 && (value >> 20) != 0xac1 && (value >> 16) != 0xc0a8)) return false;
    network.s_addr = htonl(value + 1);
    return inet_ntop(AF_INET, &network, gateway, INET_ADDRSTRLEN) != NULL;
}

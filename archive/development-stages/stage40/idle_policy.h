#pragma once
// Portable, fail-closed decisions. No Windows mutation and no address data.
namespace recovery_policy {
constexpr bool dormantInterface(bool knownVpn, bool hardware, bool down,
                                bool mediaConnected, bool routesKnown,
                                bool unsafeRoute, bool addressesKnown) {
    return knownVpn && !hardware && down && !mediaConnected &&
           routesKnown && !unsafeRoute && addressesKnown;
}
constexpr bool unsafeRoute(bool localProtocol, unsigned prefixLength,
                           bool syntheticDestination) {
    return !localProtocol || prefixLength <= 1 || syntheticDestination;
}
}

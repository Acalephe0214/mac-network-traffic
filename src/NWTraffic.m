#import "NWTraffic.h"
#import <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <netdb.h>
#include <sys/sysctl.h>
#include <time.h>

static BOOL NumberedPort(NSString *name, const char *prefix) {
    const char *s = name.UTF8String;
    size_t length = strlen(prefix);
    if (!s || strncmp(s, prefix, length)) return NO;
    const char *suffix = s + length;
    return *suffix && suffix[strspn(suffix, "0123456789")] == '\0';
}

// Count macOS hardware-port types. Some hypervisors also advertise host-only
// Ethernet devices; only standard enN ports qualify for that ambiguous type.
static NSSet<NSString *> *HardwarePorts(void) {
    NSArray *interfaces = CFBridgingRelease(SCNetworkInterfaceCopyAll());
    if (!interfaces) return nil;
    NSSet *media = [NSSet setWithObjects:(__bridge NSString *)kSCNetworkInterfaceTypeIEEE80211,
                    (__bridge NSString *)kSCNetworkInterfaceTypeEthernet,
                    (__bridge NSString *)kSCNetworkInterfaceTypeFireWire,
                    (__bridge NSString *)kSCNetworkInterfaceTypeBluetooth,
                    (__bridge NSString *)kSCNetworkInterfaceTypeWWAN, nil];
    NSMutableSet *ports = [NSMutableSet set];
    for (id item in interfaces) {
        SCNetworkInterfaceRef iface = (__bridge SCNetworkInterfaceRef)item;
        NSString *name = (__bridge NSString *)SCNetworkInterfaceGetBSDName(iface);
        NSString *type = (__bridge NSString *)SCNetworkInterfaceGetInterfaceType(iface);
        BOOL ethernet = [type isEqual:(__bridge NSString *)kSCNetworkInterfaceTypeEthernet];
        if (name.length && type && [media containsObject:type] && !SCNetworkInterfaceGetInterface(iface) &&
            (!ethernet || NumberedPort(name, "en"))) {
            [ports addObject:name];
        }
    }
    return ports;
}

static NSDate *BootDate(void) {
    struct timeval boot = {0};
    size_t length = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &length, NULL, 0) < 0 ||
        length != sizeof(boot) || boot.tv_sec <= 0) return nil;
    return [NSDate dateWithTimeIntervalSince1970:boot.tv_sec + boot.tv_usec / 1e6];
}

// On macOS a routing-socket IFINFO2 record can carry truncated 32-bit values
// even though the struct members are 64-bit. The interface MIB exposes the
// native 64-bit totals also used by netstat. Reject partial snapshots.
static NSDictionary *ReadCounters(NSSet<NSString *> *ports, NSDictionary *indices) {
    if (!ports || !indices) return nil;
    NSMutableDictionary *counters = [NSMutableDictionary dictionary];
    for (NSString *port in ports) {
        NSNumber *index = indices[port];
        if (!index) continue;  // configured port without an attached interface
        int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index.intValue, IFDATA_GENERAL};
        struct ifmibdata data = {0};
        size_t length = sizeof(data);
        if (sysctl(mib, 6, &data, &length, NULL, 0) < 0 || length != sizeof(data) ||
            strncmp(data.ifmd_name, port.UTF8String, IFNAMSIZ) != 0) return nil;
        NSString *key = [NSString stringWithFormat:@"%@.%@", port, index];
        counters[key] = @[@(data.ifmd_data.ifi_obytes), @(data.ifmd_data.ifi_ibytes)];
    }
    return counters;
}

static NSDictionary<NSString *, NSNumber *> *InterfaceIndices(void) {
    struct if_nameindex *list = if_nameindex();
    if (!list) return nil;
    NSMutableDictionary *indices = [NSMutableDictionary dictionary];
    for (struct if_nameindex *entry = list; entry->if_index != 0 && entry->if_name; entry++) {
        indices[@(entry->if_name)] = @(entry->if_index);
    }
    if_freenameindex(list);
    return indices;
}

static BOOL IsLANGroup(NSString *name) {
    return [name hasPrefix:@"bridge"] || [name hasPrefix:@"bond"] || [name hasPrefix:@"vlan"];
}

static NSString *PrimaryInterface(SCDynamicStoreRef store, NSString *family) {
    if (!store) return nil;
    NSString *key = [@"State:/Network/Global/" stringByAppendingString:family];
    NSDictionary *state = CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef)key));
    return state[@"PrimaryInterface"];
}

// A VPN can own both primary routes while several physical links are up.
// Consult the user's service ordering to pick the preferred underlying LAN.
static NSString *PreferredLAN(SCDynamicStoreRef store, NSDictionary *addresses) {
    if (!store || addresses.count < 2) return nil;
    NSDictionary *setup = CFBridgingRelease(SCDynamicStoreCopyValue(store, CFSTR("Setup:/Network/Global/IPv4")));
    for (NSString *service in setup[@"ServiceOrder"]) {
        NSString *key = [NSString stringWithFormat:@"Setup:/Network/Service/%@/Interface", service];
        NSDictionary *config = CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef)key));
        NSString *name = config[@"DeviceName"];
        if (name && addresses[name]) return name;
    }
    return nil;
}

static NSDictionary *ReadLocalAddresses(SCDynamicStoreRef store, NSSet<NSString *> *ports) {
    NSString *primary4 = PrimaryInterface(store, @"IPv4");
    NSString *primary6 = PrimaryInterface(store, @"IPv6");
    NSMutableDictionary *addresses = [NSMutableDictionary dictionary];
    struct ifaddrs *head = NULL;
    if (getifaddrs(&head) == 0) {
        for (const struct ifaddrs *entry = head; entry; entry = entry->ifa_next) {
            if (!entry->ifa_addr || !entry->ifa_name ||
                !(entry->ifa_flags & IFF_UP) || !(entry->ifa_flags & IFF_RUNNING)) continue;
            int family = entry->ifa_addr->sa_family;
            if (family != AF_INET && family != AF_INET6) continue;
            NSString *name = @(entry->ifa_name);
            BOOL primary = [name isEqual:primary4] || [name isEqual:primary6];
            if (![ports containsObject:name] && !(primary && IsLANGroup(name))) continue;
            char host[NI_MAXHOST];
            if (getnameinfo(entry->ifa_addr, entry->ifa_addr->sa_len, host, sizeof(host),
                            NULL, 0, NI_NUMERICHOST) != 0) continue;
            BOOL ipv4 = family == AF_INET;
            int score = 2;
            if (ipv4) {
                uint32_t addr = ntohl(((struct sockaddr_in *)entry->ifa_addr)->sin_addr.s_addr);
                if (addr == 0 || (addr >> 24) == 127) continue;
                if ((addr >> 16) == 0xa9fe) score = 1;
            } else {
                const struct in6_addr *addr = &((struct sockaddr_in6 *)entry->ifa_addr)->sin6_addr;
                if (IN6_IS_ADDR_UNSPECIFIED(addr) || IN6_IS_ADDR_LOOPBACK(addr)) continue;
                if (IN6_IS_ADDR_LINKLOCAL(addr)) score = 1;
            }
            NSMutableDictionary *info = addresses[name];
            if (!info) addresses[name] = info = [NSMutableDictionary dictionary];
            NSString *scoreKey = ipv4 ? @"v4score" : @"v6score";
            if (score > [info[scoreKey] intValue]) {
                info[scoreKey] = @(score);
                info[ipv4 ? @"localIPv4" : @"localIPv6"] = @(host);
            }
        }
        freeifaddrs(head);
    }
    NSString *selected = nil;
    NSInteger best = -1;
    NSString *preferred = nil;
    if ((!primary4 || !addresses[primary4]) && (!primary6 || !addresses[primary6])) {
        preferred = PreferredLAN(store, addresses);
    }
    for (NSString *name in [addresses.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        NSDictionary *row = addresses[name];
        NSInteger rank = MAX([row[@"v4score"] integerValue], [row[@"v6score"] integerValue]) * 2;
        if ([name isEqual:preferred]) rank += 1;
        if ([name isEqual:primary4]) rank += 20;
        if ([name isEqual:primary6]) rank += 10;
        if (rank > best) {
            selected = name;
            best = rank;
        }
    }
    NSDictionary *local = selected ? addresses[selected] : nil;
    return @{@"interface":selected ?: @"", @"localIPv4":local[@"localIPv4"] ?: @"",
             @"localIPv6":local[@"localIPv6"] ?: @"", @"online":@(selected != nil)};
}

@implementation NWTraffic {
    SCDynamicStoreRef _store;
    NSMutableDictionary *_lastCounters;
    NSSet *_lastGoodPorts;
    NSDictionary *_indices;
    NSSet<NSString *> *_hardwarePorts;
    NSDate *_bootDate;
    NSDate *_sessionDate;
    BOOL _previousReadSucceeded;
    uint64_t _sessionUpTotal;
    uint64_t _sessionDownTotal;
    uint64_t _upTotal;
    uint64_t _downTotal;
    NSTimeInterval _previousTime;
    NSTimeInterval _portsCheckedAt;
}

- (instancetype)init {
    if ((self = [super init])) {
        _store = SCDynamicStoreCreate(NULL, CFSTR("NetworkMonitor"), NULL, NULL);
        _lastCounters = [NSMutableDictionary dictionary];
        _bootDate = BootDate();
    }
    return self;
}

- (void)dealloc {
    if (_store) CFRelease(_store);
}

// Boot totals include counters accrued before launch. The session counts only
// differences on an already-observed port. Keep the last good baseline during
// a failed read; rebaseline after an observed detach or a backwards counter.
- (NSDictionary *)measure:(NSDictionary *)counters time:(NSTimeInterval)now {
    NSSet *ports = counters ? [NSSet setWithArray:counters.allKeys] : nil;
    NSTimeInterval elapsed = now - _previousTime;
    BOOL ratesValid = counters && _previousReadSucceeded && elapsed > 0 && elapsed < 10 &&
                      [ports isEqualToSet:_lastGoodPorts];
    uint64_t upDelta = 0, downDelta = 0;
    for (NSString *port in counters) {
        NSArray *current = counters[port], *previous = _lastCounters[port];
        uint64_t up = [current[0] unsignedLongLongValue], down = [current[1] unsignedLongLongValue];
        uint64_t lastUp = [previous[0] unsignedLongLongValue], lastDown = [previous[1] unsignedLongLongValue];
        _upTotal += up >= lastUp ? up - lastUp : up;
        _downTotal += down >= lastDown ? down - lastDown : down;
        if ([_lastGoodPorts containsObject:port]) {
            if (up >= lastUp) upDelta += up - lastUp;
            if (down >= lastDown) downDelta += down - lastDown;
            if (up < lastUp || down < lastDown) ratesValid = NO;
        }
        _lastCounters[port] = current;
    }
    _sessionUpTotal += upDelta;
    _sessionDownTotal += downDelta;
    if (counters) {
        if (!_sessionDate) _sessionDate = [NSDate date];
        _lastGoodPorts = ports;
    }
    _previousReadSucceeded = counters != nil;
    _previousTime = now;
    NSMutableDictionary *result = [@{@"upTotal":@(_upTotal), @"downTotal":@(_downTotal),
            @"sessionUpTotal":@(_sessionUpTotal), @"sessionDownTotal":@(_sessionDownTotal),
            @"upRate":@(ratesValid ? upDelta / elapsed : 0), @"downRate":@(ratesValid ? downDelta / elapsed : 0),
            @"ratesAvailable":@(ratesValid), @"countersAvailable":@(counters != nil)} mutableCopy];
    if (_sessionDate) result[@"sessionDate"] = _sessionDate;
    if (_bootDate) result[@"bootDate"] = _bootDate;
    return result;
}

- (NSDictionary<NSString *, id> *)sample {
    NSDictionary *indices = InterfaceIndices();
    double start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
    if (indices && (!_hardwarePorts || ![_indices isEqualToDictionary:indices] || start - _portsCheckedAt >= 15)) {
        _hardwarePorts = HardwarePorts();
        _indices = indices;
        _portsCheckedAt = start;
    }
    NSDictionary *counters = ReadCounters(_hardwarePorts, indices);
    double now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
    NSMutableDictionary *sample = [[self measure:counters time:now] mutableCopy];
    [sample addEntriesFromDictionary:ReadLocalAddresses(_store, _hardwarePorts)];
    return sample;
}
@end

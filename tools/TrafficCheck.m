#import "../src/NWTraffic.h"
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

@interface NWTraffic (Tests)
- (NSDictionary *)measure:(NSDictionary *)counters time:(NSTimeInterval)now;
@end

typedef struct { uint64_t up, down, loopUp, loopDown, tunnelUp, tunnelDown; } NetstatTotals;

static unsigned transitions;
static void expect(NSDictionary *s, BOOL valid, uint64_t up, uint64_t down,
                   uint64_t sessionUp, uint64_t sessionDown, BOOL hasRate, double ur, double dr) {
    NSCAssert([s[@"upTotal"] unsignedLongLongValue] == up, @"up total %@", s);
    NSCAssert([s[@"downTotal"] unsignedLongLongValue] == down, @"down total %@", s);
    NSCAssert([s[@"sessionUpTotal"] unsignedLongLongValue] == sessionUp, @"session up %@", s);
    NSCAssert([s[@"sessionDownTotal"] unsignedLongLongValue] == sessionDown, @"session down %@", s);
    NSCAssert([s[@"countersAvailable"] boolValue] == valid, @"counter availability %@", s);
    NSCAssert([s[@"ratesAvailable"] boolValue] == hasRate, @"rate availability %@", s);
    NSCAssert([s[@"upRate"] doubleValue] == ur && [s[@"downRate"] doubleValue] == dr, @"rate %@", s);
    transitions++;
}

static void synthetic(void) {
    NWTraffic *s = [NWTraffic new];
    NSDictionary *failed = [s measure:nil time:100];
    expect(failed, NO, 0, 0, 0, 0, NO, 0, 0);
    NSCAssert(failed[@"sessionDate"] == nil, @"session cannot start at failed read");
    NSDictionary *first = [s measure:@{@"en0.1":@[@9000000000ULL,@5000000000ULL]} time:101];
    NSDate *start = first[@"sessionDate"];
    NSCAssert(start != nil, @"start at first success");
    expect(first, YES, 9000000000, 5000000000, 0, 0, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000100ULL,@5000000200ULL]} time:103],
           YES, 9000000100, 5000000200, 100, 200, YES, 50, 100);
    expect([s measure:@{@"en0.1":@[@9000000150ULL,@5000000300ULL], @"en1.2":@[@500,@900]} time:104],
           YES, 9000000650, 5000001200, 150, 300, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000160ULL,@5000000310ULL], @"en1.2":@[@510,@920]} time:105],
           YES, 9000000670, 5000001230, 170, 330, YES, 20, 30);
    expect([s measure:nil time:106], NO, 9000000670, 5000001230, 170, 330, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000170ULL,@5000000320ULL], @"en1.2":@[@530,@960]} time:107],
           YES, 9000000700, 5000001280, 200, 380, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000180ULL,@5000000330ULL], @"en1.2":@[@530,@960]} time:120],
           YES, 9000000710, 5000001290, 210, 390, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000190ULL,@5], @"en1.2":@[@530,@960]} time:121],
           YES, 9000000720, 5000001295, 220, 390, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000200ULL,@10]} time:122],
           YES, 9000000730, 5000001300, 230, 395, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000210ULL,@15], @"en1.2":@[@540,@970]} time:123],
           YES, 9000000750, 5000001315, 240, 400, NO, 0, 0);
    expect([s measure:@{@"en0.1":@[@9000000220ULL,@20], @"en1.3":@[@1000,@3000]} time:124],
           YES, 9000001760, 5000004320, 250, 405, NO, 0, 0);
    expect([s measure:@{} time:125], YES, 9000001760, 5000004320, 250, 405, NO, 0, 0);
    NSDictionary *empty = [s measure:@{} time:126];
    expect(empty, YES, 9000001760, 5000004320, 250, 405, YES, 0, 0);
    NSCAssert([start isEqual:empty[@"sessionDate"]], @"session start moved");
    NWTraffic *restart = [NWTraffic new];
    expect([restart measure:@{@"en1.3":@[@1000,@3000]} time:130], YES, 1000, 3000, 0, 0, NO, 0, 0);
    printf("Synthetic state transitions passed: %u. Covered 64-bit initial totals, first read failure, session baseline, hot-plug, failed samples, sleep, reset, observed detach, index change, idle/no ports, application relaunch.\n", transitions);
}

static double monotonic(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
}

// Apple's netstat uses the interface MIB through its own kernel collection and
// formatting code. Read full decimal integers from link rows, not IP aliases.
static NetstatTotals reference(BOOL describe) {
    FILE *pipe = popen("/usr/sbin/netstat -ibnW -f link", "r");
    NSCAssert(pipe != NULL, @"cannot start netstat");
    NetstatTotals r = {0};
    char line[2048];
    NSMutableArray *ports = [NSMutableArray array], *others = [NSMutableArray array];
    while (fgets(line, sizeof(line), pipe)) {
        char *state = NULL, *cols[24];
        int n = 0;
        for (char *t = strtok_r(line, " \t\n", &state); t && n < 24; t = strtok_r(NULL, " \t\n", &state)) cols[n++] = t;
        if (n < 10 || strncmp(cols[2], "<Link#", 6)) continue;
        char *star = strchr(cols[0], '*');
        if (star) *star = '\0';
        NSString *name = @(cols[0]);
        uint64_t down = strtoull(cols[n - 5], NULL, 10), up = strtoull(cols[n - 2], NULL, 10);
        if ([name isEqual:@"lo0"]) { r.loopUp = up; r.loopDown = down; }
        if ([name hasPrefix:@"utun"]) { r.tunnelUp += up; r.tunnelDown += down; }
        // An independent classifier for this host, confirmed against its hardware-port listing.
        const char *s = cols[0];
        BOOL physical = (!strncmp(s, "en", 2) || !strncmp(s, "fw", 2)) &&
                        s[2] && !s[2 + strspn(s + 2, "0123456789")];
        if (physical) { r.up += up; r.down += down; [ports addObject:name]; }
        else [others addObject:name];
    }
    int rc = pclose(pipe);
    NSCAssert(rc == 0 && ports.count, @"netstat unavailable or missing link records");
    if (describe) printf("Reference physical ports: %s. Excluded: %s.\n",
                         [[ports sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","].UTF8String,
                         [[others sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","].UTF8String);
    return r;
}

// Locally exchange exactly 16 MiB over IPv4 UDP without contacting a peer on the LAN.
static void loopbackTransfer(void) {
    int tx = socket(AF_INET, SOCK_DGRAM, 0), rx = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in dest = {.sin_len = sizeof(dest), .sin_family=AF_INET, .sin_addr={htonl(INADDR_LOOPBACK)}};
    NSCAssert(tx >= 0 && rx >= 0 && bind(rx, (struct sockaddr *)&dest, sizeof(dest)) == 0, @"loopback setup failed");
    socklen_t length = sizeof(dest);
    NSCAssert(getsockname(rx, (struct sockaddr *)&dest, &length) == 0, @"getsockname");
    const struct timeval limit = {2, 0};
    NSCAssert(setsockopt(rx, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit)) == 0, @"timeout");
    static char payload[8192], received[8192];
    for (int i = 0; i < 2048; i++) {
        NSCAssert(sendto(tx, payload, sizeof(payload), 0, (struct sockaddr *)&dest, length) == sizeof(payload), @"send");
        NSCAssert(recv(rx, received, sizeof(received), 0) == sizeof(received), @"recv");
    }
    close(tx); close(rx);
}

static uint64_t n(NSDictionary *s, NSString *key) { return [s[key] unsignedLongLongValue]; }
static double minRate(uint64_t lower, uint64_t priorUpper, double maxElapsed) {
    return lower > priorUpper ? (lower - priorUpper) / maxElapsed : 0;
}

static void live(void) {
    NWTraffic *meter = [NWTraffic new];
    NSDateFormatter *format = [NSDateFormatter new];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    format.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS z";
    unsigned count = 18, exactUp = 0, exactDown = 0, activeUp = 0, activeDown = 0;
    uint64_t firstUp = 0, firstDown = 0, finalUp = 0, finalDown = 0;
    NetstatTotals priorLower = {0}, priorUpper = {0}, initial = {0};
    double priorStart = 0, priorFinish = 0;
    unsigned loopChecks = 0;
    for (unsigned i = 0; i < count; i++) {
        NetstatTotals before = reference(i == 0);
        double start = monotonic();
        NSDictionary *s = [meter sample];
        double finish = monotonic();
        NetstatTotals after = reference(NO);
        NSCAssert([s[@"countersAvailable"] boolValue], @"live counters require usual Mac app permissions");
        uint64_t up = n(s, @"upTotal"), down = n(s, @"downTotal");
        NSCAssert(up >= before.up && up <= after.up && down >= before.down && down <= after.down,
                  @"sample is outside reference bracket, actual %llu/%llu, bounds %llu..%llu and %llu..%llu",
                  up, down, before.up, after.up, before.down, after.down);
        exactUp += before.up == after.up;
        exactDown += before.down == after.down;
        if (i == 0) {
            initial = before;
            firstUp = up; firstDown = down;
            NSCAssert(![s[@"ratesAvailable"] boolValue] && s[@"bootDate"] && s[@"sessionDate"], @"first sample");
            printf("Boot: %s. First valid sample: %s.\n",
                   [format stringFromDate:s[@"bootDate"]].UTF8String, [format stringFromDate:s[@"sessionDate"]].UTF8String);
        }
        NSCAssert(n(s, @"sessionUpTotal") == up - firstUp && n(s, @"sessionDownTotal") == down - firstDown, @"session drift");
        double ur = [s[@"upRate"] doubleValue], dr = [s[@"downRate"] doubleValue];
        if (i) {
            NSCAssert([s[@"ratesAvailable"] boolValue], @"valid rates expected for steady ports");
            double minElapsed = start - priorFinish, maxElapsed = finish - priorStart;
            NSCAssert(minElapsed > 0, @"timing bounds overlap");
            NSCAssert(ur + .001 >= minRate(before.up, priorUpper.up, maxElapsed) &&
                      ur - .001 <= (after.up - priorLower.up) / minElapsed, @"up rate outside bounds");
            NSCAssert(dr + .001 >= minRate(before.down, priorUpper.down, maxElapsed) &&
                      dr - .001 <= (after.down - priorLower.down) / minElapsed, @"down rate outside bounds");
            activeUp += ur > 0; activeDown += dr > 0;
        }
        printf("sample %02u up [%llu,%llu] actual=%llu down [%llu,%llu] actual=%llu rates=%.1f,%.1f (B/s)\n",
               i+1, before.up, after.up, up, before.down, after.down, down, ur, dr);
        if (i == 4 || i == 11) {
            NetstatTotals b = reference(NO);
            loopbackTransfer();
            NetstatTotals a = reference(NO);
            NSCAssert(a.loopUp - b.loopUp >= 16777216 && a.loopDown - b.loopDown >= 16777216, @"loop transfer not observed");
            printf("Loopback test %u: payload 16777216 B; lo0 +%llu/+%llu B, physical +%llu/+%llu B.\n",
                   ++loopChecks, a.loopUp - b.loopUp, a.loopDown - b.loopDown, a.up - b.up, a.down - b.down);
        }
        priorLower = before; priorUpper = after; priorStart = start; priorFinish = finish;
        finalUp = up; finalDown = down;
        if (i + 1 < count) usleep(750000);
    }
    printf("Verified full 64-bit netstat brackets: %u/%u totals in both directions, %u/%u independent rate windows in both directions. Unchanged reference windows exactly equal: %u upload, %u download. Positive rates: %u up, %u down. Session +%llu up/+%llu down; loopback checks %u.\n",
           count, count, count-1, count-1, exactUp, exactDown, activeUp, activeDown, finalUp-firstUp, finalDown-firstDown, loopChecks);
    printf("Concurrent tunnel counters (excluded): +%llu up/+%llu down.\n",
           priorUpper.tunnelUp-initial.tunnelUp, priorUpper.tunnelDown-initial.tunnelDown);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        synthetic();
        if (argc == 1 || strcmp(argv[1], "--synthetic")) live();
    }
    return 0;
}

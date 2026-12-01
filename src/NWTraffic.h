#import <Foundation/Foundation.h>

/// Single-queue sampler. The up/down totals aggregate 64-bit network-port
/// counters from this boot. Session totals start at the first valid sample and
/// sum comparable increases on each observed port. Byte rates are meaningful
/// only when ratesAvailable is true. All dates are NSDate objects.
@interface NWTraffic : NSObject
- (NSDictionary<NSString *, id> *)sample;
@end

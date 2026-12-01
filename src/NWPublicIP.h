#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NWPublicIPStatus) {
    NWPublicIPStatusSuccess,
    NWPublicIPStatusOffline,
    NWPublicIPStatusFailed,
};

@interface NWPublicIPResult : NSObject
@property (nonatomic, readonly) NWPublicIPStatus status;
@property (nonatomic, readonly, copy, nullable) NSString *address;
@property (nonatomic, readonly, copy, nullable) NSString *provider;
@property (nonatomic, readonly, copy) NSDate *checkedAt;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

@interface NWPublicIP : NSObject
// Completion runs on the main queue. Cancelling or starting another refresh
// discards the previous completion.
- (void)refresh:(void (^)(NWPublicIPResult *result))completion;
- (void)cancel;
@end

NS_ASSUME_NONNULL_END

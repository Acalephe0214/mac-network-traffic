#import <Cocoa/Cocoa.h>

@interface NWDashboard : NSViewController
@property(nonatomic) BOOL english;
@property(nonatomic) BOOL sessionScope;
@property(nonatomic, copy) void (^onLanguageChange)(BOOL english);
@property(nonatomic, copy) void (^onScopeChange)(BOOL sessionScope);
@property(nonatomic, copy) void (^onRefreshIP)(void);
- (void)updateSample:(NSDictionary *)sample;
- (void)updatePublicIP:(NSString *)value detail:(NSString *)detail busy:(BOOL)busy;
@end

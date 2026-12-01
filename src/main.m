#import <AppKit/AppKit.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import "NWDashboard.h"
#import "NWPublicIP.h"
#import "NWTraffic.h"

static NSString *const languageKey = @"DisplayLanguage";
static NSString *const scopeKey = @"TrafficScope";
static NSString *const autoKey = @"AutomaticallyRefreshPublicIP";

@interface NetworkApp : NSObject <NSApplicationDelegate>
@property (strong) NSUserDefaults *preferences;
@property (strong) NSWindow *window;
@property (strong) NWDashboard *dashboard;
@property (strong) NWTraffic *traffic;
@property (strong) NWPublicIP *publicIP;
@property (strong) NWPublicIPResult *lastResult;
@property BOOL busy;
@property BOOL english;
@property BOOL automatic;
@property (strong) NSTimer *sampleTimer;
@property (strong) NSTimer *publicTimer;
@property (strong) NSTimer *routeTimer;
@property SCDynamicStoreRef routeStore;
- (void)scheduleRouteRefresh;
@end

static void routeChanged(SCDynamicStoreRef store, CFArrayRef keys, void *context) {
    [(__bridge NetworkApp *)context scheduleRouteRefresh];
}

@implementation NetworkApp

- (NSString *)name { return self.english ? @"Network Traffic" : @"网络流量"; }

- (NSMenu *)addMenu:(NSString *)title toBar:(NSMenu *)menuBar {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [menuBar addItem:item];
    item.submenu = menu;
    return menu;
}

- (void)createMenus {
    BOOL en = self.english;
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = [self addMenu:self.name toBar:bar];
    [app addItemWithTitle:en ? @"About Network Traffic" : @"关于网络流量" action:@selector(showAbout:) keyEquivalent:@""].target = self;
    [app addItem:[NSMenuItem separatorItem]];
    [app addItemWithTitle:en ? @"Hide Network Traffic" : @"隐藏网络流量" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:en ? @"Quit Network Traffic" : @"退出网络流量" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *edit = [self addMenu:en ? @"Edit" : @"编辑" toBar:bar];
    [edit addItemWithTitle:en ? @"Copy" : @"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:en ? @"Select All" : @"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSMenu *network = [self addMenu:en ? @"Network" : @"网络" toBar:bar];
    [network addItemWithTitle:en ? @"Refresh Public IP" : @"刷新公网 IP" action:@selector(refreshFromMenu:) keyEquivalent:@"r"].target = self;
    NSMenuItem *autoIP = [network addItemWithTitle:en ? @"Automatically Refresh Public IP" : @"自动查询公网 IP"
                                             action:@selector(toggleAutomatic:) keyEquivalent:@""];
    autoIP.target = self;
    autoIP.state = self.automatic ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenu *window = [self addMenu:en ? @"Window" : @"窗口" toBar:bar];
    [window addItemWithTitle:en ? @"Minimize" : @"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window addItemWithTitle:en ? @"Close Window" : @"关闭窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    NSMenu *help = [self addMenu:en ? @"Help" : @"帮助" toBar:bar];
    [help addItemWithTitle:en ? @"How Traffic Is Counted" : @"流量如何统计" action:@selector(showCountingHelp:) keyEquivalent:@""].target = self;
    [help addItemWithTitle:en ? @"Privacy & Public IP" : @"隐私与公网 IP" action:@selector(showPrivacy:) keyEquivalent:@""].target = self;
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = window;
}

- (void)showAbout:(id)sender {
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionApplicationName:self.name}];
}

- (void)showMessage:(NSString *)title body:(NSString *)body {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = body;
    [alert addButtonWithTitle:self.english ? @"Done" : @"完成"];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)showCountingHelp:(id)sender {
    [self showMessage:self.english ? @"How traffic is counted" : @"流量如何统计"
                 body:self.english ? @"Since Boot reads the byte counters of supported hardware interfaces. An adapter connected later starts with its own counter. If an adapter was reset or removed before monitoring began, part of its earlier total may be unavailable.\n\nThis Session starts with the first successful reading after you open the app. Each newly observed adapter starts at zero for this session. The live chart shows measured speeds over the last 60 seconds.\n\nLAN transfers count toward your totals. VPN traffic is counted on the underlying network interface. 1 GB = 1,000,000,000 bytes."
                                   : @"「本次开机」读取实体网卡的字节计数。开机后接入的网卡从它自己的计数起点算起。如果网卡在打开应用前已复位或移除，较早的部分流量可能无法还原。\n\n「本次打开」从打开应用后第一次成功读取计数时开始。新识别的网卡从零计入本次统计。实时图显示最近 60 秒内测得的网速。\n\n局域网传输也计入总量。VPN 流量在底层网卡计一次。1 GB 等于 10 亿字节。"];
}

- (void)showPrivacy:(id)sender {
    [self showMessage:self.english ? @"Privacy & public IP" : @"隐私与公网 IP"
                 body:self.english ? @"Traffic counters and local addresses are read on your Mac. The app keeps your display and lookup preferences on this device.\n\nTo show your public IP, the app sends an HTTPS request to ipify and can retry with icanhazip. The service sees the network address used for that request, which may be a VPN or proxy address. Traffic totals and local IP addresses stay on your Mac.\n\nAutomatic lookups run when the app opens, after network changes, and every five minutes. Turn them off in the Network menu to use manual refresh."
                                   : @"网卡计数和本机地址均在这台 Mac 上读取。显示和查询偏好保存在本机。\n\n查询公网 IP 时，应用会通过 HTTPS 访问 ipify，必要时改用 icanhazip。服务看到的是这次请求使用的出口地址，可能是 VPN 或代理地址。流量总量和本机地址只在本机处理。\n\n默认在打开应用、网络切换和每隔五分钟时查询。可在「网络」菜单关闭自动查询，改为手动刷新。"];
}

- (void)applyLanguage:(BOOL)english {
    self.english = english;
    self.dashboard.english = english;
    self.window.title = self.name;
    [self createMenus];
    [self renderPublicAddress];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if (!self.preferences) self.preferences = NSUserDefaults.standardUserDefaults;
    [self.preferences registerDefaults:@{languageKey:@"zh-Hans", scopeKey:@"boot", autoKey:@YES}];
    self.automatic = [self.preferences boolForKey:autoKey];
    self.traffic = [[NWTraffic alloc] init];
    self.publicIP = [[NWPublicIP alloc] init];
    self.dashboard = [[NWDashboard alloc] init];
    __weak NetworkApp *weakSelf = self;
    self.dashboard.onRefreshIP = ^{ [weakSelf refreshPublicAddress]; };
    self.dashboard.onLanguageChange = ^(BOOL english) {
        [weakSelf.preferences setObject:english ? @"en" : @"zh-Hans" forKey:languageKey];
        [weakSelf applyLanguage:english];
    };
    self.dashboard.onScopeChange = ^(BOOL session) {
        [weakSelf.preferences setObject:session ? @"session" : @"boot" forKey:scopeKey];
        weakSelf.dashboard.sessionScope = session;
    };
    self.dashboard.sessionScope = [[self.preferences stringForKey:scopeKey] isEqualToString:@"session"];
    NSRect frame = NSMakeRect(0, 0, 840, 650);
    self.window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.tabbingMode = NSWindowTabbingModeDisallowed;
    self.window.contentViewController = self.dashboard;
    [self.window setContentSize:frame.size];
    self.window.contentMinSize = NSMakeSize(780, 600);
    [self.window center];
    [self.window setFrameAutosaveName:@"NetworkTrafficWindow"];
    [self applyLanguage:[[self.preferences stringForKey:languageKey] isEqualToString:@"en"]];
    [self sampleNow];
    [self.window makeKeyAndOrderFront:nil];
    if (@available(macOS 14.0, *)) {
        [NSApp activate];
    } else {
        [NSApp activateIgnoringOtherApps:YES];
    }
    self.sampleTimer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        [weakSelf sampleNow];
    }];
    self.sampleTimer.tolerance = 0.1;
    [[NSRunLoop mainRunLoop] addTimer:self.sampleTimer forMode:NSRunLoopCommonModes];
    [self configureAutomatic];
    [self observeRoute];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(didWake:)
                                                          name:NSWorkspaceDidWakeNotification object:nil];
}

- (void)sampleNow { [self.dashboard updateSample:[self.traffic sample]]; }
- (void)refreshFromMenu:(id)sender { [self refreshPublicAddress]; }

- (void)toggleAutomatic:(NSMenuItem *)sender {
    self.automatic = !self.automatic;
    [self.preferences setBool:self.automatic forKey:autoKey];
    sender.state = self.automatic ? NSControlStateValueOn : NSControlStateValueOff;
    [self configureAutomatic];
}

- (void)configureAutomatic {
    [self.publicTimer invalidate];
    [self.routeTimer invalidate];
    if (!self.automatic) {
        [self.publicIP cancel];
        self.busy = NO;
        [self renderPublicAddress];
        return;
    }
    [self refreshPublicAddress];
    __weak NetworkApp *weakSelf = self;
    self.publicTimer = [NSTimer scheduledTimerWithTimeInterval:300 repeats:YES block:^(NSTimer *timer) {
        if (!weakSelf.busy) [weakSelf refreshPublicAddress];
    }];
    self.publicTimer.tolerance = 10;
}

- (void)renderPublicAddress {
    NSString *value = @"—";
    NSString *detail;
    BOOL en = self.english;
    NWPublicIPResult *result = self.lastResult;
    if (self.busy) {
        value = en ? @"Checking…" : @"查询中…";
        detail = @"";
    } else if (!result) {
        detail = self.automatic ? @"" : (en ? @"Manual lookup" : @"手动查询");
    } else if (result.status == NWPublicIPStatusSuccess) {
        value = result.address;
        NSDateFormatter *format = [[NSDateFormatter alloc] init];
        format.locale = [NSLocale localeWithLocaleIdentifier:en ? @"en_US" : @"zh_CN"];
        format.timeStyle = NSDateFormatterMediumStyle;
        NSString *time = [format stringFromDate:result.checkedAt];
        detail = [NSString stringWithFormat:@"%@  ·  %@", result.provider, time];
    } else {
        value = en ? @"Unavailable" : @"暂不可用";
        detail = result.status == NWPublicIPStatusOffline ? (en ? @"Offline. Reconnect to refresh." : @"网络未连接，联网后可刷新。")
                                                         : (en ? @"Lookup failed. Refresh to try again." : @"查询失败，可点击刷新重试。");
    }
    [self.dashboard updatePublicIP:value detail:detail busy:self.busy];
}

- (void)refreshPublicAddress {
    self.busy = YES;
    [self renderPublicAddress];
    __weak NetworkApp *weakSelf = self;
    [self.publicIP refresh:^(NWPublicIPResult *result) {
        weakSelf.lastResult = result;
        weakSelf.busy = NO;
        [weakSelf renderPublicAddress];
    }];
}

- (void)observeRoute {
    SCDynamicStoreContext context = {0, (__bridge void *)self, NULL, NULL, NULL};
    self.routeStore = SCDynamicStoreCreate(NULL, CFSTR("Network Traffic route updates"), routeChanged, &context);
    if (!self.routeStore) return;
    NSArray *keys = @[@"State:/Network/Global/IPv4", @"State:/Network/Global/IPv6", @"State:/Network/Global/Proxies"];
    NSArray *patterns = @[@"State:/Network/Service/[^/]+/(IPv4|IPv6|PPP)"];
    if (SCDynamicStoreSetNotificationKeys(self.routeStore, (__bridge CFArrayRef)keys, (__bridge CFArrayRef)patterns)) {
        SCDynamicStoreSetDispatchQueue(self.routeStore, dispatch_get_main_queue());
    }
}

- (void)scheduleRouteRefresh {
    [self.routeTimer invalidate];
    [self.publicIP cancel];
    self.lastResult = nil;
    self.busy = self.automatic;
    [self renderPublicAddress];
    if (!self.automatic) return;
    __weak NetworkApp *weakSelf = self;
    self.routeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:NO block:^(NSTimer *timer) {
        [weakSelf refreshPublicAddress];
    }];
}

- (void)didWake:(NSNotification *)notification {
    [self sampleNow];
    [self scheduleRouteRefresh];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }

- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)visible {
    [self.window deminiaturize:nil];
    [self.window makeKeyAndOrderFront:nil];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self.sampleTimer invalidate];
    [self.publicTimer invalidate];
    [self.routeTimer invalidate];
    [self.publicIP cancel];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    if (self.routeStore) {
        SCDynamicStoreSetDispatchQueue(self.routeStore, NULL);
        CFRelease(self.routeStore);
        self.routeStore = NULL;
    }
}
@end

#ifndef NETWORK_TRAFFIC_TEST
int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) NetworkApp *delegate = [[NetworkApp alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
#endif

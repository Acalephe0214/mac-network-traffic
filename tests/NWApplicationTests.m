#define NETWORK_TRAFFIC_TEST 1
#import "../src/main.m"

static void require(BOOL pass, NSString *message) {
    if (!pass) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static void selectSegment(NSSegmentedControl *control, NSInteger index) {
    control.selectedSegment = index;
    require([NSApp sendAction:control.action to:control.target from:control], @"Dashboard action");
}

static NSMenuItem *lookupAction(SEL action) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        for (NSMenuItem *item in top.submenu.itemArray) {
            if (item.action == action) return item;
        }
    }
    return nil;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSNotification *launched = [NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:NSApp];
        NSNotification *terminating = [NSNotification notificationWithName:NSApplicationWillTerminateNotification object:NSApp];
        NSString *suite = [@"NetworkTraffic.Tests." stringByAppendingString:[NSUUID UUID].UUIDString];
        NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [prefs setBool:NO forKey:autoKey];
        NetworkApp *first = [NetworkApp new];
        first.preferences = prefs;
        [first applicationDidFinishLaunching:launched];
        require([first.window.title isEqual:@"网络流量"], @"Chinese default window title");
        require(!first.automatic && !first.publicTimer && !first.busy, @"Manual mode sends no automatic query");
        require(!first.dashboard.sessionScope, @"Default scope is boot");
        selectSegment([first.dashboard valueForKey:@"languageControl"], 1);
        selectSegment([first.dashboard valueForKey:@"scopeControl"], 1);
        require(first.english && [first.window.title isEqual:@"Network Traffic"], @"Live localized window title");
        require([lookupAction(@selector(refreshFromMenu:)).title isEqual:@"Refresh Public IP"], @"English menu");
        require([lookupAction(@selector(showPrivacy:)).title isEqual:@"Privacy & Public IP"], @"English help");
        require([[prefs stringForKey:scopeKey] isEqual:@"session"], @"Scope preference saved");
        [first scheduleRouteRefresh];
        require(!first.busy && !first.routeTimer, @"Network change respects manual mode");
        [first applicationWillTerminate:terminating];
        [first.window orderOut:nil];

        NetworkApp *again = [NetworkApp new];
        again.preferences = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [again applicationDidFinishLaunching:launched];
        require(again.english && again.dashboard.sessionScope && !again.automatic, @"Relaunch restores all preferences");
        selectSegment([again.dashboard valueForKey:@"languageControl"], 0);
        require([lookupAction(@selector(refreshFromMenu:)).title isEqual:@"刷新公网 IP"], @"Chinese menu restored");
        require(again.dashboard.sessionScope, @"Language switch preserves chosen traffic scope");
        require(again.sampleTimer.isValid && again.sampleTimer.timeInterval == 1, @"Sampling timer installed");
        [again applicationWillTerminate:terminating];
        [again.window orderOut:nil];
        [prefs removePersistentDomainForName:suite];
        puts("PASS: native actions, bilingual menus and titles, persisted language and scope, manual IP privacy mode, route changes, relaunch, sampling timer.");
    }
    return 0;
}

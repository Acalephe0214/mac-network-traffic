#import <AppKit/AppKit.h>
#import <math.h>
#import "NWDashboard.h"

// Runs offscreen. Fixtures use the documentation-only IP ranges from RFC 5737
// and RFC 3849. Pass a directory argument to write the four reference PNGs.
static unsigned checks;
static void check(BOOL condition, NSString *message) {
    checks++;
    if (!condition) {
        NSLog(@"FAIL: %@", message);
        exit(1);
    }
}

static void assertFrames(NSView *panel) {
    for (NSView *child in panel.subviews) {
        check(NSContainsRect(panel.bounds, child.frame), [NSString stringWithFormat:@"outside parent: %@", child]);
        if ([child isKindOfClass:NSClassFromString(@"NWPanel")]) assertFrames(child);
        if ([child isKindOfClass:NSTextField.class]) {
            NSTextField *field = (id)child;
            CGFloat width = field.frame.size.width;
            if (field.maximumNumberOfLines == 1) {
                check(field.intrinsicContentSize.width <= width,
                      [NSString stringWithFormat:@"insufficient width for %@", field.stringValue]);
            } else {
                NSRect needed = [field.attributedStringValue boundingRectWithSize:NSMakeSize(width - 5, CGFLOAT_MAX)
                    options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading];
                check(ceil(needed.size.height) <= field.frame.size.height,
                      [NSString stringWithFormat:@"insufficient height for %@", field.stringValue]);
            }
        }
    }
    for (NSUInteger i = 0; i < panel.subviews.count; i++) {
        for (NSUInteger j = i + 1; j < panel.subviews.count; j++) {
            NSView *a = panel.subviews[i], *b = panel.subviews[j];
            check(!NSIntersectsRect(a.frame, b.frame), [NSString stringWithFormat:@"overlap: %@, %@", a, b]);
        }
    }
}

static void capture(NSWindow *window, NSString *directory, NSString *filename) {
    [window.contentView layoutSubtreeIfNeeded];
    assertFrames(window.contentView);
    if (!directory) return;
    [window.contentView displayIfNeeded];
    NSRect bounds = window.contentView.bounds;
    NSBitmapImageRep *bitmap = [window.contentView bitmapImageRepForCachingDisplayInRect:bounds];
    [window.contentView cacheDisplayInRect:bounds toBitmapImageRep:bitmap];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    check([png writeToFile:[directory stringByAppendingPathComponent:filename] atomically:YES], @"PNG output");
}

static void selectSegment(NSSegmentedControl *control, NSInteger index) {
    control.selectedSegment = index;
    [NSApp sendAction:control.action to:control.target from:control];
}

static NSString *fieldText(id object, NSString *key) {
    return [[object valueForKey:key] stringValue];
}

// Render the shipping AppKit content view offscreen at 2x. Only the sample
// readings and the surrounding presentation background are staged.
static void writePreview(NSString *directory) {
    NWDashboard *dashboard = [NWDashboard new];
    dashboard.english = YES;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 840, 650)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.title = @"Network Traffic";
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.contentViewController = dashboard;
    [window setContentSize:NSMakeSize(840, 650)];
    double down = 0, up = 0, now = NSProcessInfo.processInfo.systemUptime;
    NSMutableArray *history = [NSMutableArray array];
    for (NSInteger i = 0; i < 60; i++) {
        double burst1 = exp(-pow((i - 15.0) / 7.5, 2));
        double burst2 = exp(-pow((i - 43.0) / 9.2, 2));
        double burst3 = exp(-pow((i - 64.0) / 4.7, 2));
        down = 790000 + 3800000 * burst1 + 6700000 * burst2 + 6500000 * burst3 +
            440000 * sin(0.49 * i) + 155000 * sin(1.61 * i);
        up = 420000 + 980000 * burst1 + 640000 * burst2 + 440000 * burst3 + 125000 * sin(.37 * i);
        [history addObject:@[@(now - 59 + i), @(down), @(up), @YES]];
    }
    [dashboard updateSample:@{@"interface":@"en0", @"online":@YES, @"countersAvailable":@YES, @"ratesAvailable":@YES,
        @"upRate":@(up), @"downRate":@(down), @"downTotal":@18734502813ULL, @"upTotal":@1341065472ULL,
        @"bootDate":[NSDate dateWithTimeIntervalSince1970:1795996522],
        @"localIPv4":@"192.0.2.10", @"localIPv6":@"2001:db8:3c4d:15::21"}];
    [dashboard updatePublicIP:@"198.51.100.26" detail:@"ipify  ·  2:03:25 PM" busy:NO];
    NSView *trend = [dashboard valueForKey:@"trend"];
    [[trend valueForKey:@"points"] setArray:history];
    trend.needsDisplay = YES;
    [window.contentView layoutSubtreeIfNeeded];
    assertFrames(window.contentView);
    NSView *frame = window.contentView;
    [frame layoutSubtreeIfNeeded];
    NSSize windowSize = frame.bounds.size;
    NSBitmapImageRep *windowBitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)windowSize.width * 2 pixelsHigh:(NSInteger)windowSize.height * 2 bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    windowBitmap.size = windowSize;
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:windowBitmap];
    NSSize canvasSize = NSMakeSize(windowSize.width + 68, windowSize.height + 64);
    NSBitmapImageRep *canvas = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)canvasSize.width * 2 pixelsHigh:(NSInteger)canvasSize.height * 2 bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:canvas]];
    NSAffineTransform *scale = [NSAffineTransform transform];
    [scale scaleBy:2];
    [scale concat];
    NSColor *a = [NSColor colorWithSRGBRed:0.17 green:0.27 blue:0.29 alpha:1];
    NSColor *b = [NSColor colorWithSRGBRed:0.21 green:0.22 blue:0.29 alpha:1];
    NSGradient *background = [[NSGradient alloc] initWithStartingColor:a endingColor:b];
    [background drawInRect:NSMakeRect(0, 0, canvasSize.width, canvasSize.height) angle:15];
    NSRect rect = NSMakeRect(34, 34, windowSize.width, windowSize.height);
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:13 yRadius:13];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.36];
    shadow.shadowBlurRadius = 15;
    shadow.shadowOffset = NSMakeSize(0, -5);
    [shadow set];
    [[NSColor colorWithWhite:.1 alpha:1] setFill];
    [edge fill];
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext saveGraphicsState];
    [edge addClip];
    [windowBitmap drawInRect:rect];
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithWhite:1 alpha:0.13] setStroke];
    edge.lineWidth = .6;
    [edge stroke];
    [NSGraphicsContext restoreGraphicsState];
    canvas.size = canvasSize;
    NSData *png = [canvas representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    check([png writeToFile:[directory stringByAppendingPathComponent:@"preview.png"] atomically:YES], @"2x preview");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *directory = argc >= 2 ? [NSString stringWithUTF8String:argv[1]] : nil;
        if (directory) check([[NSFileManager defaultManager] createDirectoryAtPath:directory
                withIntermediateDirectories:YES attributes:nil error:nil], @"snapshot directory");
        NWDashboard *dashboard = [[NWDashboard alloc] init];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 840, 650)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        window.contentViewController = dashboard;
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        [window setContentSize:NSMakeSize(840, 650)];
        __block NSInteger languageEvents = 0, scopeEvents = 0, refreshEvents = 0;
        dashboard.onLanguageChange = ^(BOOL english){ languageEvents++; };
        dashboard.onScopeChange = ^(BOOL session){ scopeEvents++; };
        dashboard.onRefreshIP = ^{ refreshEvents++; };

        NSDate *boot = [NSDate dateWithTimeIntervalSince1970:1760000000.0];
        NSDate *start = [boot dateByAddingTimeInterval:86400];
        NSMutableDictionary *sample = [@{@"interface":@"en0", @"online":@YES, @"countersAvailable":@YES, @"ratesAvailable":@YES,
            @"upRate":@543000, @"downRate":@5940000, @"downTotal":@34100000123ULL, @"upTotal":@1234000000,
            @"sessionUpTotal":@123456789, @"sessionDownTotal":@9007199254740993ULL,
            @"bootDate":boot, @"sessionDate":start, @"localIPv4":@"192.0.2.10",
            @"localIPv6":@"2001:0db8:ffff:ffff:ffff:ffff:ffff:ffff%en0"} mutableCopy];
        [dashboard updateSample:sample];
        [dashboard updatePublicIP:@"2001:db8::1" detail:@"上次查询 14:03:25 · ipify" busy:NO];
        NSView *trend = [dashboard valueForKey:@"trend"];
        NSMutableArray *points = [trend valueForKey:@"points"];
        [points removeAllObjects];
        double now = NSProcessInfo.processInfo.systemUptime;
        for (int i = 0; i < 59; i++) {
            double a = 2000000 * fmax(0.1, sin(i * .21) + .4 * cos(i * .7) + 1.5);
            double b = 600000 * fmax(0.1, .6 * sin(1 + i * .19) + .12 * cos(i * .4) + 1);
            [points addObject:@[@(now-59+i), @(a), @(b), @YES]];
        }
        [points addObject:@[@(now), sample[@"downRate"], sample[@"upRate"], @YES]];
        NSArray *series = [points copy];
        NSArray<NSTextField *> *values = [dashboard valueForKey:@"totalValues"];
        check([values[0].stringValue containsString:@"34.1"], @"boot total");
        check([values[0].toolTip containsString:@"34,100,000,123"], @"exact boot byte count");
        check([fieldText(dashboard, @"startLabel") containsString:@"开机时间"], @"Chinese boot timestamp");
        capture(window, directory, @"zh-light-boot.png");

        NSSegmentedControl *languages = [dashboard valueForKey:@"languageControl"];
        NSSegmentedControl *scopes = [dashboard valueForKey:@"scopeControl"];
        selectSegment(languages, 1);
        selectSegment(scopes, 1);
        check(languageEvents == 1 && scopeEvents == 1 && dashboard.english && dashboard.sessionScope, @"switch callbacks");
        check([languages.accessibilityLabel isEqual:@"Interface language"], @"translated accessibility label");
        check([[scopes labelForSegment:1] isEqualToString:@"This Session"], @"English scope");
        check([fieldText(dashboard, @"startLabel") containsString:@"Tracking started"], @"English session timestamp");
        check([values[0].toolTip containsString:@"9,007,199,254,740,993"], @"exact 64-bit session byte count");
        check([points isEqualToArray:series], @"both switches preserve every sample");
        sample[@"sessionDownTotal"] = @3521456123ULL;
        [dashboard updateSample:sample];
        NSArray<NSTextField *> *exact = [dashboard valueForKey:@"exactValues"];
        check([exact[0].stringValue isEqualToString:@"3,521,456,123 bytes"] && exact[0].isSelectable, @"read and copy exact total");
        [dashboard updatePublicIP:@"2001:db8::1" detail:@"Last checked at 14:03:25 · ipify" busy:NO];
        [window setContentSize:NSMakeSize(780,600)];
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        capture(window, directory, @"en-dark-session.png");

        sample[@"online"] = @NO;
        sample[@"ratesAvailable"] = @NO;
        sample[@"interface"] = @"";
        sample[@"localIPv4"] = @"";
        sample[@"localIPv6"] = @"";
        [dashboard updateSample:sample];
        [dashboard updatePublicIP:@"—" detail:@"The public IP service could not be reached. Check your network connection, then refresh to try again." busy:NO];
        check([fieldText(dashboard, @"downRate") containsString:@"Sampling"], @"No fabricated zero speed");
        check([fieldText(dashboard, @"status") isEqualToString:@"Disconnected"], @"offline");
        check(![points.lastObject[3] boolValue], @"missing samples make a chart gap");
        NSButton *refresh = [dashboard valueForKey:@"refresh"];
        [NSApp sendAction:refresh.action to:refresh.target from:refresh];
        check(refreshEvents == 1, @"refresh action");
        [window.contentView layoutSubtreeIfNeeded];
        assertFrames(window.contentView);
        [dashboard updatePublicIP:@"—" detail:@"Waiting for a response from the public IP service." busy:YES];
        check(!refresh.enabled && [refresh.title isEqualToString:@"Checking…"], @"lookup in progress");
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        capture(window, directory, @"en-light-offline.png");

        dashboard.english = NO;
        [sample removeObjectForKey:@"sessionDate"];
        sample[@"countersAvailable"] = @NO;
        [dashboard updateSample:sample];
        [dashboard updatePublicIP:@"—" detail:@"暂时无法查询公网 IP。请检查网络连接后重试。" busy:NO];
        check([fieldText(dashboard, @"startLabel") containsString:@"等待"], @"absent session start");
        check([fieldText(dashboard, @"status") isEqualToString:@"暂时无法统计"], @"unavailable counters");
        check([values[0].stringValue isEqualToString:@"—"], @"unavailable total");
        check([refresh.title isEqualToString:@"刷新公网 IP"] && refresh.enabled, @"translated refresh button");
        check([refresh.accessibilityLabel isEqual:@"刷新公网 IP"], @"translated refresh accessibility");
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        capture(window, directory, @"zh-dark-unavailable.png");
        if (directory) writePreview(directory);
        NSLog(@"Passed %u dashboard assertions", checks);
    }
    return 0;
}

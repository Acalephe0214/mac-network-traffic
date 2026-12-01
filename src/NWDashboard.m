#import "NWDashboard.h"
#import <math.h>

static NSColor *NWRGB(unsigned hex) {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 255) / 255.0
                               green:((hex >> 8) & 255) / 255.0
                                blue:(hex & 255) / 255.0 alpha:1];
}

static NSColor *NWAdaptive(unsigned light, unsigned dark) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSString *name = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        return NWRGB([name isEqualToString:NSAppearanceNameDarkAqua] ? dark : light);
    }];
}

static NSColor *NWDown(void) { return NWAdaptive(0x08796b, 0x5ddbc0); }
static NSColor *NWUp(void) { return NWAdaptive(0x6554b5, 0xada1ff); }
static NSColor *NWMuted(void) { return NWAdaptive(0x596772, 0xadb9c1); }
static NSColor *NWRule(void) { return NWAdaptive(0xdce2e5, 0x3b464c); }

static NSTextField *NWLabel(NSString *string, CGFloat size, NSFontWeight weight) {
    NSTextField *label = [NSTextField labelWithString:string];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    return label;
}

static void NWValue(NSTextField *field, NSString *text) {
    if (![field.stringValue isEqualToString:text]) field.stringValue = text;
}

static NSArray<NSString *> *NWQuantity(double bytes) {
    NSArray *units = @[@"B", @"KB", @"MB", @"GB", @"TB", @"PB", @"EB"];
    bytes = isfinite(bytes) ? MAX(0, bytes) : 0;
    NSUInteger unit = 0;
    while (bytes >= 1000 && unit + 1 < units.count) {
        bytes /= 1000;
        unit++;
    }
    int digits = (unit == 0 || bytes >= 100) ? 0 : (bytes >= 10 ? 1 : 2);
    if (round(bytes * pow(10, digits)) / pow(10, digits) >= 1000 && unit + 1 < units.count) {
        bytes = 1;
        unit++;
        digits = 2;
    }
    return @[[NSString stringWithFormat:@"%.*f", digits, bytes], units[unit]];
}

static NSString *NWRate(double bytes) {
    return [[NWQuantity(bytes) componentsJoinedByString:@" "] stringByAppendingString:@"/s"];
}

@interface NWPanel : NSView
@property(nonatomic, strong) NSColor *fill;
@property(nonatomic, strong) NSColor *stroke;
@property CGFloat radius;
@property(nonatomic, copy) void (^onLayout)(void);
@end

@implementation NWPanel
- (BOOL)isFlipped { return YES; }
- (void)layout {
    [super layout];
    if (self.onLayout) self.onLayout();
}
- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                         xRadius:self.radius yRadius:self.radius];
    [self.fill setFill];
    [shape fill];
    if (self.stroke) {
        [self.stroke setStroke];
        shape.lineWidth = 1;
        [shape stroke];
    }
}
@end

static NWPanel *NWCard(NSView *parent) {
    NWPanel *card = [[NWPanel alloc] initWithFrame:NSZeroRect];
    card.fill = NWAdaptive(0xffffff, 0x242c31);
    card.stroke = NWAdaptive(0xd7dfe1, 0x39444a);
    card.radius = 13;
    [parent addSubview:card];
    return card;
}

static void NWPlace(NSView *view, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    view.frame = NSMakeRect(round(x), round(y), MAX(0, round(width)), MAX(0, round(height)));
}

@interface NWTrend : NSView
@property(nonatomic) BOOL english;
- (void)sampleDown:(double)down up:(double)up available:(BOOL)available;
@end

@implementation NWTrend {
    NSMutableArray<NSArray<NSNumber *> *> *_points;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) _points = [NSMutableArray array];
    return self;
}
- (BOOL)isFlipped { return YES; }

- (void)sampleDown:(double)down up:(double)up available:(BOOL)available {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    while (_points.count && now - _points.firstObject[0].doubleValue > 60.0) {
        [_points removeObjectAtIndex:0];
    }
    [_points addObject:@[@(now), @(MAX(0, down)), @(MAX(0, up)), @(available)]];
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    if (width < 100 || height < 35) return;
    NSDictionary *axis = @{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular],
                           NSForegroundColorAttributeName:NWMuted()};
    CGFloat left = 0.5, right = width - 0.5, top = 15.0, bottom = height - 19.5;
    double peak = 0;
    for (NSArray<NSNumber *> *p in _points) {
        if (p[3].boolValue) peak = MAX(peak, MAX(p[1].doubleValue, p[2].doubleValue));
    }
    double magnitude = pow(10, floor(log10(MAX(peak, 1000))));
    double scale = ceil(MAX(peak, 1000) / magnitude) * magnitude;
    [NWRate(scale) drawAtPoint:NSMakePoint(0, 0) withAttributes:axis];
    NSString *startText = self.english ? @"60 s ago" : @"60 秒前";
    [startText drawAtPoint:NSMakePoint(0, bottom + 4) withAttributes:axis];
    NSString *nowText = self.english ? @"Now" : @"现在";
    [nowText drawAtPoint:NSMakePoint(width - [nowText sizeWithAttributes:axis].width, bottom + 4) withAttributes:axis];

    [NWRule() setStroke];
    for (NSInteger row = 0; row < 3; row++) {
        CGFloat y = floor(top + row * (bottom - top) / 2.0) + 0.5;
        NSBezierPath *line = [NSBezierPath bezierPath];
        if (row < 2) {
            CGFloat dash[] = {2.0, 4.0};
            [line setLineDash:dash count:2 phase:0];
        }
        [line moveToPoint:NSMakePoint(left, y)];
        [line lineToPoint:NSMakePoint(right, y)];
        line.lineWidth = 0.75;
        [line stroke];
    }
    if (_points.count == 0) return;
    NSTimeInterval now = _points.lastObject[0].doubleValue;
    for (NSInteger series = 1; series <= 2; series++) {
        NSColor *color = series == 1 ? NWDown() : NWUp();
        NSBezierPath *line = [NSBezierPath bezierPath];
        line.lineWidth = 2;
        if (series == 2) {
            CGFloat dash[] = {5, 3};
            [line setLineDash:dash count:2 phase:0];
        }
        line.lineJoinStyle = NSLineJoinStyleRound;
        line.lineCapStyle = NSLineCapStyleRound;
        NSPoint last = NSZeroPoint;
        BOOL drawing = NO;
        NSTimeInterval previous = 0;
        for (NSArray<NSNumber *> *p in _points) {
            if (!p[3].boolValue) { drawing = NO; continue; }
            NSTimeInterval time = p[0].doubleValue;
            CGFloat x = right - (now - time) / 60.0 * (right - left);
            CGFloat y = bottom - (p[series].doubleValue / scale) * (bottom - top);
            last = NSMakePoint(x, y);
            if (drawing && time - previous < 3.5) [line lineToPoint:last];
            else [line moveToPoint:last];
            previous = time;
            drawing = YES;
        }
        [color setStroke];
        [line stroke];
        if (drawing) {
            [color setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(last.x - 2.3, last.y - 2.3, 4.6, 4.6)] fill];
        }
    }
}
@end

@interface NWDashboard ()
@property(nonatomic, strong) NWPanel *root, *statusPill, *statusLight, *traffic, *addresses;
@property(nonatomic, strong) NSTextField *titleLabel, *startLabel, *methodLabel, *status;
@property(nonatomic, strong) NSSegmentedControl *languageControl, *scopeControl;
@property(nonatomic, strong) NSArray<NWPanel *> *totals, *iconPlates;
@property(nonatomic, strong) NSArray<NSTextField *> *totalValues, *totalNames, *exactValues;
@property(nonatomic, strong) NSArray<NSImageView *> *icons;
@property(nonatomic, strong) NSTextField *trafficTitle, *downRate, *upRate, *addressTitle, *ipDetail;
@property(nonatomic, strong) NWTrend *trend;
@property(nonatomic, strong) NSArray<NSTextField *> *addressKeys, *addressValues;
@property(nonatomic, strong) NSButton *refresh;
@property(nonatomic, copy) NSDictionary *currentSample;
@property(nonatomic, strong) NSDateFormatter *dateFormat;
@property(nonatomic, strong) NSNumberFormatter *integerFormat;
@property(nonatomic) BOOL publicBusy;
@end

@implementation NWDashboard

- (NSString *)zh:(NSString *)zh en:(NSString *)en {
    return self.english ? en : zh;
}

- (void)loadView {
    self.root = [[NWPanel alloc] initWithFrame:NSMakeRect(0, 0, 840, 650)];
    self.root.fill = NWAdaptive(0xf3f6f6, 0x192024);
    self.view = self.root;
    self.titleLabel = NWLabel(@"", 27, NSFontWeightSemibold);
    self.startLabel = NWLabel(@"", 13, NSFontWeightMedium);
    self.startLabel.textColor = NWMuted();
    self.startLabel.alignment = NSTextAlignmentRight;
    self.methodLabel = NWLabel(@"", 13, NSFontWeightRegular);
    self.methodLabel.textColor = NWMuted();
    for (NSView *field in @[self.titleLabel, self.startLabel, self.methodLabel]) [self.root addSubview:field];

    self.statusPill = [[NWPanel alloc] initWithFrame:NSZeroRect];
    self.statusPill.radius = 12;
    [self.root addSubview:self.statusPill];
    self.statusLight = [[NWPanel alloc] initWithFrame:NSZeroRect];
    self.statusLight.radius = 4;
    [self.statusPill addSubview:self.statusLight];
    self.status = NWLabel(@"", 13, NSFontWeightMedium);
    [self.statusPill addSubview:self.status];

    self.languageControl = [NSSegmentedControl segmentedControlWithLabels:@[@"中文", @"English"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(languageSelected:)];
    self.scopeControl = [NSSegmentedControl segmentedControlWithLabels:@[@"", @""]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(scopeSelected:)];
    for (NSSegmentedControl *control in @[self.languageControl, self.scopeControl]) {
        control.segmentStyle = NSSegmentStyleRounded;
        control.controlSize = NSControlSizeRegular;
        control.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        [self.root addSubview:control];
    }

    NSMutableArray *cards = [NSMutableArray array], *names = [NSMutableArray array], *values = [NSMutableArray array];
    NSMutableArray *plates = [NSMutableArray array], *icons = [NSMutableArray array], *exact = [NSMutableArray array];
    for (NSInteger i = 0; i < 2; i++) {
        NWPanel *card = NWCard(self.root);
        NWPanel *plate = [[NWPanel alloc] initWithFrame:NSZeroRect];
        plate.fill = i == 0 ? NWAdaptive(0xdef3ec, 0x26463e) : NWAdaptive(0xedeafa, 0x3b3453);
        plate.radius = 8;
        [card addSubview:plate];
        NSString *symbol = i == 0 ? @"arrow.down" : @"arrow.up";
        NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]];
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightSemibold];
        icon.contentTintColor = i == 0 ? NWDown() : NWUp();
        [icon setAccessibilityElement:NO];
        [plate addSubview:icon];
        NSTextField *name = NWLabel(@"", 14, NSFontWeightMedium);
        name.textColor = NWMuted();
        NSTextField *value = NWLabel(@"—", 37, NSFontWeightSemibold);
        [card addSubview:name];
        [card addSubview:value];
        NSTextField *byteCount = NWLabel(@"", 12, NSFontWeightRegular);
        byteCount.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        byteCount.textColor = NWMuted();
        byteCount.selectable = YES;
        [card addSubview:byteCount];
        [exact addObject:byteCount];
        [cards addObject:card]; [names addObject:name]; [values addObject:value];
        [plates addObject:plate]; [icons addObject:icon];
    }
    self.totals = cards; self.totalNames = names; self.totalValues = values;
    self.iconPlates = plates; self.icons = icons; self.exactValues = exact;

    self.traffic = NWCard(self.root);
    self.trafficTitle = NWLabel(@"", 17, NSFontWeightSemibold);
    self.downRate = NWLabel(@"", 13, NSFontWeightMedium);
    self.upRate = NWLabel(@"", 13, NSFontWeightMedium);
    for (NSTextField *label in @[self.downRate, self.upRate]) {
        label.font = [NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightMedium];
        label.alignment = NSTextAlignmentRight;
    }
    self.downRate.textColor = NWDown();
    self.upRate.textColor = NWUp();
    self.trend = [[NWTrend alloc] initWithFrame:NSZeroRect];
    [self.trend setAccessibilityElement:YES];
    [self.trend setAccessibilityRole:NSAccessibilityImageRole];
    for (NSView *view in @[self.trafficTitle, self.downRate, self.upRate, self.trend]) [self.traffic addSubview:view];

    self.addresses = NWCard(self.root);
    self.addressTitle = NWLabel(@"", 17, NSFontWeightSemibold);
    [self.addresses addSubview:self.addressTitle];
    self.refresh = [NSButton buttonWithTitle:@"" target:self action:@selector(refreshClicked:)];
    self.refresh.bezelStyle = NSBezelStyleRounded;
    self.refresh.controlSize = NSControlSizeRegular;
    self.refresh.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    self.refresh.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:nil];
    self.refresh.imagePosition = NSImageLeading;
    self.refresh.imageScaling = NSImageScaleProportionallyDown;
    [self.addresses addSubview:self.refresh];
    self.ipDetail = NWLabel(@"", 13, NSFontWeightRegular);
    self.ipDetail.textColor = NWMuted();
    self.ipDetail.lineBreakMode = NSLineBreakByWordWrapping;
    self.ipDetail.maximumNumberOfLines = 2;
    [self.addresses addSubview:self.ipDetail];
    NSMutableArray *keys = [NSMutableArray array], *fields = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        NSTextField *label = NWLabel(@"", 14, NSFontWeightMedium);
        label.textColor = NWMuted();
        NSTextField *field = NWLabel(@"—", 14, NSFontWeightMedium);
        field.font = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightRegular];
        field.selectable = YES;
        [self.addresses addSubview:label]; [self.addresses addSubview:field];
        [keys addObject:label]; [fields addObject:field];
    }
    self.addressKeys = keys; self.addressValues = fields;
    __weak NWDashboard *weakSelf = self;
    self.root.onLayout = ^{ [weakSelf layoutContents]; };
    [self showLanguage];
    [self layoutContents];
}

- (void)setEnglish:(BOOL)english {
    if (_english == english) return;
    _english = english;
    if (self.isViewLoaded) [self showLanguage];
}

- (void)setSessionScope:(BOOL)sessionScope {
    if (_sessionScope == sessionScope) return;
    _sessionScope = sessionScope;
    if (self.isViewLoaded) [self showSample];
}

- (void)languageSelected:(NSSegmentedControl *)control {
    self.english = (control.selectedSegment == 1);
    if (self.onLanguageChange) self.onLanguageChange(self.english);
}

- (void)scopeSelected:(NSSegmentedControl *)control {
    self.sessionScope = (control.selectedSegment == 1);
    if (self.onScopeChange) self.onScopeChange(self.sessionScope);
}

- (void)refreshClicked:(id)sender {
    if (self.onRefreshIP) self.onRefreshIP();
}

- (void)showLanguage {
    NSLocale *locale = [NSLocale localeWithLocaleIdentifier:self.english ? @"en_US" : @"zh_CN"];
    self.dateFormat = [[NSDateFormatter alloc] init];
    self.dateFormat.locale = locale;
    self.dateFormat.timeZone = [NSTimeZone localTimeZone];
    self.dateFormat.dateFormat = [self zh:@"yyyy年M月d日 HH:mm:ss" en:@"MMM d, yyyy 'at' HH:mm:ss"];
    self.integerFormat = [[NSNumberFormatter alloc] init];
    self.integerFormat.locale = locale;
    self.integerFormat.numberStyle = NSNumberFormatterDecimalStyle;
    self.integerFormat.maximumFractionDigits = 0;
    self.languageControl.selectedSegment = self.english ? 1 : 0;
    [self.languageControl setWidth:52 forSegment:0];
    [self.languageControl setWidth:65 forSegment:1];
    [self.languageControl setAccessibilityLabel:[self zh:@"界面语言" en:@"Interface language"]];
    [self.languageControl setToolTip:[self zh:@"使用简体中文" en:@"Switch to Simplified Chinese"] forSegment:0];
    [self.languageControl setToolTip:[self zh:@"使用英语" en:@"Switch to English"] forSegment:1];
    NSArray *scopeNames = @[[self zh:@"本次开机" en:@"Since Boot"], [self zh:@"本次打开" en:@"This Session"]];
    [self.scopeControl setAccessibilityLabel:[self zh:@"流量统计范围" en:@"Traffic reporting period"]];
    for (NSInteger i = 0; i < 2; i++) {
        [self.scopeControl setLabel:scopeNames[i] forSegment:i];
        [self.scopeControl setWidth:(self.english ? 96 : 80) forSegment:i];
        [self.scopeControl setToolTip:i == 0 ? [self zh:@"查看本次系统开机以来的网卡流量" en:@"Show traffic reported since this Mac started"]
                                             : [self zh:@"查看本次打开应用以来测得的流量" en:@"Show traffic measured during this app session"] forSegment:i];
    }
    self.titleLabel.stringValue = [self zh:@"网络概览" en:@"Network overview"];
    self.trafficTitle.stringValue = [self zh:@"实时速率" en:@"Live traffic"];
    self.addressTitle.stringValue = [self zh:@"网络地址" en:@"IP addresses"];
    self.totalNames[0].stringValue = [self zh:@"累计下载" en:@"Downloaded"];
    self.totalNames[1].stringValue = [self zh:@"累计上传" en:@"Uploaded"];
    [self.downRate setAccessibilityLabel:[self zh:@"下载速度" en:@"Download speed"]];
    [self.upRate setAccessibilityLabel:[self zh:@"上传速度" en:@"Upload speed"]];
    NSString *chartTitle = [self zh:@"最近 60 秒的网速，实线为下载，虚线为上传。"
                                  en:@"Network speeds over the last 60 seconds. The solid line shows downloads and the dashed line shows uploads."];
    [self.trend setAccessibilityLabel:chartTitle];
    self.trend.toolTip = chartTitle;
    self.trend.english = self.english;
    self.trend.needsDisplay = YES;
    NSArray *keys = @[[self zh:@"本机 IPv4" en:@"Local IPv4"], [self zh:@"本机 IPv6" en:@"Local IPv6"], [self zh:@"公网 IP" en:@"Public IP"]];
    for (NSInteger i = 0; i < 3; i++) {
        self.addressKeys[i].stringValue = keys[i];
        [self.addressValues[i] setAccessibilityLabel:keys[i]];
    }
    NSString *refreshLabel = [self zh:@"刷新公网 IP" en:@"Refresh public IP"];
    [self.refresh setAccessibilityLabel:refreshLabel];
    self.refresh.toolTip = [self zh:@"立即查询当前公网出口地址" en:@"Check the current public-facing IP address"];
    [self showRefreshButton];
    [self showSample];
}

- (void)layoutContents {
    CGFloat w = self.root.bounds.size.width, h = self.root.bounds.size.height;
    CGFloat margin = 28, inside = w - 2 * margin;
    CGFloat titleWidth = ceil(self.titleLabel.intrinsicContentSize.width) + 10;
    NWPlace(self.titleLabel, margin - 2, 16, titleWidth, 39);
    CGFloat statusWidth = MIN(220, ceil(self.status.intrinsicContentSize.width) + 39);
    NWPlace(self.statusPill, margin + titleWidth + 9, 24, statusWidth, 25);
    NWPlace(self.statusLight, 11, 8.5, 8, 8);
    NWPlace(self.status, 24, 4, statusWidth - 30, 18);
    NWPlace(self.languageControl, w - margin - 128, 22, 128, 28);
    CGFloat scopeWidth = self.english ? 206 : 174;
    NWPlace(self.scopeControl, margin - 3, 68, scopeWidth, 29);
    NWPlace(self.startLabel, margin + scopeWidth + 8, 74, inside - scopeWidth - 8, 22);

    CGFloat half = floor((inside - 14) / 2);
    for (NSInteger i = 0; i < 2; i++) {
        CGFloat x = i ? margin + half + 14 : margin;
        NWPlace(self.totals[i], x, 104, i ? inside - 14 - half : half, 110);
        NWPlace(self.iconPlates[i], 19, 13, 25, 25);
        NWPlace(self.icons[i], 3, 3, 19, 19);
        NWPlace(self.totalNames[i], 52, 16, half - 72, 22);
        NWPlace(self.totalValues[i], 17, 39, half - 34, 44);
        NWPlace(self.exactValues[i], 19, 84, half - 38, 18);
    }
    NWPlace(self.methodLabel, margin, 222, inside, 20);
    CGFloat addressHeight = 183;
    CGFloat addressTop = h - 22 - addressHeight;
    CGFloat chartTop = 249, chartHeight = addressTop - 13 - chartTop;
    NWPlace(self.traffic, margin, chartTop, inside, chartHeight);
    NWPlace(self.trafficTitle, 19, 13, 155, 26);
    CGFloat upWidth = MAX(111, ceil(self.upRate.intrinsicContentSize.width) + 16);
    CGFloat downWidth = MAX(111, ceil(self.downRate.intrinsicContentSize.width) + 16);
    NWPlace(self.upRate, inside - 20 - upWidth, 18, upWidth, 20);
    NWPlace(self.downRate, inside - 32 - upWidth - downWidth, 18, downWidth, 20);
    NWPlace(self.trend, 21, 43, inside - 42, chartHeight - 52);

    NWPlace(self.addresses, margin, addressTop, inside, addressHeight);
    NWPlace(self.addressTitle, 19, 13, 175, 26);
    NWPlace(self.refresh, inside - 166, 12, 148, 26);
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat rowTop = 46 + i * 32;
        NWPlace(self.addressKeys[i], 20, rowTop + 1, 95, 21);
        NWPlace(self.addressValues[i], 124, rowTop, inside - 146, 23);
    }
    NWPlace(self.ipDetail, 124, 139, inside - 146, 37);
}

- (void)showPeriod {
    BOOL session = self.sessionScope;
    self.scopeControl.selectedSegment = session ? 1 : 0;
    NSDate *start = self.currentSample[session ? @"sessionDate" : @"bootDate"];
    NSString *label = session ? [self zh:@"开始统计" en:@"Tracking started"] : [self zh:@"开机时间" en:@"Mac started"];
    if (start) {
        NSString *date = [self.dateFormat stringFromDate:start];
        NWValue(self.startLabel, [NSString stringWithFormat:@"%@  %@", label, date]);
    } else {
        NWValue(self.startLabel, session ? [self zh:@"正在等待首个有效样本" en:@"Waiting for the first reading"]
                                         : [self zh:@"暂时无法获取开机时间" en:@"Boot time unavailable"]);
    }
    [self.startLabel setAccessibilityLabel:[self zh:@"统计起算时间" en:@"Beginning of reporting period"]];
    NSString *note = session ? [self zh:@"仅累计本次打开后测得的实体网卡流量。" en:@"Includes traffic measured on physical interfaces during this session."]
                             : [self zh:@"根据实体网卡计数。开机后接入或重置的网卡可能仅有部分记录。"
                                     en:@"Physical interface totals may be partial for adapters connected or reset after boot."];
    NWValue(self.methodLabel, note);
    self.methodLabel.toolTip = session ? [self zh:@"每块网卡从本次首次有效读数起算。退出应用后，本次统计结束。"
                                              en:@"Each adapter starts at its first valid reading in this session. Quitting the app ends the session."]
                                       : [self zh:@"统计可读取的实体网卡。网卡重置、移除或重新接入可能影响系统报告的累计值。"
                                              en:@"Totals use readable physical interfaces. Resetting, removing or reconnecting an adapter can affect the values reported by macOS."];
}

- (void)showTotal:(NSNumber *)count direction:(NSInteger)i {
    BOOL available = count != nil;
    NSArray<NSString *> *q = available ? NWQuantity(count.doubleValue) : @[@"—", @""];
    NSMutableAttributedString *value = [[NSMutableAttributedString alloc] initWithString:q[0] attributes:@{
        NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:37 weight:NSFontWeightSemibold], NSForegroundColorAttributeName:NSColor.labelColor}];
    if (available) {
        NSAttributedString *unit = [[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:q[1]] attributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:17 weight:NSFontWeightMedium], NSForegroundColorAttributeName:NWMuted()}];
        [value appendAttributedString:unit];
    }
    self.totalValues[i].attributedStringValue = value;
    NSString *tip = [self zh:@"暂时无法统计" en:@"Total unavailable"];
    NSString *exactText = @"";
    if (available) {
        NSDecimalNumber *exact = [NSDecimalNumber decimalNumberWithString:count.stringValue];
        exactText = [NSString stringWithFormat:@"%@ %@", [self.integerFormat stringFromNumber:exact], [self zh:@"字节" en:@"bytes"]];
        tip = [exactText stringByAppendingString:@" · 1 GB = 1,000,000,000 B"];
    }
    NWValue(self.exactValues[i], exactText);
    [self.exactValues[i] setAccessibilityLabel:i == 0 ? [self zh:@"下载字节数" en:@"Downloaded bytes"] : [self zh:@"上传字节数" en:@"Uploaded bytes"]];
    self.totals[i].toolTip = tip;
    self.totalValues[i].toolTip = tip;
    [self.totalValues[i] setAccessibilityLabel:self.totalNames[i].stringValue];
    [self.totalValues[i] setAccessibilityHelp:tip];
}

- (void)showSample {
    [self showPeriod];
    NSDictionary *sample = self.currentSample;
    BOOL available = sample && [sample[@"countersAvailable"] ?: @YES boolValue];
    BOOL ratesAvailable = available && [sample[@"ratesAvailable"] ?: @YES boolValue];
    BOOL online = [sample[@"online"] boolValue];
    NSString *interface = sample[@"interface"];
    NSString *status = [self zh:@"正在读取" en:@"Reading…"];
    if (sample && !available) status = [self zh:@"暂时无法统计" en:@"Counters unavailable"];
    else if (sample && !online) status = [self zh:@"未连接" en:@"Disconnected"];
    else if (sample) {
        status = [self zh:@"已连接" en:@"Connected"];
        if (interface.length) status = [status stringByAppendingFormat:@" · %@", interface];
    }
    NWValue(self.status, status);
    self.status.toolTip = [self zh:@"本机网络接口的连接状态" en:@"Connection status of the local interface"];
    self.statusPill.fill = online && available ? NWAdaptive(0xe2f2eb, 0x264239) : NWAdaptive(0xe6eaec, 0x343e44);
    self.statusLight.fill = online && available ? NWDown() : NWMuted();
    self.statusPill.needsDisplay = YES;
    self.statusLight.needsDisplay = YES;
    for (NSInteger i = 0; i < 2; i++) {
        NSString *key = self.sessionScope ? (i == 0 ? @"sessionDownTotal" : @"sessionUpTotal") : (i == 0 ? @"downTotal" : @"upTotal");
        [self showTotal:available && (!self.sessionScope || sample[@"sessionDate"]) ? sample[key] : nil direction:i];
    }
    NSString *ratePlaceholder = available ? [self zh:@"采样中…" en:@"Sampling…"] : @"—";
    double down = [sample[@"downRate"] doubleValue], up = [sample[@"upRate"] doubleValue];
    NWValue(self.downRate, [[self zh:@"↓ 下载  " en:@"↓ Download  "] stringByAppendingString:ratesAvailable ? NWRate(down) : ratePlaceholder]);
    NWValue(self.upRate, [[self zh:@"↑ 上传  " en:@"↑ Upload  "] stringByAppendingString:ratesAvailable ? NWRate(up) : ratePlaceholder]);
    NSString *rateTip = [self zh:@"速率来自相邻两次有效读数，单位为字节／秒。"
                            en:@"Speeds are calculated from consecutive valid readings in bytes per second."];
    self.downRate.toolTip = rateTip;
    self.upRate.toolTip = rateTip;
    [self.trend setAccessibilityValue:[NSString stringWithFormat:@"%@, %@", self.downRate.stringValue, self.upRate.stringValue]];
    for (NSInteger i = 0; i < 2; i++) {
        NSString *ip = sample[i == 0 ? @"localIPv4" : @"localIPv6"];
        NWValue(self.addressValues[i], ip.length ? ip : @"—");
        self.addressValues[i].toolTip = ip.length ? ip : [self zh:@"当前接口未提供此地址" en:@"No address of this type on the current interface"];
    }
    self.root.needsLayout = YES;
}

- (void)updateSample:(NSDictionary *)sample {
    [self view];
    self.currentSample = sample;
    BOOL available = [sample[@"countersAvailable"] ?: @YES boolValue] && [sample[@"ratesAvailable"] ?: @YES boolValue];
    [self.trend sampleDown:[sample[@"downRate"] doubleValue] up:[sample[@"upRate"] doubleValue] available:available];
    [self showSample];
}

- (void)showRefreshButton {
    self.refresh.enabled = !self.publicBusy;
    self.refresh.title = self.publicBusy ? [self zh:@"正在查询…" en:@"Checking…"] : [self zh:@"刷新公网 IP" en:@"Refresh public IP"];
}

- (void)updatePublicIP:(NSString *)value detail:(NSString *)detail busy:(BOOL)busy {
    [self view];
    NWValue(self.addressValues[2], value.length ? value : @"—");
    NWValue(self.ipDetail, detail ?: @"");
    self.ipDetail.toolTip = detail;
    self.addressValues[2].toolTip = value;
    self.publicBusy = busy;
    [self showRefreshButton];
}
@end

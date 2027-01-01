// AppDowngrade - downgrade an App Store app to an older version, built into jinsb.
//
// Swipe up on an app's home-screen icon and a panel lists that app's versions;
// tap one twice and it is installed over the current version. The same way the
// AppData panel in the iosdump build of jinsb does it:
//   1. iTunes lookup by bundle identifier -> trackId;
//   2. the version history at iosdump.apdoilaan.work/history/<trackId> gives the
//      external_identifier (Build ID) of each version;
//   3. AppStoreDaemon is asked for a price=0 redownload whose buyParameters carry
//      appExtVrsId=<Build ID>, so the system installs that older version.
//
// The Apple ID signed in to the App Store must be the one that bought (or got)
// the app; there is no purchaser check here. The old version is installed over
// the current one, so its data may not survive a version that cannot read it.

// AppStoreDaemon's private classes, declared for the compiler only; the real
// classes are SpringBoard's and are looked up by name at runtime.
@interface ASDPurchase : NSObject
- (void)setItemID:(NSNumber *)itemID;
- (void)setBundleID:(NSString *)bundleID;
- (void)setBuyParameters:(NSString *)buyParameters;
- (void)setIsUpdate:(BOOL)isUpdate;
- (void)setIsBackgroundUpdate:(BOOL)isBackgroundUpdate;
- (void)setIsRedownload:(BOOL)isRedownload;
- (void)setCreatesJobs:(BOOL)createsJobs;
- (void)setDisplaysOnLockScreen:(BOOL)displaysOnLockScreen;
@end
@interface ASDPurchaseManager : NSObject
+ (instancetype)sharedManager;
- (void)startPurchase:(ASDPurchase *)purchase withResultHandler:(id)handler;
@end

// SpringBoard's icon classes, likewise only declared.
@interface NSObject (AppDowngradeIcons)
- (id)icon;                              // SBIconView -> SBIcon
- (NSString *)applicationBundleID;       // SBApplicationIcon
- (NSString *)leafIdentifier;            // SBIcon: the bundle id for app icons
- (id)application;                       // SBApplicationIcon -> SBApplication
- (NSString *)bundleIdentifier;          // SBApplication
- (NSString *)displayName;               // SBIcon / SBApplication
+ (id)applicationProxyForIdentifier:(NSString *)identifier;   // LSApplicationProxy
- (NSString *)shortVersionString;        // LSApplicationProxy
- (id)windowSceneManager;                // UIApplication (SpringBoard)
- (id)activeDisplayWindowScene;
- (long)activeInterfaceOrientation;
@end

static NSDictionary *ad_fetchJSON(NSString *url) {
    NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:url]];
    if (!data) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [json isKindOfClass:NSDictionary.class] ? json : nil;
}

static NSDictionary *ad_lookup(NSString *bundleId, NSString *country) {
    NSMutableArray<NSString *> *countries = [NSMutableArray array];
    for (NSString *c in @[country ?: @"", @"cn", @"us", @"hk", @"tw", @"jp", @"sg"]) {
        NSString *code = [c.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (code.length && ![countries containsObject:code]) [countries addObject:code];
    }
    NSString *escaped = [bundleId stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    for (NSString *code in countries) {
        NSDictionary *json = ad_fetchJSON([NSString stringWithFormat:
            @"https://itunes.apple.com/lookup?bundleId=%@&limit=1&media=software&country=%@", escaped, code]);
        NSDictionary *result = [json[@"results"] firstObject];
        if ([result[@"trackId"] longLongValue]) {
            NSLog(@"AppDowngrade: found %@ trackId=%@ country=%@ latest=%@",
                  result[@"trackName"] ?: bundleId, result[@"trackId"], code, result[@"version"] ?: @"?");
            return result;
        }
    }
    return nil;
}

static NSArray<NSDictionary *> *ad_history(NSNumber *trackId) {
    NSDictionary *json = ad_fetchJSON([NSString stringWithFormat:@"https://iosdump.apdoilaan.work/history/%@", trackId]);
    NSArray *list = [json[@"data"] isKindOfClass:NSArray.class] ? json[@"data"] : nil;
    return list.count ? list : nil;
}

static BOOL ad_submit(NSString *bundleId, NSNumber *trackId, NSString *versionId) {
    // NSBundle, ASDPurchase and ASDPurchaseManager are SpringBoard's (RLTweak.h).
    NSBundle *framework = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/AppStoreDaemon.framework"];
    [framework load];
    Class purchaseClass = NSClassFromString(@"ASDPurchase");
    Class managerClass = NSClassFromString(@"ASDPurchaseManager");
    if (!purchaseClass || !managerClass) { NSLog(@"AppDowngrade: AppStoreDaemon classes unavailable"); return NO; }
    NSString *buyParams = [NSString stringWithFormat:
        @"productType=C&price=0&salableAdamId=%@&pricingParameters=pricingParameter&appExtVrsId=%@&clientBuyId=1&installed=0&trolled=1",
        trackId, versionId];
    ASDPurchase *purchase = [[purchaseClass alloc] init];
    [purchase setItemID:trackId];
    [purchase setBundleID:bundleId];
    [purchase setBuyParameters:buyParams];
    [purchase setIsUpdate:YES];
    [purchase setIsBackgroundUpdate:NO];
    [purchase setIsRedownload:YES];
    [purchase setCreatesJobs:YES];
    if ([purchase respondsToSelector:@selector(setDisplaysOnLockScreen:)])
        [purchase setDisplaysOnLockScreen:YES];
    ASDPurchaseManager *manager = [managerClass sharedManager];
    if (!manager || ![manager respondsToSelector:@selector(startPurchase:withResultHandler:)]) {
        NSLog(@"AppDowngrade: ASDPurchaseManager cannot start purchases");
        return NO;
    }
    [manager startPurchase:purchase withResultHandler:nil];
    NSLog(@"AppDowngrade: submitted %@ trackId=%@ Build ID=%@. Watch the home screen icon / App Store for progress.",
          bundleId, trackId, versionId);
    return YES;
}

// ---- the panel (a window of SpringBoard's, like ClipLog's) ----

@interface ADPanel : UIView <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UILabel *title;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSString *bundleId;
@property (nonatomic, strong) NSNumber *trackId;
@property (nonatomic, strong) NSArray<NSDictionary *> *versions;
@property (nonatomic) NSInteger pending;   // row tapped once, tap again to downgrade
- (void)ad_openForBundleId:(NSString *)bundleId name:(NSString *)name;
- (void)ad_close:(id)sender;
@end

static UIWindow *adWindow;
static ADPanel *adPanel;
static BOOL adOpen;
static CGSize adScreen;
static long adTurned;

static UIWindowScene *adScene(void) {
    @try { id m = [(id)[UIApplication sharedApplication] windowSceneManager]; id s = [m activeDisplayWindowScene]; if (s) return s; } @catch (NSException *e) {}
    UIWindowScene *any = nil;
    for (UIView *v in rl_find_views("SBRootFolderView")) {
        UIWindowScene *s = v.window.windowScene;
        if (!s) continue;
        if (!any) any = s;
        if (s.activationState == UISceneActivationStateForegroundActive) return s;
    }
    return any;
}
static long adOrientation(void) {
    long o = 1;
    @try { o = [(id)[UIApplication sharedApplication] activeInterfaceOrientation]; } @catch (NSException *e) {}
    return o >= 1 && o <= 4 ? o : 1;
}
static CGFloat adAngle(long o) { return o == 2 ? M_PI : o == 3 ? M_PI_2 : o == 4 ? -M_PI_2 : 0; }
// A window made here does not turn with the interface: its frame is always that of
// the upright display. A rectangle of the interface as such a frame (ClipLog's way):
static CGRect adFixed(CGRect r, CGSize screen, long o) {
    CGFloat dx = CGRectGetMidX(r) - screen.width / 2, dy = CGRectGetMidY(r) - screen.height / 2;
    CGFloat w = r.size.width, h = r.size.height, W = screen.width, H = screen.height, x = dx, y = dy, t;
    if (o == 2) { x = -dx; y = -dy; } else if (o == 3) { x = -dy; y = dx; } else if (o == 4) { x = dy; y = -dx; }
    if (o >= 3) { t = w; w = h; h = t; t = W; W = H; H = t; }
    return CGRectMake(W / 2 + x - w / 2, H / 2 + y - h / 2, w, h);
}
static CGRect adPlace(BOOL shown) {
    CGFloat W = MIN(adScreen.width, 480), H = round(adScreen.height * 0.6);
    return adFixed(CGRectMake((adScreen.width - W) / 2, adScreen.height - (shown ? H : 0), W, H), adScreen, adTurned);
}
static void adLayPanel(void) {
    CGFloat W = MIN(adScreen.width, 480), H = round(adScreen.height * 0.6);
    BOOL side = adTurned >= 3;
    adPanel.transform = CGAffineTransformIdentity;
    adPanel.bounds = CGRectMake(0, 0, W, H);
    adPanel.center = side ? CGPointMake(H / 2, W / 2) : CGPointMake(W / 2, H / 2);
    adPanel.transform = CGAffineTransformMakeRotation(adAngle(adTurned));
}
static void adClosePanel(void) {
    if (!adOpen) return;
    adOpen = NO;
    UIWindow *w = adWindow;
    [UIView animateWithDuration:0.25 animations:^{ w.frame = adPlace(NO); }
                     completion:^(BOOL done) { if (!adOpen) w.hidden = YES; }];
}
static void adShowPanel(void) {
    UIWindowScene *scene = adScene();
    if (!scene) { NSLog(@"AppDowngrade: no window scene for the panel"); return; }
    adScreen = scene.screen.bounds.size;
    adTurned = adOrientation();
    if (!adWindow) {
        adWindow = [[UIWindow alloc] initWithWindowScene:scene];
        adWindow.windowLevel = 1101;
        adWindow.backgroundColor = [UIColor clearColor];
        adWindow.clipsToBounds = YES;
        adWindow.layer.cornerRadius = 22;
        adPanel = [[ADPanel alloc] initWithFrame:CGRectMake(0, 0, MIN(adScreen.width, 480), round(adScreen.height * 0.6))];
        [adWindow addSubview:adPanel];
        rl_when_app_gone(adWindow, @selector(setHidden:), YES);
    }
    if (adWindow.windowScene != scene) adWindow.windowScene = scene;
    adWindow.frame = adPlace(NO);
    adLayPanel();
    adWindow.hidden = NO;
    adOpen = YES;
    UIWindow *w = adWindow;
    CGRect to = adPlace(YES);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.88 initialSpringVelocity:0
                        options:0 animations:^{ w.frame = to; } completion:nil];
}

@implementation ADPanel
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    CGFloat W = frame.size.width, H = frame.size.height;
    _pending = -1;
    UIVisualEffectView *back = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    back.frame = CGRectMake(0, 0, W, H);
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:back];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 76)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self addSubview:header];
    UISwipeGestureRecognizer *down = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(ad_close:)];
    down.direction = UISwipeGestureRecognizerDirectionDown;
    [header addGestureRecognizer:down];

    _title = [[UILabel alloc] initWithFrame:CGRectMake(18, 14, W - 70, 26)];
    _title.font = [UIFont boldSystemFontOfSize:19];
    _title.textColor = [UIColor labelColor];
    _title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:_title];

    _status = [[UILabel alloc] initWithFrame:CGRectMake(18, 42, W - 36, 22)];
    _status.font = [UIFont systemFontOfSize:13];
    _status.textColor = [UIColor secondaryLabelColor];
    _status.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:_status];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeClose];
    close.frame = CGRectMake(W - 46, 14, 30, 30);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close addTarget:self action:@selector(ad_close:) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:close];

    _table = [[UITableView alloc] initWithFrame:CGRectMake(0, 76, W, H - 76) style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.backgroundColor = [UIColor clearColor];
    _table.dataSource = self;
    _table.delegate = self;
    [self addSubview:_table];
    return self;
}
- (void)ad_close:(id)sender { adClosePanel(); }
- (void)ad_openForBundleId:(NSString *)bundleId name:(NSString *)name {
    self.bundleId = bundleId;
    self.trackId = nil;
    self.versions = nil;
    self.pending = -1;
    self.title.text = name.length ? name : bundleId;
    NSString *installed = nil;
    @try {
        Class proxy = NSClassFromString(@"LSApplicationProxy");
        installed = [[proxy applicationProxyForIdentifier:bundleId] shortVersionString];
    } @catch (NSException *e) {}
    self.status.text = installed.length
        ? [NSString stringWithFormat:@"当前版本 %@ · 正在获取版本列表…", installed]
        : @"正在获取版本列表…";
    [self.table reloadData];
    adShowPanel();
    NSString *country = rl_pref_string("AppDowngrade", "country");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *found = ad_lookup(bundleId, country);
        NSArray<NSDictionary *> *history = found ? ad_history(found[@"trackId"]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self.bundleId isEqualToString:bundleId]) return;   // another icon meanwhile
            if (!found) {
                self.status.text = @"App Store 里没找到这个应用（可能是已下架或非商店安装）";
            } else if (!history) {
                self.status.text = @"没获取到版本列表，检查网络后重试";
            } else {
                self.trackId = found[@"trackId"];
                self.versions = history;
                self.status.text = [NSString stringWithFormat:@"%@共 %lu 个版本 · 点选要降到的版本",
                    installed.length ? [NSString stringWithFormat:@"当前版本 %@ · ", installed] : @"",
                    (unsigned long)history.count];
            }
            [self.table reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.versions.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ad"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ad"];
    NSDictionary *item = self.versions[indexPath.row];
    NSString *version = [item[@"bundle_version"] description];
    cell.backgroundColor = [UIColor clearColor];
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    if (indexPath.row == self.pending) {
        cell.textLabel.text = [NSString stringWithFormat:@"再点一次，降级到 %@", version];
        cell.detailTextLabel.text = @"旧版本会覆盖安装当前版本";
    } else {
        cell.textLabel.text = version;
        NSString *date = [item[@"created_at"] description];
        cell.detailTextLabel.text = date.length >= 10 ? [date substringToIndex:10] : date;
    }
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = self.versions[indexPath.row];
    NSString *version = [item[@"bundle_version"] description];
    if (indexPath.row != self.pending) {
        self.pending = indexPath.row;
        [tableView reloadData];
        return;
    }
    self.pending = -1;
    NSString *versionId = [item[@"external_identifier"] description];
    BOOL ok = ad_submit(self.bundleId, self.trackId, versionId);
    self.status.text = ok
        ? [NSString stringWithFormat:@"已提交降级到 %@，看桌面图标进度", version]
        : @"提交失败，看 jinsb 日志";
    [tableView reloadData];
    if (ok) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                            dispatch_get_main_queue(), ^{ adClosePanel(); });
}
@end

// ---- swipe up on an icon ----

static const char adGestureKey;

@interface ADIconSwipe : NSObject
+ (instancetype)shared;
- (void)ad_swiped:(UISwipeGestureRecognizer *)gesture;
@end
@implementation ADIconSwipe
+ (instancetype)shared {
    static ADIconSwipe *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ one = [ADIconSwipe new]; });
    return one;
}
- (void)ad_swiped:(UISwipeGestureRecognizer *)gesture {
    @try {
        id icon = [(id)gesture.view icon];
        NSString *bundleId = nil;
        if ([icon respondsToSelector:@selector(applicationBundleID)])
            bundleId = [icon applicationBundleID];
        if (!bundleId.length && [icon respondsToSelector:@selector(application)])
            bundleId = [[icon application] bundleIdentifier];
        if (!bundleId.length && [icon respondsToSelector:@selector(leafIdentifier)])
            bundleId = [icon leafIdentifier];
        if (!bundleId.length || [bundleId hasPrefix:@"com.apple.folder"]) {
            NSLog(@"AppDowngrade: swipe up, but no app bundle id (icon %@)", icon);
            return;   // folder, widget, ...
        }
        NSString *name = [icon respondsToSelector:@selector(displayName)] ? [icon displayName] : nil;
        NSLog(@"AppDowngrade: swipe up on %@ (%@)", name ?: @"?", bundleId);
        if (!adPanel) adShowPanel();     // makes the window and panel
        [adPanel ad_openForBundleId:bundleId name:name];
    } @catch (NSException *e) {
        NSLog(@"AppDowngrade: swipe failed: %@", e);
    }
}
@end

static BOOL adSwipeEnabled(void) {
    id value = rl_pref("AppDowngrade", "swipe");
    return value ? rl_pref_bool("AppDowngrade", "swipe") : YES;
}

@interface SBIconView : UIView
@end

static void adAttach(UIView *view) {
    @try {
        if (!view.window) return;
        UISwipeGestureRecognizer *swipe = objc_getAssociatedObject(view, &adGestureKey);
        if (swipe) { swipe.enabled = adSwipeEnabled(); return; }
        swipe = [[UISwipeGestureRecognizer alloc]
            initWithTarget:[ADIconSwipe shared] action:@selector(ad_swiped:)];
        swipe.direction = UISwipeGestureRecognizerDirectionUp;
        swipe.enabled = adSwipeEnabled();
        [view addGestureRecognizer:swipe];
        objc_setAssociatedObject(view, &adGestureKey, swipe, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        rl_when_app_gone(swipe, @selector(setEnabled:), NO);
    } @catch (NSException *e) {
        NSLog(@"AppDowngrade: adding swipe failed: %@", e);
    }
}
// Icons already on screen when the tweak starts never pass didMoveToWindow
// again, so they are found by scanning; the scan repeats while jinsb lives to
// catch icon views SpringBoard makes later (new pages, folders, the dock).
static void adScanIcons(void) {
    NSArray<UIView *> *views = rl_find_views("SBIconView");
    for (UIView *view in views) adAttach(view);
    NSLog(@"AppDowngrade: swipe attached to %lu icon views", (unsigned long)views.count);
}

%hook SBIconView
- (void)didMoveToWindow {
    %orig;
    adAttach(self);
}
%end

%ctor {
    NSLog(@"AppDowngrade: ready. Swipe up on an app icon to pick a version to downgrade to.");
    adScanIcons();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ adScanIcons(); });
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                              5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ adScanIcons(); });
    dispatch_resume(timer);
    rl_pref_changed("AppDowngrade", ^{
        adScanIcons();
        if (!adSwipeEnabled()) adClosePanel();
    });
}

// AppDowngrade - downgrade an App Store app to an older version, built into jinsb.
//
// The same way the AppData panel in the iosdump build of jinsb does it:
//   1. iTunes lookup by bundle identifier -> trackId;
//   2. the version history at iosdump.apdoilaan.work/history/<trackId> gives the
//      external_identifier (Build ID) of the version asked for;
//   3. AppStoreDaemon is asked for a price=0 redownload whose buyParameters carry
//      appExtVrsId=<Build ID>, so the system installs that older version.
//
// There is no version list: the bundle identifier and the version are typed in the
// Tweaks tab, and turning the "Start downgrade" switch on runs it once. It does not
// run again on the next injection, only when the switch goes off -> on. The Apple ID
// signed in to the App Store must be the one that bought (or got) the app; there is
// no purchaser check here.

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

static NSString *ad_versionId(NSNumber *trackId, NSString *version) {
    // A plain number is taken as the Build ID itself.
    if (version.length >= 5 && [version rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound)
        return version;
    NSDictionary *json = ad_fetchJSON([NSString stringWithFormat:@"https://iosdump.apdoilaan.work/history/%@", trackId]);
    NSArray *list = [json[@"data"] isKindOfClass:NSArray.class] ? json[@"data"] : nil;
    if (!list.count) { NSLog(@"AppDowngrade: no version history for trackId=%@", trackId); return nil; }
    for (NSDictionary *item in list) {
        if ([[item[@"bundle_version"] description] isEqualToString:version]) {
            NSLog(@"AppDowngrade: version %@ -> Build ID %@ (%@)", version, item[@"external_identifier"], item[@"created_at"] ?: @"");
            return [item[@"external_identifier"] description];
        }
    }
    NSMutableArray<NSString *> *recent = [NSMutableArray array];
    for (NSDictionary *item in [list subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, list.count))])
        [recent addObject:[item[@"bundle_version"] description]];
    NSLog(@"AppDowngrade: version %@ not in history. Recent versions: %@", version, [recent componentsJoinedByString:@", "]);
    return nil;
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

static void ad_run(void) {
    NSString *bundleId = [rl_pref_string("AppDowngrade", "bundleId") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *version = [rl_pref_string("AppDowngrade", "version") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!bundleId.length || !version.length) {
        NSLog(@"AppDowngrade: fill in Bundle ID and target version first");
        return;
    }
    NSDictionary *found = ad_lookup(bundleId, rl_pref_string("AppDowngrade", "country"));
    if (!found) { NSLog(@"AppDowngrade: app not found in App Store for %@", bundleId); return; }
    NSString *versionId = ad_versionId(found[@"trackId"], version);
    if (versionId) ad_submit(bundleId, found[@"trackId"], versionId);
}

%ctor {
    static BOOL wasOn;
    wasOn = rl_pref_bool("AppDowngrade", "start");   // already on at injection: do not run again
    NSLog(@"AppDowngrade: ready. Fill in Bundle ID + version in the Tweaks tab, then turn on the start switch.");
    rl_pref_changed("AppDowngrade", ^{
        BOOL on = rl_pref_bool("AppDowngrade", "start");
        if (on && !wasOn) ad_run();
        wasOn = on;
    });
}

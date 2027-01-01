// FluidityAnim - app open/close animation speed, built into jinsb. Default 0.7,
// the same effect as Fluidity set to 0.70: each animation group's response in
// SpringBoard's SBAppSwitcherDomain animationSettings is divided by the speed.
//
// Built in rather than a source script because the values are written into
// SpringBoard's own settings object: swiping jinsb away does not restore them,
// so the speed stays until a respring (or this tweak is turned off here and
// jinsb injects again). Original responses are captured first and every apply
// recomputes from them, so changing the sliders never compounds. Only the
// animation speed, not Fluidity's wallpaper zoom.

@interface NSObject (FluidityAnimSettings)
+ (id)rootSettings;   // SBAppSwitcherDomain
@end

static NSArray<NSString *> *faOpenKeys(void) {
    return @[
        @"homeGestureCenterRowZoomUpSettings",
        @"homeGestureEdgeRowZoomUpSettings",
        @"zoomUpSettings",
        @"genieFullScreenCenterRowZoomUpSettings",
        @"genieFullScreenEdgeRowZoomUpSettings",
        @"genieWindowedZoomUpSettings",
        @"centerZoomSettings",
        @"launchAppFromSwitcherSettings",
        @"iconFadeInSettings",
    ];
}
static NSArray<NSString *> *faCloseKeys(void) {
    return @[
        @"homeGestureBottomRowZoomDownLayoutSettings",
        @"homeGestureBottomRowZoomDownPositionSettings",
        @"homeGestureBottomRowZoomDownScaleSettings",
        @"homeGestureTopRowZoomDownLayoutSettings",
        @"homeGestureTopRowZoomDownPositionSettings",
        @"homeGestureTopRowZoomDownScaleSettings",
        @"homeGestureSmallWidgetZoomDownLayoutSettings",
        @"homeGestureSmallWidgetZoomDownPositionSettings",
        @"homeGestureSmallWidgetZoomDownScaleSettings",
        @"homeGestureMediumWidgetZoomDownLayoutSettings",
        @"homeGestureMediumWidgetZoomDownPositionSettings",
        @"homeGestureMediumWidgetZoomDownScaleSettings",
        @"homeGestureLargeWidgetZoomDownLayoutSettings",
        @"homeGestureLargeWidgetZoomDownPositionSettings",
        @"homeGestureLargeWidgetZoomDownScaleSettings",
        @"iconZoomDownSettings",
        @"switcherToHomeSettings",
        @"switcherZoomDownIconFadeOutSettings",
    ];
}
static NSArray<NSString *> *faHomeKeys(void) {
    return @[
        @"homeScreenScaleSettings",
        @"homeScreenOpacitySettings",
        @"wallpaperScaleSettings",
        @"floatingDockIconFadeSettings",
    ];
}

static NSMutableDictionary<NSString *, NSNumber *> *faOriginals;

// The captured stock responses are kept in jinsb's Library: after a respring
// SpringBoard's settings are stock again, but without this file the next
// injection would capture the already-divided values as "originals" and the
// animation would get slower every time (0.7, then 0.49, ...).
static NSString *faOriginalsPath(void) {
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
    return [library stringByAppendingPathComponent:@"FluidityAnimOriginals.plist"];
}
static void faLoadOriginals(void) {
    if (faOriginals) return;
    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:faOriginalsPath()];
    faOriginals = stored ? [stored mutableCopy] : [NSMutableDictionary dictionary];
    if (stored) NSLog(@"FluidityAnim: %lu stock responses remembered", (unsigned long)stored.count);
}
static void faSaveOriginals(void) {
    [faOriginals writeToFile:faOriginalsPath() atomically:YES];
}

static double faClamp(double speed) {
    if (!(speed > 0)) return 1;
    return MIN(3.0, MAX(0.15, speed));   // Fluidity's range
}
static double faSpeed(const char *key) {
    id value = rl_pref("FluidityAnim", key);
    return faClamp(value ? rl_pref_double("FluidityAnim", key) : 0.7);
}
static BOOL faOn(const char *key, BOOL fallback) {
    return rl_pref("FluidityAnim", key) ? rl_pref_bool("FluidityAnim", key) : fallback;
}

static id faSettings(void) {
    @try {
        Class domain = NSClassFromString(@"SBAppSwitcherDomain");
        id root = [domain rootSettings];
        return [root valueForKey:@"animationSettings"];
    } @catch (NSException *e) {
        NSLog(@"FluidityAnim: cannot get animationSettings: %@", e);
        return nil;
    }
}

// restore: write the captured originals back instead of dividing by speed.
static void faApplyGroup(id settings, NSArray<NSString *> *keys, double speed, BOOL restore,
                         NSUInteger *applied, NSUInteger *skipped) {
    for (NSString *key in keys) {
        @try {
            NSString *path = [key stringByAppendingString:@".response"];
            if (!faOriginals[key]) {
                double current = [[settings valueForKeyPath:path] doubleValue];
                if (!(current > 0)) { (*skipped)++; continue; }
                faOriginals[key] = @(current);
                faSaveOriginals();
            }
            double value = restore ? faOriginals[key].doubleValue
                                   : faOriginals[key].doubleValue / speed;
            [settings setValue:@(value) forKeyPath:path];
            (*applied)++;
        } @catch (NSException *e) {
            (*skipped)++;
            NSLog(@"FluidityAnim: skip %@: %@", key, e);
        }
    }
}

static void faApply(void) {
    id settings = faSettings();
    if (!settings) return;
    faLoadOriginals();
    NSUInteger applied = 0, skipped = 0;
    if (!faOn("enabled", YES)) {
        faApplyGroup(settings, faOpenKeys(), 1, YES, &applied, &skipped);
        faApplyGroup(settings, faCloseKeys(), 1, YES, &applied, &skipped);
        faApplyGroup(settings, faHomeKeys(), 1, YES, &applied, &skipped);
        NSLog(@"FluidityAnim: off, restored %lu animation settings", (unsigned long)applied);
        return;
    }
    double open = faSpeed("openSpeed"), close = faSpeed("closeSpeed");
    BOOL sync = faOn("syncHome", YES);
    faApplyGroup(settings, faOpenKeys(), open, NO, &applied, &skipped);
    faApplyGroup(settings, faCloseKeys(), close, NO, &applied, &skipped);
    faApplyGroup(settings, faHomeKeys(), (open + close) / 2, !sync, &applied, &skipped);
    NSLog(@"FluidityAnim: open=%.2f close=%.2f syncHome=%d applied=%lu skipped=%lu",
          open, close, sync, (unsigned long)applied, (unsigned long)skipped);
}

%ctor {
    faApply();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ faApply(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ faApply(); });
    // While jinsb lives, keep the values in place in case SpringBoard resets
    // its settings object; after jinsb is swiped away they simply stay.
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC),
                              10 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ faApply(); });
    dispatch_resume(timer);
    rl_pref_changed("FluidityAnim", ^{ faApply(); });
    NSLog(@"FluidityAnim: ready (built in; survives swiping jinsb away, until a respring).");
}

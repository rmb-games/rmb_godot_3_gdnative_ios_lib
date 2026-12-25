#import "RMBEvents.h"
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <CoreSpotlight/CoreSpotlight.h>
#import <objc/runtime.h>

// Godot 3.6.3 exposes these two registries without a public SDK header.
@protocol RMBRegistry
+ (void)addService:(id)service;
@end

@interface RMBEvents () <UNUserNotificationCenterDelegate>
@end

@implementation RMBEvents
static RMBEvents *events;
static NSMutableSet<NSString *> *ready;
static NSMutableArray<NSNotification *> *pending;
static NSNotification *registration;
static NSURL *pendingURL;
static BOOL handlesURLs;
static BOOL handlesMessaging;

static void post(NSString *name, id value) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:value];
}

+ (void)openURL:(NSURL *)url {
    if (!handlesURLs || !url.absoluteString.length) return;
    if ([ready containsObject:@"GodotAppleEvent"]) post(@"RMBOpenURL", url);
    else pendingURL = url;
}

+ (void)apnsToken:(NSData *)token {
    registration = [NSNotification notificationWithName:@"RMBAPNSToken" object:token];
    [NSNotificationCenter.defaultCenter postNotification:registration];
}

+ (void)apnsError:(NSError *)error {
    registration = [NSNotification notificationWithName:@"RMBAPNSError" object:error];
    [NSNotificationCenter.defaultCenter postNotification:registration];
}

+ (void)message:(NSString *)name value:(NSDictionary *)message {
    if (!handlesMessaging) return;
    if ([ready containsObject:@"FirebaseCloudMessaging"]) {
        post(name, message);
    } else {
        if (pending.count >= 64) [pending removeObjectAtIndex:0];
        [pending addObject:[NSNotification notificationWithName:name object:message]];
    }
}

+ (void)received:(NSDictionary *)message { [self message:@"RMBRemoteNotification" value:message]; }
+ (void)tapped:(NSDictionary *)message { [self message:@"RMBNotificationTapped" value:message]; }
+ (void)messagingToken:(NSString *)token { post(@"RMBFCMToken", token); }
+ (void)logLine:(NSString *)line { post(@"RMBGodotLog", line); }

- (void)started:(NSNotification *)note {
    NSString *name = note.object;
    [ready addObject:name];
    if ([name isEqualToString:@"GodotAppleEvent"] && pendingURL) {
        NSURL *url = pendingURL;
        pendingURL = nil;
        post(@"RMBOpenURL", url);
    }
    BOOL cloud = [name isEqualToString:@"FirebaseCloudMessaging"];
    if (registration && (cloud || [name isEqualToString:@"APN"])) {
        NSString *channel = [registration.name stringByAppendingFormat:@".%@", name];
        post(channel, registration.object);
    }
    if (cloud) {
        NSArray *messages = [pending copy];
        [pending removeAllObjects];
        for (NSNotification *message in messages) [NSNotificationCenter.defaultCenter postNotification:message];
    }
}

- (void)closed:(NSNotification *)note { [ready removeObject:note.object]; }

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary *)options {
    [RMBEvents openURL:url];
    // Godot stops walking its service list after the first YES. Preserve other URL handlers.
    return NO;
}

- (BOOL)handleActivity:(NSUserActivity *)activity {
    NSURL *url = activity.webpageURL;
    if ([activity.activityType isEqualToString:CSSearchableItemActionType]) {
        NSString *identifier = activity.userInfo[CSSearchableItemActivityIdentifier];
        if (identifier.length) url = [NSURL URLWithString:identifier];
    }
    if (!url) return NO;
    [RMBEvents openURL:url];
    return YES;
}

- (BOOL)application:(UIApplication *)app continueUserActivity:(NSUserActivity *)activity
        restorationHandler:(void (^)(NSArray<id<UIUserActivityRestoring>> *))handler {
    return handlesURLs && [self handleActivity:activity];
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
        options:(UISceneConnectionOptions *)options {
    for (UIOpenURLContext *context in options.URLContexts) [RMBEvents openURL:context.URL];
    for (NSUserActivity *activity in options.userActivities) [self handleActivity:activity];
    if (options.notificationResponse) {
        [RMBEvents tapped:options.notificationResponse.notification.request.content.userInfo];
    }
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    for (UIOpenURLContext *context in contexts) [RMBEvents openURL:context.URL];
}

- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)activity {
    [events handleActivity:activity];
}

// These selectors are added only when the stock template does not implement them.
- (void)application:(UIApplication *)app didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)token {
    [RMBEvents apnsToken:token];
}
- (void)application:(UIApplication *)app didFailToRegisterForRemoteNotificationsWithError:(NSError *)error {
    [RMBEvents apnsError:error];
}
- (void)application:(UIApplication *)app didReceiveRemoteNotification:(NSDictionary *)info
        fetchCompletionHandler:(void (^)(UIBackgroundFetchResult))completion {
    [RMBEvents received:info];
    completion(UIBackgroundFetchResultNoData);
}

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    if (handlesMessaging && !center.delegate) center.delegate = self;
    return YES;
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
        willPresentNotification:(UNNotification *)notification
        withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completion {
    NSDictionary *info = notification.request.content.userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{ [RMBEvents received:info]; });
    completion(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound |
               UNNotificationPresentationOptionBadge);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
        didReceiveNotificationResponse:(UNNotificationResponse *)response
        withCompletionHandler:(void (^)(void))completion {
    NSDictionary *info = response.notification.request.content.userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{ [RMBEvents tapped:info]; completion(); });
}

static void installIfMissing(Class target, SEL selector) {
    if (!target || class_getInstanceMethod(target, selector)) return;
    Method method = class_getInstanceMethod(RMBEvents.class, selector);
    class_addMethod(target, selector, method_getImplementation(method), method_getTypeEncoding(method));
}

// Only the app target compiles this file. Objective-C +load has initialized both registries.
__attribute__((constructor)) static void installEvents(void) {
    @autoreleasepool {
        events = [RMBEvents new];
        handlesURLs = NSClassFromString(@"RMB_apple_event") != Nil;
        handlesMessaging = NSClassFromString(@"RMB_firebase_cloud_message") != Nil;
        BOOL handlesAPNs = handlesMessaging || NSClassFromString(@"RMB_apn") != Nil;
        ready = [NSMutableSet set];
        pending = [NSMutableArray array];
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:events selector:@selector(started:) name:@"RMBServiceReady" object:nil];
        [nc addObserver:events selector:@selector(closed:) name:@"RMBServiceClosed" object:nil];
        Class<RMBRegistry> app = (Class<RMBRegistry>)NSClassFromString(@"GodotApplicalitionDelegate");
        Class<RMBRegistry> scene = (Class<RMBRegistry>)NSClassFromString(@"SceneDelegate");
        if ([(Class)app respondsToSelector:@selector(addService:)]) {
            [app addService:events];
            if (handlesAPNs) {
                installIfMissing(app, @selector(application:didRegisterForRemoteNotificationsWithDeviceToken:));
                installIfMissing(app, @selector(application:didFailToRegisterForRemoteNotificationsWithError:));
            }
            if (handlesMessaging) {
                installIfMissing(app, @selector(application:didReceiveRemoteNotification:fetchCompletionHandler:));
            }
        }
        if ([(Class)scene respondsToSelector:@selector(addService:)]) {
            [scene addService:events];
            if (handlesURLs) {
                installIfMissing(scene, @selector(scene:openURLContexts:));
                installIfMissing(scene, @selector(scene:continueUserActivity:));
            }
        }
    }
}
@end

// TweakBoxTaskSupport.m — 长任务后台保活与完成通知实现。
#import "TweakBoxTaskSupport.h"
#import <UserNotifications/UserNotifications.h>

static NSString *const TweakBoxBackgroundRunKey = @"TweakBoxBackgroundRun";
static NSString *const TweakBoxTaskNotificationsKey = @"TweakBoxTaskNotifications";

static BOOL TweakBoxDefaultOn(NSString *key) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value boolValue] : YES;
}
static BOOL TweakBoxBackgroundRunEnabled(void) {
    return TweakBoxDefaultOn(TweakBoxBackgroundRunKey);
}
static BOOL TweakBoxTaskNotificationsEnabled(void) {
    return TweakBoxDefaultOn(TweakBoxTaskNotificationsKey);
}

void TweakBoxRequestNotificationAuthorization(void) {
    [UNUserNotificationCenter.currentNotificationCenter
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError *error){
                      }];
}

UIColor *TweakBoxAccentColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                   ? [UIColor colorWithRed:0.37 green:0.72 blue:0.64 alpha:1]
                   : [UIColor colorWithRed:0.09 green:0.36 blue:0.30 alpha:1];
    }];
}

@interface TweakBoxTaskToken : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) UIBackgroundTaskIdentifier task;
@property (nonatomic) BOOL ended;
@end
@implementation TweakBoxTaskToken
@end

static NSInteger TweakBoxActiveTaskCount = 0;
BOOL TweakBoxTaskIsActive(void) {
    @synchronized(TweakBoxTaskToken.class) {
        return TweakBoxActiveTaskCount > 0;
    }
}

id TweakBoxTaskBegin(NSString *name) {
    @synchronized(TweakBoxTaskToken.class) {
        TweakBoxActiveTaskCount++;
    }
    TweakBoxTaskToken *token = [TweakBoxTaskToken new];
    token.name = name;
    token.task = UIBackgroundTaskInvalid;
    if (TweakBoxTaskNotificationsEnabled())
        TweakBoxRequestNotificationAuthorization();
    if (!TweakBoxBackgroundRunEnabled())
        return token;
    __weak TweakBoxTaskToken *weak = token;
    token.task = [UIApplication.sharedApplication
        beginBackgroundTaskWithName:name
                  expirationHandler:^{
                      TweakBoxTaskToken *strong = weak;
                      if (strong && strong.task != UIBackgroundTaskInvalid) {
                          [UIApplication.sharedApplication endBackgroundTask:strong.task];
                          strong.task = UIBackgroundTaskInvalid;
                      }
                  }];
    return token;
}

void TweakBoxTaskEnd(id tokenObject, BOOL success, NSString *message) {
    TweakBoxTaskToken *token = tokenObject;
    if (!token || token.ended)
        return;
    token.ended = YES;
    @synchronized(TweakBoxTaskToken.class) {
        if (TweakBoxActiveTaskCount > 0)
            TweakBoxActiveTaskCount--;
    }
    if (token.task != UIBackgroundTaskInvalid) {
        [UIApplication.sharedApplication endBackgroundTask:token.task];
        token.task = UIBackgroundTaskInvalid;
    }
    // 前台已有界面提示，不重复弹通知。
    if (!TweakBoxTaskNotificationsEnabled() ||
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive)
        return;
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = token.name;
    content.body =
        message.length ? message : (success ? NSLocalizedString(@"已完成", nil) : NSLocalizedString(@"失败", nil));
    content.sound = UNNotificationSound.defaultSound;
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString
                                                                          content:content
                                                                          trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:nil];
}

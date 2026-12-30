#import "DylixTaskSupport.h"
#import <UserNotifications/UserNotifications.h>

NSString *const DylixBackgroundRunKey = @"DylixBackgroundRun";
NSString *const DylixTaskNotificationsKey = @"DylixTaskNotifications";

static BOOL DylixDefaultOn(NSString *key) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value boolValue] : YES;
}
BOOL DylixBackgroundRunEnabled(void) {
    return DylixDefaultOn(DylixBackgroundRunKey);
}
BOOL DylixTaskNotificationsEnabled(void) {
    return DylixDefaultOn(DylixTaskNotificationsKey);
}

void DylixRequestNotificationAuthorization(void) {
    [UNUserNotificationCenter.currentNotificationCenter
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError *error){
                      }];
}

UIColor *DylixAccentColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                   ? [UIColor colorWithRed:0.37 green:0.72 blue:0.64 alpha:1]
                   : [UIColor colorWithRed:0.09 green:0.36 blue:0.30 alpha:1];
    }];
}

@interface DylixTaskToken : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) UIBackgroundTaskIdentifier task;
@property (nonatomic) BOOL ended;
@end
@implementation DylixTaskToken
@end

static NSInteger DylixActiveTaskCount = 0;
BOOL DylixTaskIsActive(void) {
    @synchronized(DylixTaskToken.class) {
        return DylixActiveTaskCount > 0;
    }
}

id DylixTaskBegin(NSString *name) {
    @synchronized(DylixTaskToken.class) {
        DylixActiveTaskCount++;
    }
    DylixTaskToken *token = [DylixTaskToken new];
    token.name = name;
    token.task = UIBackgroundTaskInvalid;
    if (DylixTaskNotificationsEnabled())
        DylixRequestNotificationAuthorization();
    if (!DylixBackgroundRunEnabled())
        return token;
    __weak DylixTaskToken *weak = token;
    token.task = [UIApplication.sharedApplication
        beginBackgroundTaskWithName:name
                  expirationHandler:^{
                      DylixTaskToken *strong = weak;
                      if (strong && strong.task != UIBackgroundTaskInvalid) {
                          [UIApplication.sharedApplication endBackgroundTask:strong.task];
                          strong.task = UIBackgroundTaskInvalid;
                      }
                  }];
    return token;
}

void DylixTaskEnd(id tokenObject, BOOL success, NSString *message) {
    DylixTaskToken *token = tokenObject;
    if (!token || token.ended)
        return;
    token.ended = YES;
    @synchronized(DylixTaskToken.class) {
        if (DylixActiveTaskCount > 0)
            DylixActiveTaskCount--;
    }
    if (token.task != UIBackgroundTaskInvalid) {
        [UIApplication.sharedApplication endBackgroundTask:token.task];
        token.task = UIBackgroundTaskInvalid;
    }
    // 前台已有界面提示，不重复弹通知。
    if (!DylixTaskNotificationsEnabled() ||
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

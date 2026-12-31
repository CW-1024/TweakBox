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
                   ? [UIColor colorWithRed:0.92 green:0.92 blue:0.90 alpha:1]
                   : [UIColor colorWithRed:0.20 green:0.20 blue:0.20 alpha:1];
    }];
}

UIColor *TweakBoxOnAccentColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                   ? [UIColor colorWithRed:0.16 green:0.16 blue:0.16 alpha:1]
                   : UIColor.whiteColor;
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

// UIApplication 后台任务接口须在主线程调用；头文件导出等在后台队列收尾。
static void TweakBoxRunOnMain(void (^block)(void)) {
    if (NSThread.isMainThread)
        block();
    else
        dispatch_sync(dispatch_get_main_queue(), block);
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
    TweakBoxRunOnMain(^{
        token.task = [UIApplication.sharedApplication
            beginBackgroundTaskWithName:name
                      expirationHandler:^{
                          // 系统保活到期：释放令牌，任务会被挂起，回前台后继续收尾。
                          TweakBoxTaskToken *strong = weak;
                          if (strong && strong.task != UIBackgroundTaskInvalid) {
                              [UIApplication.sharedApplication endBackgroundTask:strong.task];
                              strong.task = UIBackgroundTaskInvalid;
                          }
                      }];
    });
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
    __block BOOL foreground = NO;
    TweakBoxRunOnMain(^{
        if (token.task != UIBackgroundTaskInvalid) {
            [UIApplication.sharedApplication endBackgroundTask:token.task];
            token.task = UIBackgroundTaskInvalid;
        }
        foreground = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    });
    // 前台已有界面提示，不重复弹通知。
    if (!TweakBoxTaskNotificationsEnabled() || foreground)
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

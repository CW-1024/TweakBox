// TweakBoxTaskSupport.m — 长任务后台保活与完成通知实现。
#import "TweakBoxTaskSupport.h"
#import <UserNotifications/UserNotifications.h>
#import <BackgroundTasks/BackgroundTasks.h>
#import "TweakBox-Swift.h"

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
/// iOS 26 持续处理任务标识（通配符下每任务一个），结束时清理映射。
@property (nonatomic, copy, nullable) NSString *continuedIdentifier;
@property (nonatomic, copy) NSString *liveActivityID;
@end
@implementation TweakBoxTaskToken
@end

static NSInteger TweakBoxActiveTaskCount = 0;
BOOL TweakBoxTaskIsActive(void) {
    @synchronized(TweakBoxTaskToken.class) {
        return TweakBoxActiveTaskCount > 0;
    }
}

static NSString *const TweakBoxProcessingIdentifier = @"com.tweakbox.app.processing";
static NSString *const TweakBoxContinuedPrefix = @"com.tweakbox.app.continued.";
/// 持续处理任务标识 → 令牌（弱引用），系统回调时找回对应长任务。
static NSMapTable<NSString *, TweakBoxTaskToken *> *TweakBoxContinuedTokens(void) {
    static NSMapTable *tokens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tokens = [NSMapTable strongToWeakObjectsMapTable];
    });
    return tokens;
}

/// 等长任务全部结束（或系统到期）再向系统报告完成：
/// 后台窗口期间进程不被挂起，正在跑的编译/解压继续推进。
static void TweakBoxWaitForActiveTasks(BGTask *task) {
    __block BOOL expired = NO;
    task.expirationHandler = ^{
        expired = YES;
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        while (!expired && TweakBoxTaskIsActive())
            [NSThread sleepForTimeInterval:1.0];
        [task setTaskCompletedWithSuccess:!expired];
    });
}

void TweakBoxRegisterBackgroundTasks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [BGTaskScheduler.sharedScheduler
            registerForTaskWithIdentifier:TweakBoxProcessingIdentifier
                               usingQueue:nil
                            launchHandler:^(__kindof BGTask *task) {
                                TweakBoxWaitForActiveTasks(task);
                            }];
    });
}

/// 长任务开始时提交后台请求：BGProcessingTask 让系统在
/// 切后台后授予处理窗口；iOS 26 另提交持续处理任务，
/// 系统以 Live Activity 显示并保活到完成（进度心跳上报，
/// 不报进度会被系统到期回收）。
static void TweakBoxSubmitBackgroundRequests(TweakBoxTaskToken *token) {
    BGProcessingTaskRequest *processing =
        [[BGProcessingTaskRequest alloc] initWithIdentifier:TweakBoxProcessingIdentifier];
    processing.earliestBeginDate = [NSDate date];
    processing.requiresNetworkConnectivity = NO;
    processing.requiresExternalPower = NO;
    [BGTaskScheduler.sharedScheduler submitTaskRequest:processing error:nil];
    if (@available(iOS 26.0, *)) {
        NSString *identifier =
            [TweakBoxContinuedPrefix stringByAppendingString:NSUUID.UUID.UUIDString];
        token.continuedIdentifier = identifier;
        @synchronized(TweakBoxTaskToken.class) {
            [TweakBoxContinuedTokens() setObject:token forKey:identifier];
        }
        [BGTaskScheduler.sharedScheduler
            registerForTaskWithIdentifier:identifier
                               usingQueue:nil
                            launchHandler:^(__kindof BGTask *task) {
                                BGContinuedProcessingTask *continued =
                                    (BGContinuedProcessingTask *)task;
                                __block BOOL expired = NO;
                                continued.expirationHandler = ^{
                                    expired = YES;
                                };
                                dispatch_async(
                                    dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                                        continued.progress.totalUnitCount = 100;
                                        int64_t done = 0;
                                        while (!expired) {
                                            TweakBoxTaskToken *owner;
                                            @synchronized(TweakBoxTaskToken.class) {
                                                owner = [TweakBoxContinuedTokens()
                                                    objectForKey:identifier];
                                            }
                                            if (!owner || owner.ended)
                                                break;
                                            if (done < 99)
                                                continued.progress.completedUnitCount = ++done;
                                            [NSThread sleepForTimeInterval:2.0];
                                        }
                                        if (!expired)
                                            continued.progress.completedUnitCount = 100;
                                        [continued setTaskCompletedWithSuccess:!expired];
                                    });
                            }];
        BGContinuedProcessingTaskRequest *request =
            [[BGContinuedProcessingTaskRequest alloc] initWithIdentifier:identifier
                                                                  title:token.name
                                                               subtitle:NSLocalizedString(@"正在处理…", nil)];
        request.strategy = BGContinuedProcessingTaskRequestSubmissionStrategyQueue;
        [BGTaskScheduler.sharedScheduler submitTaskRequest:request error:nil];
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
    token.liveActivityID = [TweakBoxLiveActivityCenter startWithName:name];
    token.task = UIBackgroundTaskInvalid;
    if (TweakBoxTaskNotificationsEnabled())
        TweakBoxRequestNotificationAuthorization();
    if (!TweakBoxBackgroundRunEnabled())
        return token;
    TweakBoxSubmitBackgroundRequests(token);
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
    if (token.continuedIdentifier) {
        @synchronized(TweakBoxTaskToken.class) {
            [TweakBoxContinuedTokens() removeObjectForKey:token.continuedIdentifier];
        }
    }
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
    [TweakBoxLiveActivityCenter endWithId:token.liveActivityID ?: @""
                                  success:success
                                  message:message.length ? message
                                      : (success ? NSLocalizedString(@"已完成", nil)
                                                 : NSLocalizedString(@"失败", nil))];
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

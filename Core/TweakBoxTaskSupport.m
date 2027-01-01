// TweakBoxTaskSupport.m — 长任务后台保活与完成通知实现。
#import "TweakBoxTaskSupport.h"
#import <UserNotifications/UserNotifications.h>
#import <BackgroundTasks/BackgroundTasks.h>
#import <AVFoundation/AVFoundation.h>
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


// 静音混音保活：长任务期间循环播放内存生成的无声 WAV，
// AVAudioSession playback + mixWithOthers，切后台进程不被
// 挂起且不打断音乐/视频/通话。iOS 18 上这是长任务保活
// 的关键（BGContinuedProcessingTask 要 iOS 26）。
static AVAudioPlayer *TweakBoxSilentPlayer;
static id TweakBoxInterruptionObserver;

static NSData *TweakBoxSilentWAV(void) {
    // 1 秒 8kHz 16bit 单声道全零采样，内存生成不落盘。
    const uint32_t sampleRate = 8000, samples = 8000;
    NSMutableData *data = [NSMutableData dataWithLength:44 + samples * 2];
    uint8_t *bytes = data.mutableBytes;
    memcpy(bytes, "RIFF", 4);
    uint32_t riffSize = 36 + samples * 2;
    memcpy(bytes + 4, &riffSize, 4);
    memcpy(bytes + 8, "WAVEfmt ", 8);
    uint32_t fmtSize = 16, byteRate = sampleRate * 2;
    uint16_t format = 1, channels = 1, blockAlign = 2, bits = 16;
    memcpy(bytes + 16, &fmtSize, 4);
    memcpy(bytes + 20, &format, 2);
    memcpy(bytes + 22, &channels, 2);
    memcpy(bytes + 24, &sampleRate, 4);
    memcpy(bytes + 28, &byteRate, 4);
    memcpy(bytes + 32, &blockAlign, 2);
    memcpy(bytes + 34, &bits, 2);
    memcpy(bytes + 36, "data", 4);
    uint32_t dataSize = samples * 2;
    memcpy(bytes + 40, &dataSize, 4);
    return data;
}

static void TweakBoxSilentKeepAliveStart(void) {
    @synchronized(TweakBoxTaskToken.class) {
        if (TweakBoxSilentPlayer)
            return;
        AVAudioSession *session = AVAudioSession.sharedInstance;
        [session setCategory:AVAudioSessionCategoryPlayback
                 withOptions:AVAudioSessionCategoryOptionMixWithOthers
                       error:nil];
        [session setActive:YES error:nil];
        TweakBoxSilentPlayer =
            [[AVAudioPlayer alloc] initWithData:TweakBoxSilentWAV() error:nil];
        TweakBoxSilentPlayer.numberOfLoops = -1;
        TweakBoxSilentPlayer.volume = 0;
        [TweakBoxSilentPlayer play];
        // 来电等中断结束后恢复保活播放。
        TweakBoxInterruptionObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:AVAudioSessionInterruptionNotification
                        object:session
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
                        NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
                        if (type.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded &&
                            TweakBoxTaskIsActive()) {
                            [AVAudioSession.sharedInstance setActive:YES error:nil];
                            [TweakBoxSilentPlayer play];
                        }
                    }];
    }
}

static void TweakBoxSilentKeepAliveStop(void) {
    @synchronized(TweakBoxTaskToken.class) {
        if (!TweakBoxSilentPlayer || TweakBoxTaskIsActive())
            return;
        [TweakBoxSilentPlayer stop];
        TweakBoxSilentPlayer = nil;
        if (TweakBoxInterruptionObserver) {
            [NSNotificationCenter.defaultCenter
                removeObserver:TweakBoxInterruptionObserver];
            TweakBoxInterruptionObserver = nil;
        }
        // 前台可能正在用 App 内播放器听歌，不释放会话打断它；
        // 后台任务结束才释放并通知其他 App 恢复。
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive)
            [AVAudioSession.sharedInstance
                setActive:NO
              withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                    error:nil];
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
    TweakBoxSilentKeepAliveStart();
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
    TweakBoxSilentKeepAliveStop();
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

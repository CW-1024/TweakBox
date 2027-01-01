// TweakBoxCompilerController.m — 项目导入：压缩包解压、工程识别与导入结果。
#import "TweakBoxCompilerController.h"
#import "TweakBoxCompilerEngine.h"
#import "TweakBoxArchiveImport.h"
#import "TweakBoxGlassSupport.h"
#import "TweakBoxTaskSupport.h"

#pragma mark - 自绘进度 HUD

/// 解压/导入进度提示：与 SwiftUI 长任务 HUD 同形（毛玻璃卡、遮罩、取消按钮）。
@interface TweakBoxArchiveHUD : UIView
@property (nonatomic, copy) NSString *labelText;
@property (nonatomic, copy) NSString *detailsText;
@property (nonatomic) BOOL buttonEnabled;
@property (nonatomic) BOOL buttonHidden;
@property (nonatomic, copy) void (^onCancel)(void);
- (void)showInView:(UIView *)view;
- (void)hide;
@end

@implementation TweakBoxArchiveHUD {
    UILabel *_label;
    UILabel *_detailsLabel;
    UIButton *_button;
}
- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (!self)
        return nil;
    self.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.18];
    UIVisualEffectView *card = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    card.contentView.backgroundColor = TweakBoxGlassCardTintColor();
    card.layer.cornerRadius = 24;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.layer.borderWidth = 0.8;
    card.layer.borderColor = TweakBoxGlassBorderColor().CGColor;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:card];
    UIActivityIndicatorView *spinner =
        [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    spinner.color = TweakBoxAccentColor();
    [spinner startAnimating];
    _label = [UILabel new];
    _label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    _label.textColor = UIColor.labelColor;
    _label.textAlignment = NSTextAlignmentCenter;
    _label.numberOfLines = 0;
    _detailsLabel = [UILabel new];
    _detailsLabel.font = [UIFont systemFontOfSize:13];
    _detailsLabel.textColor = UIColor.secondaryLabelColor;
    _detailsLabel.textAlignment = NSTextAlignmentCenter;
    _detailsLabel.numberOfLines = 0;
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    _button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [_button setTitleColor:TweakBoxAccentColor() forState:UIControlStateNormal];
    [_button setTitle:NSLocalizedString(@"取消", nil) forState:UIControlStateNormal];
    [_button addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack = [[UIStackView alloc]
        initWithArrangedSubviews:@[ spinner, _label, _detailsLabel, _button ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [card.widthAnchor constraintLessThanOrEqualToConstant:300],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24],
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-20],
    ]];
    return self;
}
- (void)cancelTapped {
    if (self.onCancel)
        self.onCancel();
}
- (void)setLabelText:(NSString *)labelText {
    _labelText = [labelText copy];
    _label.text = labelText;
}
- (void)setDetailsText:(NSString *)detailsText {
    _detailsText = [detailsText copy];
    _detailsLabel.text = detailsText;
    _detailsLabel.hidden = detailsText.length == 0;
}
- (void)setButtonEnabled:(BOOL)buttonEnabled {
    _buttonEnabled = buttonEnabled;
    _button.enabled = buttonEnabled;
}
- (void)setButtonHidden:(BOOL)buttonHidden {
    _buttonHidden = buttonHidden;
    _button.hidden = buttonHidden;
}
- (void)showInView:(UIView *)view {
    self.frame = view.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.alpha = 0;
    [view addSubview:self];
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 1; }];
}
- (void)hide {
    [UIView animateWithDuration:0.2
        animations:^{ self.alpha = 0; }
        completion:^(BOOL finished) { [self removeFromSuperview]; }];
}
@end

@interface TweakBoxCompilerController ()
@property (nonatomic, strong) id archiveTask;
@property (nonatomic) BOOL importInProgress;
@property (nonatomic) NSProgress *archiveProgress;
@property (nonatomic) TweakBoxArchiveHUD *archiveHUD;
@property (nonatomic) NSString *archiveWorkRoot;
@property (nonatomic) NSString *archiveInputPath;
@property (nonatomic) NSString *archiveProjectName;
@property (nonatomic) NSString *pendingImportedProject;
@end

#pragma mark - 本机目录选择

@interface TweakBoxLocalFolders : UITableViewController
@property NSString *directory;
@property NSString *boundary;
@property NSArray<NSDictionary *> *entries;
@property (copy) void (^selected)(NSString *);
@end
@implementation TweakBoxLocalFolders
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    TweakBoxGlassApplyAppearancePreference(self);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    TweakBoxGlassStyleTableView(self.tableView);
    self.tableView.backgroundView = TweakBoxGlassPageBackgroundView();
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, 24, 0);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.title = @"";
    self.navigationItem.titleView = TweakBoxGlassBarTitleView(
        [self.directory isEqual:self.boundary]
            ? NSLocalizedString(@"导入项目", nil)
            : self.directory.lastPathComponent);
    self.navigationItem.rightBarButtonItem = TweakBoxGlassBarTextButtonItem(
        NSLocalizedString(@"打开", nil), YES, self, @selector(choose));
    self.navigationItem.rightBarButtonItem.accessibilityLabel = NSLocalizedString(@"打开当前工程文件夹", nil);
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem,
                                     ![self.directory isEqual:self.boundary]);
    if ([self.directory isEqual:self.boundary])
        self.navigationItem.leftBarButtonItem = TweakBoxGlassBarTextButtonItem(
            NSLocalizedString(@"取消", nil), NO, self, @selector(cancel));
    else
        TweakBoxGlassInstallBackButton(self);
    NSMutableArray *items = [NSMutableArray new];
    NSError *error = nil;
    NSArray *urls =
        [NSFileManager.defaultManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:self.directory]
                                    includingPropertiesForKeys:@[ NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey ]
                                                       options:NSDirectoryEnumerationSkipsHiddenFiles
                                                         error:&error];
    for (NSURL *url in urls) {
        NSDictionary *v = [url resourceValuesForKeys:@[ NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey ] error:nil];
        NSString *name = url.lastPathComponent;
        if ([v[NSURLIsSymbolicLinkKey] boolValue] || [name hasPrefix:@"Build-"])
            continue;
        [items addObject:@{@"name" : name, @"directory" : v[NSURLIsDirectoryKey] ?: @NO}];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if ([a[@"directory"] boolValue] != [b[@"directory"] boolValue])
            return [a[@"directory"] boolValue] ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    self.entries = items;
    if (error || !items.count) {
        self.tableView.backgroundView = TweakBoxGlassEmptyBackgroundView(
            error.localizedDescription
                ?: NSLocalizedString(@"此文件夹为空。请先在“文件”App 中复制工程到 TweakBox。", nil),
            @"folder");
    }
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return NSLocalizedString(@"进入工程文件夹，再点右上角“打开” · 本机直接读取", nil);
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.entries.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    NSDictionary *item = self.entries[index.row];
    BOOL directory = [item[@"directory"] boolValue];
    UITableViewCell *cell = TweakBoxGlassSubtitleCell();
    cell.textLabel.text = item[@"name"];
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.imageView.image = TweakBoxGlassBadgeImage(directory ? @"folder.fill" : @"doc.text.fill",
                                                   directory ? UIColor.labelColor
                                                             : UIColor.secondaryLabelColor,
                                                   self.traitCollection);
    cell.accessoryType = directory ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = directory ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.detailTextLabel.text = directory ? NSLocalizedString(@"点击进入", nil) : NSLocalizedString(@"工程文件", nil);
    return cell;
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    TweakBoxGlassStyleHeaderView(view);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    NSDictionary *item = self.entries[index.row];
    if (![item[@"directory"] boolValue])
        return;
    TweakBoxLocalFolders *next = [TweakBoxLocalFolders new];
    next.directory = [self.directory stringByAppendingPathComponent:item[@"name"]];
    next.boundary = self.boundary;
    next.selected = self.selected;
    [self.navigationController pushViewController:next animated:YES];
}
- (void)choose {
    if ([self.directory isEqual:self.boundary])
        return;
    if (self.selected)
        self.selected(self.directory);
}
- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

#pragma mark - 压缩包项目选择

@interface TweakBoxArchiveProjectList : UITableViewController
@property NSArray<NSDictionary *> *projects;
@property (copy) void (^selected)(NSDictionary *);
@property (copy) void (^cancelled)(void);
@property BOOL completed;
@end
@implementation TweakBoxArchiveProjectList
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    TweakBoxGlassApplyAppearancePreference(self);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    TweakBoxGlassStyleTableView(self.tableView);
    self.tableView.backgroundView = TweakBoxGlassPageBackgroundView();
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, 24, 0);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.title = @"";
    self.navigationItem.titleView =
        TweakBoxGlassBarTitleView(NSLocalizedString(@"选择工程", nil));
    self.navigationItem.leftBarButtonItem = TweakBoxGlassBarTextButtonItem(
        NSLocalizedString(@"取消", nil), NO, self, @selector(cancel));
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return NSLocalizedString(@"压缩包中发现多个工程，选择一个导入", nil);
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.projects.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    NSDictionary *project = self.projects[index.row];
    UITableViewCell *cell = TweakBoxGlassSubtitleCell();
    cell.textLabel.text = project[@"name"];
    cell.detailTextLabel.text = [NSString
        stringWithFormat:NSLocalizedString(@"%@ · %@ 个源码", nil), project[@"relative"], project[@"sources"]];
    cell.detailTextLabel.numberOfLines = 2;
    cell.imageView.image =
        TweakBoxGlassBadgeImage(@"folder.fill", UIColor.labelColor, self.traitCollection);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    TweakBoxGlassStyleHeaderView(view);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if (self.completed)
        return;
    self.completed = YES;
    NSDictionary *project = self.projects[index.row];
    [self dismissViewControllerAnimated:YES
                             completion:^{
                                 if (self.selected)
                                     self.selected(project);
                             }];
}
- (void)cancel {
    if (self.completed)
        return;
    self.completed = YES;
    [self dismissViewControllerAnimated:YES
                             completion:^{
                                 if (self.cancelled)
                                     self.cancelled();
                             }];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.completed &&
        (!self.navigationController.presentingViewController || self.navigationController.isBeingDismissed)) {
        self.completed = YES;
        if (self.cancelled)
            self.cancelled();
    }
}
@end

#pragma mark - 导入控制器

@implementation TweakBoxCompilerController
/// 宿主正在转场或还挂着弹窗时先等它结束再重试；dismissPresented 为真时
/// 主动关掉弹窗。返回真表示本次已推迟，调用方直接 return。
- (BOOL)deferUntilImportHostFree:(void (^)(void))retry dismissPresented:(BOOL)dismissPresented {
    UIViewController *host = [self importHost];
    id<UIViewControllerTransitionCoordinator> transition =
        host.presentedViewController.transitionCoordinator ?: host.transitionCoordinator;
    if (transition &&
        [transition animateAlongsideTransition:nil
                                    completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                        dispatch_async(dispatch_get_main_queue(), retry);
                                    }])
        return YES;
    if (dismissPresented && host.presentedViewController) {
        [host dismissViewControllerAnimated:YES completion:retry];
        return YES;
    }
    return NO;
}
- (void)showImportMessage:(NSString *)message {
    if (self.importCompletion && [message hasPrefix:NSLocalizedString(@"已导入", nil)])
        return;
    if ([self deferUntilImportHostFree:^{ [self showImportMessage:message]; } dismissPresented:YES])
        return;
    [TweakBoxGlassPresenter presentMessageFrom:[self importHost]
                                         title:NSLocalizedString(@"导入结果", nil)
                                       message:message
                                  confirmTitle:NSLocalizedString(@"知道了", nil)
                                       handler:nil];
}
- (UIViewController *)importHost {
    if (self.presentationHost)
        return self.presentationHost;
    // 文件 Tab 等入口未挂宿主时，用当前窗口顶层控制器呈现弹窗与 HUD。
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIViewController *top = window.rootViewController;
            if (!window.isKeyWindow || !top)
                continue;
            while (top.presentedViewController)
                top = top.presentedViewController;
            return top;
        }
    }
    return self;
}
- (void)loadDocumentsProject {
    if ([self deferUntilImportHostFree:^{ [self loadDocumentsProject]; } dismissPresented:NO])
        return;
    UIViewController *host = [self importHost];
    if (host.presentedViewController)
        return;
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    TweakBoxLocalFolders *folders = [TweakBoxLocalFolders new];
    folders.directory = documents;
    folders.boundary = documents;
    __weak typeof(self) weakSelf = self;
    folders.selected = ^(NSString *path) {
        typeof(self) owner = weakSelf;
        if (!owner)
            return;
        [[owner importHost] dismissViewControllerAnimated:YES
                                               completion:^{
                                                   [owner importURLs:@[ [NSURL fileURLWithPath:path isDirectory:YES] ]];
                                               }];
    };
    UINavigationController *nav = [[TweakBoxNavigationController alloc] initWithRootViewController:folders];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [host presentViewController:nav animated:YES completion:nil];
}
- (void)afterImportPresentation:(void (^)(void))completion {
    if ([self deferUntilImportHostFree:^{ [self afterImportPresentation:completion]; } dismissPresented:YES])
        return;
    completion();
}
- (void)cancelArchive {
    [self.archiveProgress cancel];
    self.archiveHUD.buttonEnabled = NO;
}
- (void)showArchiveHUD {
    if (self.archiveHUD)
        return;
    UIView *view = [self importHost].navigationController.view ?: [self importHost].view;
    TweakBoxArchiveHUD *hud = [TweakBoxArchiveHUD new];
    self.archiveHUD = hud;
    hud.labelText = NSLocalizedString(@"正在读取压缩包…", nil);
    hud.buttonEnabled = YES;
    __weak typeof(self) weakSelf = self;
    hud.onCancel = ^{ [weakSelf cancelArchive]; };
    [hud showInView:view];
}
- (void)hideArchiveHUD {
    [self.archiveHUD hide];
    self.archiveHUD = nil;
}
- (void)cleanupArchive {
    TweakBoxTaskEnd(self.archiveTask, self.archiveProjectName.length > 0, nil);
    self.archiveTask = nil;
    [self hideArchiveHUD];
    if (self.archiveWorkRoot)
        [NSFileManager.defaultManager removeItemAtPath:self.archiveWorkRoot error:nil];
    self.archiveWorkRoot = nil;
    self.archiveInputPath = nil;
    self.archiveProjectName = nil;
    self.archiveProgress = nil;
}
- (void)importArchiveURL:(NSURL *)url {
    if (self.importInProgress)
        return;
    if (!url.isFileURL) {
        [self showImportMessage:NSLocalizedString(@"所选压缩包不是本地文件，请先在“文件”中下载后重试。", nil)];
        return;
    }
    self.importInProgress = YES;
    self.archiveTask = TweakBoxTaskBegin(NSLocalizedString(@"导入压缩包", nil));
    // 安全作用域保持到协调复制完成；沙盒内 URL 返回 false 属正常，以下协调读取为准。
    BOOL scoped = [url startAccessingSecurityScopedResource];
    self.archiveProgress = [NSProgress progressWithTotalUnitCount:1];
    [self afterImportPresentation:^{
        [self showArchiveHUD];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *work = [NSTemporaryDirectory()
                stringByAppendingPathComponent:[@"TweakBoxArchiveImport-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            NSString *leaf = url.lastPathComponent.length ? url.lastPathComponent : @"Project.archive";
            NSString *input = [[work stringByAppendingPathComponent:@"Source"] stringByAppendingPathComponent:leaf];
            NSError *error = nil;
            __block NSError *copyError = nil;
            BOOL prepared = [fm createDirectoryAtPath:input.stringByDeletingLastPathComponent
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:&error];
            if (prepared) {
                NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                NSError *coordinationError = nil;
                __block BOOL accessorRan = NO;
                [coordinator
                    coordinateReadingItemAtURL:url
                                       options:NSFileCoordinatorReadingWithoutChanges
                                         error:&coordinationError
                                    byAccessor:^(NSURL *readURL) {
                                        accessorRan = YES;
                                        NSNumber *isDirectory = nil;
                                        [readURL getResourceValue:&isDirectory
                                                           forKey:NSURLIsDirectoryKey
                                                            error:&copyError];
                                        if (!copyError && isDirectory.boolValue)
                                            copyError = [NSError
                                                errorWithDomain:@"com.tweakbox.archive"
                                                           code:TweakBoxArchiveInvalid
                                                       userInfo:@{
                                                           NSLocalizedDescriptionKey : NSLocalizedString(
                                                               @"请选择 ZIP 或其他压缩包文件，不要选择文件夹。", nil)
                                                       }];
                                        if (!copyError && ![fm fileExistsAtPath:readURL.path])
                                            copyError = [NSError
                                                errorWithDomain:NSCocoaErrorDomain
                                                           code:NSFileNoSuchFileError
                                                       userInfo:@{
                                                           NSLocalizedDescriptionKey : NSLocalizedString(
                                                               @"文件提供器没有返回可读取的压缩包，请先将文件下载到本机后重试。",
                                                               nil)
                                                       }];
                                        if (!copyError)
                                            [fm copyItemAtURL:readURL
                                                        toURL:[NSURL fileURLWithPath:input]
                                                        error:&copyError];
                                    }];
                if (coordinationError)
                    error = coordinationError;
                else if (!accessorRan)
                    error = [NSError
                        errorWithDomain:@"com.tweakbox.archive"
                                   code:TweakBoxArchiveInvalid
                               userInfo:@{
                                   NSLocalizedDescriptionKey : NSLocalizedString(@"无法从文件提供器读取压缩包。", nil)
                               }];
            }
            if (scoped)
                [url stopAccessingSecurityScopedResource];
            error = error ?: copyError;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.archiveWorkRoot = work;
                self.archiveInputPath = input;
                if (error || self.archiveProgress.cancelled) {
                    self.importInProgress = NO;
                    [self cleanupArchive];
                    if (error)
                        [self
                            showImportMessage:[NSString stringWithFormat:NSLocalizedString(@"压缩包读取失败：%@", nil),
                                                                         error.localizedDescription
                                                                             ?: NSLocalizedString(@"未知错误", nil)]];
                    return;
                }
                [self expandArchiveWithPassword:nil];
            });
        });
    }];
}
- (void)expandArchiveWithPassword:(NSString *)password {
    self.archiveProgress = [NSProgress progressWithTotalUnitCount:1];
    [self showArchiveHUD];
    self.archiveHUD.buttonEnabled = YES;
    NSString *expanded = [self.archiveWorkRoot stringByAppendingPathComponent:@"Expanded"];
    NSString *input = self.archiveInputPath;
    NSProgress *progress = self.archiveProgress;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [NSFileManager.defaultManager removeItemAtPath:expanded error:nil];
        NSError *error = nil;
        __block NSTimeInterval updated = 0;
        BOOL ok = TweakBoxExtractArchive(
            [NSURL fileURLWithPath:input], [NSURL fileURLWithPath:expanded], password, progress,
            ^(NSUInteger files, unsigned long long bytes) {
                NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                if (now - updated < .15)
                    return;
                updated = now;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (self.archiveProgress == progress)
                        self.archiveHUD.detailsText =
                            [NSString stringWithFormat:NSLocalizedString(@"%lu 个条目 · %@", nil), (unsigned long)files,
                                                       [NSByteCountFormatter
                                                           stringFromByteCount:(long long)bytes
                                                                    countStyle:NSByteCountFormatterCountStyleFile]];
                });
            },
            &error);
        NSArray *projects = ok ? TweakBoxArchiveProjects(expanded, progress, &error) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (progress.cancelled) {
                self.importInProgress = NO;
                [self cleanupArchive];
                return;
            }
            if (!projects) {
                [self hideArchiveHUD];
                if ([error.domain isEqual:@"com.tweakbox.archive"] && error.code == TweakBoxArchivePassword) {
                    [self requestArchivePassword:password.length > 0];
                    return;
                }
                self.importInProgress = NO;
                [self cleanupArchive];
                [self showImportMessage:error.localizedDescription ?: NSLocalizedString(@"压缩包识别失败", nil)];
                return;
            }
            if (projects.count == 1) {
                [self importArchiveProject:projects.firstObject];
                return;
            }
            [self hideArchiveHUD];
            TweakBoxArchiveProjectList *list =
                [[TweakBoxArchiveProjectList alloc] initWithStyle:UITableViewStyleInsetGrouped];
            list.projects = projects;
            __weak typeof(self) weakSelf = self;
            list.selected = ^(NSDictionary *project) {
                [weakSelf importArchiveProject:project];
            };
            list.cancelled = ^{
                weakSelf.importInProgress = NO;
                [weakSelf cleanupArchive];
            };
            UINavigationController *nav =
                [[TweakBoxNavigationController alloc] initWithRootViewController:list];
            nav.modalPresentationStyle = UIModalPresentationFullScreen;
            [[self importHost] presentViewController:nav animated:YES completion:nil];
        });
    });
}
- (void)requestArchivePassword:(BOOL)retry {
    __weak typeof(self) weakSelf = self;
    [TweakBoxGlassPresenter
        presentTextDialogFrom:[self importHost]
                        title:retry ? NSLocalizedString(@"请检查压缩包密码", nil)
                                    : NSLocalizedString(@"压缩包需要密码", nil)
                      message:NSLocalizedString(@"支持的加密格式将在本机使用此密码解压；密码不会保存。", nil)
                  placeholder:NSLocalizedString(@"压缩包密码", nil)
                       secure:YES
                 confirmTitle:NSLocalizedString(@"解压", nil)
                cancelHandler:^{
                    weakSelf.importInProgress = NO;
                    [weakSelf cleanupArchive];
                }
               confirmHandler:^(NSString *password) {
                   [weakSelf afterImportPresentation:^{
                       [weakSelf expandArchiveWithPassword:password ?: @""];
                   }];
               }];
}
- (void)importArchiveProject:(NSDictionary *)project {
    NSString *name = project[@"name"];
    if ([project[@"relative"] isEqual:NSLocalizedString(@"压缩包根目录", nil)]) {
        name = self.archiveInputPath.lastPathComponent.stringByDeletingPathExtension;
        for (NSString *suffix in @[ @"tar", @"tgz", @"tbz2", @"txz" ])
            if ([name.pathExtension.lowercaseString isEqual:suffix])
                name = name.stringByDeletingPathExtension;
    }
    self.archiveProjectName = name;
    [self showArchiveHUD];
    self.archiveHUD.labelText = NSLocalizedString(@"正在导入工程…", nil);
    self.archiveHUD.detailsText = nil;
    self.archiveHUD.buttonHidden = YES;
    self.importInProgress = NO;
    [self importURLs:@[ [NSURL fileURLWithPath:project[@"root"] isDirectory:YES] ]];
}
- (void)importURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) {
        [self showImportMessage:NSLocalizedString(@"没有选中的文件或目录。", nil)];
        return;
    }
    if (self.importInProgress)
        return;
    self.importInProgress = YES;
    NSString *projectName = self.archiveProjectName ?: urls.firstObject.lastPathComponent.stringByDeletingPathExtension;
    NSMutableArray<NSURL *> *scoped = [NSMutableArray new];
    for (NSURL *url in urls) {
        BOOL granted = [url startAccessingSecurityScopedResource];
        if (granted)
            [scoped addObject:url];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // 导入先落项目主文件夹的隐藏暂存，成功后改名进 Projects，
        // 文件根目录不出现导入文件夹，扫描也不会读到半成品。
        NSString *documents =
            NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *projects = [documents stringByAppendingPathComponent:@"Projects"];
        NSString *dest = [projects stringByAppendingPathComponent:
                                        [@".tweakbox-import-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *imported = [projects stringByAppendingPathComponent:
                                            [@"Imported-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        __block NSError *copyError = nil;
        [NSFileManager.defaultManager createDirectoryAtPath:projects
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:&copyError];
        for (NSURL *url in urls) {
            if (copyError)
                break;
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            NSError *coordinationError = nil;
            [coordinator
                coordinateReadingItemAtURL:url
                                   options:NSFileCoordinatorReadingWithoutChanges
                                     error:&coordinationError
                                byAccessor:^(NSURL *readURL) {
                                    BOOL directory = NO;
                                    [NSFileManager.defaultManager fileExistsAtPath:readURL.path isDirectory:&directory];
                                    if (directory && urls.count != 1) {
                                        copyError = [NSError
                                            errorWithDomain:@"com.tweakbox.import"
                                                       code:2
                                                   userInfo:@{
                                                       NSLocalizedDescriptionKey : NSLocalizedString(
                                                           @"工程文件夹每次仅支持一个；源码文件支持多选。", nil)
                                                   }];
                                        return;
                                    }
                                    if (directory && urls.count == 1)
                                        [NSFileManager.defaultManager copyItemAtPath:readURL.path
                                                                              toPath:dest
                                                                               error:&copyError];
                                    else {
                                        if (![NSFileManager.defaultManager createDirectoryAtPath:dest
                                                                     withIntermediateDirectories:YES
                                                                                      attributes:nil
                                                                                           error:&copyError])
                                            return;
                                        [NSFileManager.defaultManager
                                            copyItemAtPath:readURL.path
                                                    toPath:[dest
                                                               stringByAppendingPathComponent:readURL.lastPathComponent]
                                                     error:&copyError];
                                    }
                                }];
            if (coordinationError)
                copyError = coordinationError;
            if (copyError)
                break;
        }
        for (NSURL *url in scoped)
            [url stopAccessingSecurityScopedResource];
        if (!copyError) {
            for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dest error:nil])
                if ([entry hasPrefix:@".tweakbox-"])
                    [NSFileManager.defaultManager removeItemAtPath:[dest stringByAppendingPathComponent:entry]
                                                             error:&copyError];
        }
        if (!copyError) {
            // 导入落盘统一当前时间，项目里看到的是导入日期。
            TweakBoxStampImportedTree([NSURL fileURLWithPath:dest]);
            TweakBoxPrepareImportedProject(dest, projectName, &copyError);
        }
        NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dest error:nil];
        NSMutableArray *sources = [NSMutableArray array];
        NSMutableArray *plists = [NSMutableArray array];
        for (NSString *file in files) {
            if ([@[ @"x", @"xm", @"m", @"mm", @"c", @"cc", @"cpp", @"cxx" ] containsObject:file.pathExtension.lowercaseString])
                [sources addObject:file];
            if ([file.pathExtension.lowercaseString isEqualToString:@"plist"])
                [plists addObject:file];
        }
        NSArray *configuredSources = TweakBoxCompilerSourcePaths(dest);
        NSDictionary *config = TweakBoxCompilerProjectConfig(dest);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.importInProgress = NO;
            [self cleanupArchive];
            if (copyError) {
                [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
                [self showImportMessage:[NSLocalizedString(@"导入出错：", nil)
                                            stringByAppendingString:copyError.localizedDescription]];
                return;
            }
            if (!configuredSources.count) {
                [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
                [self showImportMessage:NSLocalizedString(
                                            @"没有找到可编译的源码，请检查 TweakBox.json 中的 sources 配置。",
                                            nil)];
                return;
            }
            NSError *moveError = nil;
            if (![NSFileManager.defaultManager moveItemAtPath:dest toPath:imported error:&moveError]) {
                [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
                [self showImportMessage:[NSLocalizedString(@"导入出错：", nil)
                                            stringByAppendingString:moveError.localizedDescription]];
                return;
            }
            [sources sortUsingSelector:@selector(compare:)];
            BOOL control = [files containsObject:@"control"];
            NSString *metadata =
                (control && plists.count == 1)
                    ? NSLocalizedString(@"将使用导入的 control 和过滤 plist。", nil)
                    : NSLocalizedString(
                          @"未同时提供 control 与过滤 plist：打包前需在项目配置补齐目标 Bundle ID，或关闭 deb 打包只构建 dylib；不会使用假目标打包。", nil);
            [self
                showImportMessage:[NSString stringWithFormat:NSLocalizedString(@"已导入 %lu 个源码：%@\n%@\n%@", nil),
                                                             (unsigned long)configuredSources.count,
                                                             [config[@"name"] isKindOfClass:NSString.class]
                                                                 ? config[@"name"]
                                                                 : [sources componentsJoinedByString:@", "],
                                                             metadata,
                                                             NSLocalizedString(@"在项目 Tab 打开即可构建。", nil)]];
            if (self.importCompletion) {
                self.pendingImportedProject = imported;
                [self finishPendingImport];
            }
        });
    });
}
- (void)finishPendingImport {
    if (!self.pendingImportedProject)
        return;
    if ([self deferUntilImportHostFree:^{ [self finishPendingImport]; } dismissPresented:YES])
        return;
    NSString *path = self.pendingImportedProject;
    self.pendingImportedProject = nil;
    if (self.importCompletion)
        self.importCompletion(path);
}
@end

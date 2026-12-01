#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <string.h>
#if !__has_feature(ptrauth_calls) || !__has_feature(ptrauth_returns)
#error This build requires authenticated arm64e calls and returns.
#endif

// Standalone original tweak for com.tencent.xin. Never log prompts, keys, or headers.
static NSString * const kEnabled = @"com.minis.wechatgif.enabled";
static NSString * const kBaseURL = @"com.minis.wechatgif.baseURL";
static NSString * const kModel = @"com.minis.wechatgif.model";
static NSString * const kPrefix = @"com.minis.wechatgif.prefix";
static NSString * const kSize = @"com.minis.wechatgif.size";
static NSString * const kResolution = @"com.minis.wechatgif.resolution";
static NSString * const kQuality = @"com.minis.wechatgif.quality";
static NSString * const kOutputFormat = @"com.minis.wechatgif.outputFormat";
static NSString * const kGIFFrames = @"com.minis.wechatgif.gifFrames";
static NSString * const kAPIMode = @"com.minis.wechatgif.apiMode";
static NSString * const kKeyService = @"com.minis.wechatgif";
static NSString * const kKeyAccount = @"api-key";            // 0.4.11 account: keep intact
static NSString * const kLastStatus = @"com.minis.wechatgif.lastStatus";

static NSString *WGIGetString(NSString *key, NSString *fallback) {
    id v=[[NSUserDefaults standardUserDefaults] objectForKey:key];
    return [v isKindOfClass:NSString.class] && [v length] ? v : fallback;
}
static BOOL WGIIsEnabled(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:kEnabled]; }
static NSString *WGIGetBase(void) { return WGIGetString(kBaseURL,@""); }
static NSString *WGIGetModel(void) { return WGIGetString(kModel,@"gpt-image-2.6"); }
static NSString *WGIGetPrefix(void) { return WGIGetString(kPrefix,@"#gif"); }
static NSString *WGIGetSize(void) { return WGIGetString(kSize,@"1024x1024"); }

static NSString *WGIGetResolution(void) { return WGIGetString(kResolution,@"1K"); }
static NSString *WGIGetQuality(void) { return WGIGetString(kQuality,@"auto"); }
static NSString *WGIGetOutputFormat(void) { return WGIGetString(kOutputFormat,@"gif"); }
// GIF frame count: empty means "let the server use its default" (9 on current
// gpt-image-2.6 models). The documented GIF range is 2-16 frames for
// gpt-image-2.6, gpt-image-2.6-flare and gpt-image-2.6-sunburst.
static NSString *WGIGetGIFFrames(void) { return WGIGetString(kGIFFrames,@""); }
static BOOL WGIValidFrameCount(NSString *s) {
    if(![s isKindOfClass:NSString.class]||!s.length||s.length>3)return NO;
    for(NSUInteger i=0;i<s.length;i++){unichar c=[s characterAtIndex:i];if(c<'0'||c>'9')return NO;}
    NSInteger n=s.integerValue;
    return n>=2&&n<=16;
}
static NSNumber *WGIFrameCountValue(NSString *s) { return WGIValidFrameCount(s)?@(s.integerValue):nil; }
// GIF is documented for the whole 2.6 family: base, Flare (speed) and Sunburst (quality).
static BOOL WGIModelSupportsGIF(NSString *model) {
    return [@[@"gpt-image-2.6",@"gpt-image-2.6-flare",@"gpt-image-2.6-sunburst"] containsObject:model];
}
static NSString *WGIGetAPIMode(void) {
    NSString *mode=WGIGetString(kAPIMode,@"auto");
    return [@[@"auto",@"tasks",@"openai"] containsObject:mode] ? mode : @"auto";
}
static NSString *WGIAPIModeTitle(NSString *mode) {
    if ([mode isEqualToString:@"tasks"]) return @"手动 tasks 异步";
    if ([mode isEqualToString:@"openai"]) return @"手动 OpenAI 标准同步";
    return @"自动识别";
}


// Presets are copied from the supplied API documentation. Values are sent verbatim.
static NSArray *WGIModelSizeOptions(void) { return @[
    @{@"title":@"Auto · 模型默认比例",@"value":@"auto"},
    @{@"title":@"1:1 · 方 · 1024x1024",@"value":@"1024x1024"},
    @{@"title":@"5:4 · 横 · 1280x1024",@"value":@"1280x1024"},
    @{@"title":@"4:3 · 横 · 1024x768",@"value":@"1024x768"},
    @{@"title":@"3:2 · 横 · 1536x1024",@"value":@"1536x1024"},
    @{@"title":@"16:9 · 横 · 1280x720",@"value":@"1280x720"},
    @{@"title":@"2:1 · 横 · 1440x720",@"value":@"1440x720"},
    @{@"title":@"21:9 · 超宽 · 1680x720",@"value":@"1680x720"},
    @{@"title":@"3:1 · 超宽 · 1536x512",@"value":@"1536x512"},
    @{@"title":@"4:1 · 超宽 · 1728x432",@"value":@"1728x432"},
    @{@"title":@"8:1 · 超宽 · 1728x216",@"value":@"1728x216"},
    @{@"title":@"4:5 · 竖 · 1024x1280",@"value":@"1024x1280"},
    @{@"title":@"3:4 · 竖 · 768x1024",@"value":@"768x1024"},
    @{@"title":@"2:3 · 竖 · 1024x1536",@"value":@"1024x1536"},
    @{@"title":@"9:16 · 竖 · 720x1280",@"value":@"720x1280"},
    @{@"title":@"1:3 · 竖 · 512x1536",@"value":@"512x1536"},
    @{@"title":@"1:4 · 竖 · 432x1728",@"value":@"432x1728"},
    @{@"title":@"1:8 · 竖 · 216x1728",@"value":@"216x1728"}
]; }

// >>> WGI HUD 0.4.18 BEGIN -- non-blocking status pill with a live spinner.
// Self-contained observer: it only reads the status text WGISetStatus already wrote,
// so no business statement is edited. One container on the host key window with
// userInteractionEnabled=NO, so every touch still reaches the chat underneath.
// Progress stays until replaced; a confirmed send fades after 2.5s and a failure
// fades after 5s so it can be read without covering the chat forever.
#define kWGIHUD418Note @"com.minis.wechatgif.status"
static const NSTimeInterval kWGIHUD418SuccessHold=2.5;
static const NSTimeInterval kWGIHUD418FailureHold=5.0;
static const CGFloat kWGIHUD418Height=36.0;
static const CGFloat kWGIHUD418Icon=18.0;

static BOOL WGIHUD418HasAny(NSString *text,NSArray<NSString *> *keys) {
    if(![text isKindOfClass:NSString.class]||!text.length)return NO;
    for(NSString *k in keys) if([text rangeOfString:k].location!=NSNotFound)return YES;
    return NO;
}
// Failure is checked first: "发送失败" also contains "发送".
static BOOL WGIHUD418IsFailure(NSString *text) {
    return WGIHUD418HasAny(text,@[@"失败",@"错误",@"超时",@"无效",@"未完成",@"中断",@"无法",@"拒绝"]);
}
// Only a delivery confirmation is allowed to dismiss itself.
static BOOL WGIHUD418IsSuccess(NSString *text) {
    return WGIHUD418HasAny(text,@[@"已通过微信表情通道发送",@"已加入微信发送队列",@"已加入发送队列",@"已发送"]);
}
static BOOL WGIHUD418IsProgress(NSString *text) {
    return WGIHUD418HasAny(text,@[@"识别",@"准备",@"提交",@"切换",@"等待",@"排队",@"生成",@"下载",@"发送",@"保存",@"读取",@"同步"]);
}

// "12s" under a minute, "1m05s" above; never negative.
static NSString *WGIHUD418Elapsed(NSTimeInterval t) {
    NSInteger s=(NSInteger)(t<0?0:t);
    if(s<60)return [NSString stringWithFormat:@"%lds",(long)s];
    return [NSString stringWithFormat:@"%ldm%02lds",(long)(s/60),(long)(s%60)];
}

static UIWindow *WGIHUD418KeyWindow(void) {
    // Availability is answered by class_getInstanceMethod only: this host's own
    // selector-availability answers are not trustworthy. A nil window means
    // "show nothing", never a crash.
    Class appCls=NSClassFromString(@"UIApplication");
    if(!appCls||!class_getInstanceMethod(appCls,NSSelectorFromString(@"keyWindow")))return nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIWindow *key=[UIApplication sharedApplication].keyWindow;
    if([key isKindOfClass:UIWindow.class])return key;
    for(UIWindow *w in [UIApplication sharedApplication].windows) {
        if(![w isKindOfClass:UIWindow.class])continue;
        if(w.isKeyWindow)return w;
    }
    UIWindow *first=[UIApplication sharedApplication].windows.firstObject;
    if([first isKindOfClass:UIWindow.class])return first;
#pragma clang diagnostic pop
    return nil;
}

@interface WGIHUD418 : NSObject
+ (instancetype)shared;
- (void)presentText:(NSString *)text;
- (void)hideAfter:(NSTimeInterval)delay;
- (void)fadeOut;
- (void)renderText:(NSString *)text phase:(NSInteger)phase;
- (void)startTick;
- (void)stopTick;
- (void)tick;
- (void)statusChanged:(NSNotification *)note;
@end

@implementation WGIHUD418 {
    UIView *_box;
    UILabel *_text;
    UIActivityIndicatorView *_spin;
    UILabel *_badge;
    NSUInteger _serial;
    NSInteger _phase;   // 1 progress, 2 success, 3 failure
    NSTimer *_tick;
    CFAbsoluteTime _startedAt;
    NSString *_baseText;
}
+ (instancetype)shared {
    static WGIHUD418 *s; static dispatch_once_t once;
    dispatch_once(&once,^{ s=[WGIHUD418 new]; });
    return s;
}
- (void)hideAfter:(NSTimeInterval)delay {
    dispatch_async(dispatch_get_main_queue(),^{
        NSUInteger serial=self->_serial;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if(serial==self->_serial&&(self->_phase==2||self->_phase==3))[self fadeOut];
        });
    });
}
- (void)presentText:(NSString *)text {
    @try {
        NSInteger phase=WGIHUD418IsFailure(text)?3:(WGIHUD418IsSuccess(text)?2:(WGIHUD418IsProgress(text)?1:0));
        if(phase==0)return;  // unknown wording: show nothing rather than guess
        if(_box.superview&&_phase==phase&&phase==1&&_startedAt>0&&[_baseText isEqualToString:text])return;  // 4s poll repeats the same line
        _baseText=[text copy];
        CFAbsoluteTime now=CFAbsoluteTimeGetCurrent();
        if(phase==1) {
            if(_startedAt<=0)_startedAt=now;   // a new task starts its own clock
            [self startTick];
            [self renderText:text phase:1];
        } else {
            // Freeze the total on the finished pill; stop counting at once.
            NSTimeInterval total=_startedAt>0?(now-_startedAt):0;
            [self stopTick];
            _startedAt=0;
            NSString *final=(total>0)?[NSString stringWithFormat:@"%@ · 用时 %@",text,WGIHUD418Elapsed(total)]:text;
            [self renderText:final phase:phase];
        }
    } @catch(__unused NSException *e) { (void)0; }
}
- (void)startTick {
    if(_tick)return;
    __weak WGIHUD418 *weakSelf=self;
    _tick=[[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:1.0] interval:1.0 repeats:YES block:^(__unused NSTimer *t){ [weakSelf tick]; }];
    [[NSRunLoop mainRunLoop] addTimer:_tick forMode:NSRunLoopCommonModes];
}
- (void)stopTick {
    [_tick invalidate];
    _tick=nil;
}
- (void)tick {
    if(_phase!=1||_startedAt<=0||!_box.superview){ [self stopTick]; return; }
    NSTimeInterval elapsed=CFAbsoluteTimeGetCurrent()-_startedAt;
    [self renderText:[NSString stringWithFormat:@"%@ · %@",_baseText?:@"",WGIHUD418Elapsed(elapsed)] phase:1];
}
- (void)renderText:(NSString *)text phase:(NSInteger)phase {
    @try {
        UIWindow *win=WGIHUD418KeyWindow();
        if(!win) { (void)0; return; }
        UIFont *font=[UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        CGFloat maxW=win.bounds.size.width-28.0;
        CGFloat textW=[text sizeWithAttributes:@{NSFontAttributeName:font}].width;
        CGFloat padX=14.0, gap=8.0;
        CGFloat w=padX*2.0+kWGIHUD418Icon+gap+textW;
        if(w>maxW){ w=maxW; textW=maxW-(padX*2.0+kWGIHUD418Icon+gap); }
        if(w<132.0)w=132.0;
        if(textW<40.0)textW=40.0;
        // Below the status bar and a 44pt nav bar; never near the input bar.
        CGFloat top=win.safeAreaInsets.top+48.0;
        if(top>win.bounds.size.height/2.0)top=win.safeAreaInsets.top+8.0;
        CGRect frame=CGRectMake((win.bounds.size.width-w)/2.0,top,w,kWGIHUD418Height);
        if(!_box) {
            _box=[[UIView alloc] initWithFrame:frame];
            _box.backgroundColor=[UIColor colorWithWhite:0.0 alpha:0.78];
            _box.userInteractionEnabled=NO;
            _box.layer.cornerRadius=kWGIHUD418Height/2.0;
            _box.layer.masksToBounds=YES;
            _text=[[UILabel alloc] initWithFrame:CGRectZero];
            _text.font=font;
            _text.textColor=UIColor.whiteColor;
            _text.numberOfLines=1;
            _text.userInteractionEnabled=NO;
            _spin=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            _spin.color=UIColor.whiteColor;
            _spin.hidesWhenStopped=YES;
            _spin.userInteractionEnabled=NO;
            _badge=[[UILabel alloc] initWithFrame:CGRectZero];
            _badge.font=[UIFont boldSystemFontOfSize:16.0];
            _badge.textAlignment=NSTextAlignmentCenter;
            _badge.userInteractionEnabled=NO;
            [_box addSubview:_spin];
            [_box addSubview:_badge];
            [_box addSubview:_text];
        }
        if(_box.superview!=win) { if(_box.superview)[_box removeFromSuperview]; [win addSubview:_box]; }
        _box.frame=frame;
        _spin.frame=CGRectMake(padX,(kWGIHUD418Height-16.0)/2.0,16.0,16.0);
        _badge.frame=CGRectMake(padX,kWGIHUD418Height/2.0-kWGIHUD418Icon/2.0,kWGIHUD418Icon,kWGIHUD418Icon);
        _text.frame=CGRectMake(padX+kWGIHUD418Icon+gap,0.0,w-(padX+kWGIHUD418Icon+gap)-padX,kWGIHUD418Height);
        _text.text=text;
        if(phase==1) {
            _badge.hidden=YES;
            _spin.hidden=NO;
            [_spin startAnimating];
            _box.backgroundColor=[UIColor colorWithWhite:0.0 alpha:0.78];
        } else {
            [_spin stopAnimating];
            _spin.hidden=YES;
            _badge.hidden=NO;
            _badge.text=(phase==2)?@"✓":@"!";
            _badge.textColor=(phase==2)?[UIColor colorWithRed:0.20 green:0.85 blue:0.42 alpha:1.0]:[UIColor colorWithRed:1.0 green:0.62 blue:0.20 alpha:1.0];
            _box.backgroundColor=[UIColor colorWithWhite:0.0 alpha:0.82];
        }
        _phase=phase;
        _serial++;
        [UIView animateWithDuration:0.18 animations:^{ _box.alpha=1.0; }];
    } @catch(__unused NSException *e) { (void)0; }
}
- (void)fadeOut {
    [self stopTick];
    _startedAt=0;
    UIView *box=_box; if(!box)return;
    NSUInteger serial=_serial;
    [UIView animateWithDuration:0.22 animations:^{ box.alpha=0.0; } completion:^(BOOL done) {
        (void)done;
        if(serial!=self->_serial)return;
        [box removeFromSuperview];
        if(self->_box==box){ _box=nil; _text=nil; _spin=nil; _badge=nil; }
    }];
}
- (void)statusChanged:(NSNotification *)note {
    (void)note;
    // WGISetStatus wrote kLastStatus immediately before posting, so this read is fresh.
    NSString *text=[[NSUserDefaults standardUserDefaults] stringForKey:kLastStatus];
    if(![text isKindOfClass:NSString.class]||!text.length)return;
    if(WGIHUD418IsFailure(text)) { [self presentText:text]; [self hideAfter:kWGIHUD418FailureHold]; return; }
    if(WGIHUD418IsSuccess(text)) { [self presentText:text]; [self hideAfter:kWGIHUD418SuccessHold]; return; }
    if(WGIHUD418IsProgress(text)) { [self presentText:text]; }                 // no auto-hide
}
@end

// Registered at load: passive observer only, no UI is built until a status arrives.
__attribute__((constructor)) static void WGIHUD418Install(void) {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserver:[WGIHUD418 shared] selector:@selector(statusChanged:) name:kWGIHUD418Note object:nil];
    }
}
// <<< WGI HUD 0.4.18 END
static void WGISetStatus(NSString *s) {
    if (!s.length) return;
    [[NSUserDefaults standardUserDefaults] setObject:s forKey:kLastStatus];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"com.minis.wechatgif.status" object:nil];
}
static NSString *WGIGetStatus(void) { return WGIGetString(kLastStatus,@"未运行"); }

static void *WGISecurityHandle(void) {
    static void *h; static dispatch_once_t once;
    dispatch_once(&once,^{ h=dlopen("/System/Library/Frameworks/Security.framework/Security",RTLD_LAZY|RTLD_LOCAL); });
    return h;
}
static NSString *WGIGetKeyForAccount(NSString *account) {
    void *h=WGISecurityHandle();
    OSStatus (*copyItem)(CFDictionaryRef,CFTypeRef *)=h?dlsym(h,"SecItemCopyMatching"):NULL;
    if (!copyItem) return nil;
    NSDictionary *q=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                      (__bridge id)kSecAttrService:kKeyService,(__bridge id)kSecAttrAccount:account,
                      (__bridge id)kSecReturnData:@YES,(__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitOne};
    CFTypeRef result=NULL;
    if (copyItem((__bridge CFDictionaryRef)q,&result)!=errSecSuccess || !result) return nil;
    NSData *d=CFBridgingRelease(result);
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}
static BOOL WGISetKeyForAccount(NSString *account,NSString *key) {
    void *h=WGISecurityHandle();
    OSStatus (*addItem)(CFDictionaryRef,CFTypeRef *)=h?dlsym(h,"SecItemAdd"):NULL;
    OSStatus (*updateItem)(CFDictionaryRef,CFDictionaryRef)=h?dlsym(h,"SecItemUpdate"):NULL;
    OSStatus (*deleteItem)(CFDictionaryRef)=h?dlsym(h,"SecItemDelete"):NULL;
    if (!addItem || !updateItem || !deleteItem) return NO;
    NSDictionary *identity=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                              (__bridge id)kSecAttrService:kKeyService,(__bridge id)kSecAttrAccount:account};
    if (!key.length) { OSStatus s=deleteItem((__bridge CFDictionaryRef)identity); return s==errSecSuccess || s==errSecItemNotFound; }
    NSMutableDictionary *q=[identity mutableCopy];
    q[(__bridge id)kSecValueData]=[key dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible]=(__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus s=addItem((__bridge CFDictionaryRef)q,NULL);
    if (s==errSecDuplicateItem) s=updateItem((__bridge CFDictionaryRef)identity,(__bridge CFDictionaryRef)@{(__bridge id)kSecValueData:q[(__bridge id)kSecValueData]});
    return s==errSecSuccess;
}
static NSString *WGIGetApiKey(void) { return WGIGetKeyForAccount(kKeyAccount); }

static BOOL WGISetApiKey(NSString *key) { return WGISetKeyForAccount(kKeyAccount,key); }

static NSURL *WGIURLForBase(NSString *base,NSString *path,BOOL removeV1) {
    NSURLComponents *c=[NSURLComponents componentsWithString:base];
    if(!c||![c.scheme.lowercaseString isEqualToString:@"https"]||!c.host.length||c.user.length||c.password.length||c.query.length||c.fragment.length)return nil;
    NSString *p=c.path?:@"";while(p.length&&[p hasSuffix:@"/"])p=[p substringToIndex:p.length-1];
    if(removeV1&&[p.lowercaseString hasSuffix:@"/v1"])p=[p substringToIndex:p.length-3];
    NSString *tail=[path stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];c.path=[NSString stringWithFormat:@"%@/%@",p,tail];return c.URL;
}
static NSURL *WGIURLForPath(NSString *path,BOOL removeV1) {return WGIURLForBase(WGIGetBase(),path,removeV1);}
static NSURL *WGIURLForTask(NSString *base,NSString *taskID) {
    NSURL *url=WGIURLForBase(base,@"api/image-tasks",YES);if(!url)return nil;
    NSURLComponents *c=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];c.queryItems=@[[NSURLQueryItem queryItemWithName:@"ids" value:taskID]];return c.URL;
}
// Standard OpenAI-compatible routing. A bare host is normalized to /v1; an
// existing /v1 or a custom proxy prefix is preserved exactly once.
static NSURL *WGIURLForStandardBase(NSString *base) {
    NSURLComponents *c=[NSURLComponents componentsWithString:base];
    if(!c||![c.scheme.lowercaseString isEqualToString:@"https"]||!c.host.length||c.user.length||c.password.length||c.query.length||c.fragment.length)return nil;
    NSString *p=c.path?:@""; while(p.length&&[p hasSuffix:@"/"])p=[p substringToIndex:p.length-1];
    if(!p.length)p=@"/v1";
    c.path=[NSString stringWithFormat:@"%@/images/generations",p];
    return c.URL;
}
static BOOL WGIValidSize(NSString *s) {
    if ([s.lowercaseString isEqualToString:@"auto"]) return YES;
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:@"^[0-9]{2,5}x[0-9]{2,5}$" options:0 error:nil];
    return [re numberOfMatchesInString:s options:0 range:NSMakeRange(0,s.length)]==1;
}

// Snapshot only in memory. Never serialize the whole job: apiKey is not a request-body field.
static NSDictionary *WGISnapshotJob(NSString *prompt,NSString *clientID,NSString **why) {
    NSString *key=WGIGetApiKey();
    if(!key.length){if(why)*why=@"请先配置模型 API Key。";return nil;}
    NSString *base=WGIGetBase();
    NSURL *tasksURL=WGIURLForBase(base,@"api/image-tasks/generations",YES);
    NSURL *standardURL=WGIURLForStandardBase(base);
    if(!tasksURL||!standardURL){if(why)*why=@"模型 API Base URL 不是有效 HTTPS 地址。";return nil;}
    NSString *format=WGIGetOutputFormat(), *model=WGIGetModel();
    if(![@[@"gif",@"png",@"transparent"] containsObject:format]){if(why)*why=@"输出格式无效，请重新选择。";return nil;}
    if(!WGIValidSize(WGIGetSize())||![@[@"1K",@"2K",@"4K"] containsObject:WGIGetResolution()]||![@[@"low",@"medium",@"high",@"auto"] containsObject:WGIGetQuality()]){if(why)*why=@"模型接口尺寸、清晰度或画质设置无效，请重新选择。";return nil;}

    // Legacy tasks request: preserve its historical model/GIF/transparent constraints.
    NSMutableDictionary *tasksBody=[NSMutableDictionary dictionaryWithDictionary:@{@"prompt":prompt, @"client_task_id":clientID, @"model":model, @"size":WGIGetSize(), @"resolution":WGIGetResolution(), @"quality":WGIGetQuality()}];
    NSString *mode=WGIGetAPIMode();
    if([mode isEqualToString:@"tasks"]&&[format isEqualToString:@"gif"]&&!WGIModelSupportsGIF(model)){if(why)*why=@"GIF 仅支持 gpt-image-2.6 / -flare / -sunburst；请切换模型或选择静态图。";return nil;}
    if([mode isEqualToString:@"tasks"]&&[format isEqualToString:@"transparent"]&&![@[@"gpt-image-2.5",@"gpt-image-2.6"] containsObject:model]){if(why)*why=@"透明底仅支持 gpt-image-2.5 或 gpt-image-2.6。";return nil;}
    // Empty frame text means "keep the upstream default" (9 on current 2.6 models).
    NSString *frameText=WGIGetGIFFrames(); NSNumber *frameCount=nil;
    if([format isEqualToString:@"gif"]&&frameText.length){
        frameCount=WGIFrameCountValue(frameText);
        if(!frameCount){if(why)*why=@"GIF 帧数须为 2–16 之间的整数。";return nil;}
    }
    if([format isEqualToString:@"gif"]){tasksBody[@"output_format"]=@"gif";if(frameCount)tasksBody[@"frame_count"]=frameCount;}
    else if([format isEqualToString:@"transparent"])tasksBody[@"background"]=@"transparent";

    // Standard body deliberately has no task-only fields. GIF is an optional
    // upstream extension; the response is still required to be a real GIF.
    NSMutableDictionary *standardBody=[NSMutableDictionary dictionaryWithDictionary:@{@"prompt":prompt, @"model":model, @"size":WGIGetSize(), @"quality":WGIGetQuality(), @"n":@1}];
    if([format isEqualToString:@"transparent"])standardBody[@"background"]=@"transparent";
    if([format isEqualToString:@"gif"]){standardBody[@"output_format"]=@"gif";if(frameCount)standardBody[@"frame_count"]=frameCount;}

    NSString *endpoint=[mode isEqualToString:@"openai"]?standardURL.absoluteString:tasksURL.absoluteString;
    NSDictionary *body=[mode isEqualToString:@"openai"]?standardBody:tasksBody;
    return @{@"mode":mode, @"base":base, @"endpoint":endpoint,
             @"tasksEndpoint":tasksURL.absoluteString, @"standardEndpoint":standardURL.absoluteString,
             @"apiKey":[key copy], @"format":format, @"fileID":clientID,
             @"body":[body copy], @"tasksBody":[tasksBody copy], @"standardBody":[standardBody copy]};
}

static NSMutableSet *gActiveChats;
static id gMsgMgr;  // captured from our own hook receiver: the real CMessageMgr instance
static IMP gOrigSettingsReload;
static void WGIReleaseChat(NSString *chat,NSString *status,NSString *error);
static void WGIShowAlert(NSString *title,NSString *message);
static BOOL WGIHasTrigger(NSString *text);
static id WGIKVC(id obj,NSString *key);
static BOOL WGITryMessage(id wrap,const char *path);
static BOOL WGIHookMethod(Class cls,SEL sel,IMP replacement,IMP *original);
static BOOL WGIInsertSettingsRow(id self);
static void WGISettingsReload(id self,SEL cmd);

static NSString *WGIOptionTitle(NSArray *options,NSString *value) {
    for(NSDictionary *o in options) if([o[@"value"] isEqual:value]) return o[@"title"];
    return value?:@"";
}
// >>> WGI MODEL PICKER 0.4.13-models-r1 BEGIN
// Settings-only addition. No hooks, generation parameters, defaults or key writes.
static const NSUInteger kWGIModels413MaxBytes = 2 * 1024 * 1024;

@interface WGIModelPickerController413 : UITableViewController <UISearchResultsUpdating, NSURLSessionDataDelegate>
@property(nonatomic,copy) void (^didChooseModel)(void);
@property(nonatomic,copy) NSArray<NSString *> *models;
@property(nonatomic,copy) NSArray<NSString *> *visibleModels;
@property(nonatomic,copy) NSString *notice;
@property(nonatomic,copy) NSString *sourceBase;
@property(nonatomic,strong) NSURLSession *modelSession;
@property(nonatomic,strong) NSURLSessionDataTask *modelTask;
@property(nonatomic,strong) NSMutableData *modelData;
@end

@implementation WGIModelPickerController413
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"获取并选择模型";
    self.tableView.backgroundColor=UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=52;
    self.models=@[]; self.visibleModels=@[];
    UISearchController *search=[[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater=self;
    search.obscuresBackgroundDuringPresentation=NO;
    search.searchBar.placeholder=@"搜索模型名称";
    self.navigationItem.searchController=search;
    self.navigationItem.hidesSearchBarWhenScrolling=NO;
    self.definesPresentationContext=YES;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"刷新" style:UIBarButtonItemStylePlain target:self action:@selector(fetchModels)];
    [self fetchModels];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if(self.isMovingFromParentViewController || self.navigationController.isBeingDismissed || !self.navigationController) {
        NSURLSession *session=self.modelSession;
        self.modelTask=nil; self.modelSession=nil;
        [session invalidateAndCancel];
        self.modelData=nil;
    }
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query=[searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!query.length) self.visibleModels=self.models?:@[];
    else {
        NSMutableArray *matches=[NSMutableArray new];
        for(NSString *model in self.models) if([model rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound) [matches addObject:model];
        self.visibleModels=matches;
    }
    [self.tableView reloadData];
}
- (void)finishModels:(NSArray<NSString *> *)models message:(NSString *)message {
    NSURLSession *session=self.modelSession;
    self.modelTask=nil; self.modelSession=nil; self.modelData=nil;
    [session invalidateAndCancel];
    self.models=models?:@[];
    self.notice=message;
    self.navigationItem.rightBarButtonItem.enabled=YES;
    [self updateSearchResultsForSearchController:self.navigationItem.searchController];
}
- (void)fetchModels {
    if(self.modelTask)return;
    NSString *key=WGIGetApiKey();
    NSString *base=[WGIGetBase() copy];
    NSURL *url=WGIURLForBase(base,@"models",NO);
    if(!key.length || !url) {
        [self finishModels:nil message:@"请返回设置页，先填写有效的 HTTPS Base URL 和模型 API Key。原模型不变。"];
        return;
    }
    self.sourceBase=base;
    self.models=@[]; self.visibleModels=@[];
    self.notice=@"正在获取模型列表…";
    self.modelData=[NSMutableData new];
    self.navigationItem.rightBarButtonItem.enabled=NO;
    [self.tableView reloadData];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    request.HTTPMethod=@"GET";
    request.HTTPShouldHandleCookies=NO;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSessionConfiguration *config=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.URLCache=nil; config.HTTPCookieStorage=nil; config.URLCredentialStorage=nil;
    config.HTTPShouldSetCookies=NO;
    config.timeoutIntervalForRequest=30; config.timeoutIntervalForResource=45;
    self.modelSession=[NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue];
    self.modelTask=[self.modelSession dataTaskWithRequest:request];
    [self.modelTask resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    (void)response; (void)request;
    // Never follow a redirected model request or forward its Authorization header.
    completionHandler(nil);
    if(session==self.modelSession && task==self.modelTask) [self finishModels:nil message:@"模型接口发生重定向，已停止请求。请核对 Base URL；原模型不变。"];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if(session!=self.modelSession || task!=self.modelTask) { completionHandler(NSURLSessionResponseCancel); return; }
    NSInteger code=[response isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)response).statusCode:0;
    NSString *message=nil;
    if(code==401 || code==403) message=@"模型接口鉴权失败，请核对 API Key 及模型列表权限。原模型不变。";
    else if(code==404) message=@"未找到模型列表接口（Base URL 后追加 /models）。请核对 Base URL；仍可返回手动填写模型。";
    else if(code!=200) message=[NSString stringWithFormat:@"获取模型失败：HTTP %ld。原模型不变，可返回手动填写。",(long)code];
    else if(response.expectedContentLength>(long long)kWGIModels413MaxBytes) message=@"模型列表超过 2 MiB，已停止下载。原模型不变。";
    if(message) { completionHandler(NSURLSessionResponseCancel); [self finishModels:nil message:message]; return; }
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(session!=self.modelSession || task!=self.modelTask)return;
    if(data.length>kWGIModels413MaxBytes-self.modelData.length) {
        [self finishModels:nil message:@"模型列表超过 2 MiB，已停止下载。原模型不变。"];
        return;
    }
    [self.modelData appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(session!=self.modelSession || task!=self.modelTask)return;
    if(error) {
        NSString *message=(error.code==NSURLErrorTimedOut)?@"获取模型超时，请点刷新重试。原模型不变。":@"获取模型网络失败，请检查连接后刷新。原模型不变。";
        [self finishModels:nil message:message]; return;
    }
    if(![self.sourceBase isEqualToString:WGIGetBase()]) {
        [self finishModels:nil message:@"Base URL 已变化，请刷新后重新选择。原模型不变。"];
        return;
    }
    id root=self.modelData.length?[NSJSONSerialization JSONObjectWithData:self.modelData options:0 error:nil]:nil;
    id entries=nil;
    if([root isKindOfClass:NSDictionary.class]) {
        if(root[@"error"] && root[@"error"]!=NSNull.null) {
            [self finishModels:nil message:@"模型接口返回错误，未更改原模型。请核对地址、密钥或联系接口提供方。"];
            return;
        }
        entries=root[@"data"];
        if(![entries isKindOfClass:NSArray.class])entries=root[@"models"];
    } else if([root isKindOfClass:NSArray.class])entries=root;
    if(![entries isKindOfClass:NSArray.class]) {
        [self finishModels:nil message:@"模型列表格式无法识别，需要 data/models 数组或顶层数组。原模型不变，仍可返回手动填写。"];
        return;
    }
    NSMutableOrderedSet *unique=[NSMutableOrderedSet new];
    for(id entry in entries) {
        id identifier=[entry isKindOfClass:NSDictionary.class]?entry[@"id"]:entry;
        if(![identifier isKindOfClass:NSString.class] || ![identifier length] || [identifier length]>120)continue;
        if([identifier rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound)continue;
        if(![[identifier stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length])continue;
        [unique addObject:identifier];
    }
    NSArray *models=[[unique array] sortedArrayUsingSelector:@selector(compare:)];
    NSString *message=models.count?[NSString stringWithFormat:@"已获取 %lu 个模型。",(unsigned long)models.count]:@"接口未返回有效可选模型。原模型不变，仍可返回手动填写。";
    if([root isKindOfClass:NSDictionary.class] && [root[@"has_more"] isKindOfClass:NSNumber.class] && [root[@"has_more"] boolValue])message=[message stringByAppendingString:@"接口提示还有后续分页；本页仅显示此次响应，其他模型可手动填写。"];
    [self finishModels:models message:message];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { (void)tableView; return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { (void)tableView; (void)section; return self.visibleModels.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return [NSString stringWithFormat:@"当前模型：%@",WGIGetModel()];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView; (void)section;
    NSString *message=self.notice?:@"";
    if(self.models.count && !self.visibleModels.count)message=[message stringByAppendingString:@"没有匹配当前搜索的模型。"];
    return [message stringByAppendingString:@"\n点选即保存，仅更改模型名；不改尺寸、画质、输出格式或其他配置。列表中的模型不一定支持所选生图接口；tasks 模式沿用原有 GIF / 透明底限制，标准模式由上游能力决定。返回设置页仍可手动填写模型。"];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"WGIModel413"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"WGIModel413"];
    NSString *model=self.visibleModels[path.row];
    cell.textLabel.text=model; cell.textLabel.numberOfLines=0;
    cell.textLabel.textColor=UIColor.labelColor;
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;
    cell.accessoryType=[model isEqualToString:WGIGetModel()]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if(self.modelTask || (NSUInteger)path.row>=self.visibleModels.count)return;
    if(![self.sourceBase isEqualToString:WGIGetBase()]) {
        [self finishModels:nil message:@"Base URL 已变化，请刷新后重新选择。原模型不变。"];
        return;
    }
    NSString *model=self.visibleModels[path.row];
    [[NSUserDefaults standardUserDefaults] setObject:model forKey:kModel];
    if(self.didChooseModel)self.didChooseModel();
    self.navigationItem.searchController.active=NO;
    [self.navigationController popViewControllerAnimated:YES];
}
@end
// <<< WGI MODEL PICKER 0.4.13-models-r1 END

static NSInteger WGIManualSettingsRow(NSInteger visible) {
    static const NSInteger rows[]={0,2,3,4,5,12,6,7,8,9,10,11};
    return rows[visible];
}
@interface WGISettingsController412 : UIViewController <UITableViewDataSource,UITableViewDelegate>
@property(nonatomic,strong) UITableView *table;
@end
@implementation WGISettingsController412
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=@"AI绘图"; self.view.backgroundColor=UIColor.systemGroupedBackgroundColor;
    self.table=[[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.table.dataSource=self; self.table.delegate=self; [self.view addSubview:self.table];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(statusChanged) name:@"com.minis.wechatgif.status" object:nil];

}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)statusChanged { [self.table reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section==0?12:3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section==0?@"生成设置（/生图流程保留）":@"密钥与状态"; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if(section!=0)return @"AI绘图 0.4.18 · 三模式、GIF 帧数与带读秒的阶段状态；旧 api-key 钥匙串项目沿用。";
    return @"自动识别先走 tasks；仅遇明确路由不存在/方法不支持时切换一次标准接口。标准接口使用 /v1/images/generations。GIF 帧数可调范围 2–16（默认跟随服务端，通常 9）；仅对 GIF 生效，须返回真 GIF。已开始的任务继续使用提交时的快照。";
}
- (NSString *)valueForRow:(NSInteger)row {
    switch(row) {
        case 2:{NSString *base=WGIGetBase();return base.length?base:@"未设置";}
        case 3:return WGIGetApiKey().length?@"已单独保存到钥匙串":@"未设置";
        case 4:return WGIAPIModeTitle(WGIGetAPIMode());
        case 5:return WGIGetModel(); case 6:return WGIGetPrefix();
        case 7:return WGIOptionTitle(WGIModelSizeOptions(),WGIGetSize());
        case 8:return WGIGetResolution();
        case 9:return WGIGetQuality();
        case 10:return ([WGIGetOutputFormat() isEqualToString:@"gif"]?[NSString stringWithFormat:@"GIF · %@ 帧循环",WGIGetGIFFrames().length?WGIGetGIFFrames():@"9（默认）"]:([WGIGetOutputFormat() isEqualToString:@"transparent"]?@"透明底 PNG":@"静态图 · 服务端默认格式"));
        case 11:return WGIGetGIFFrames().length?[NSString stringWithFormat:@"%@ 帧",WGIGetGIFFrames()]:@"跟随服务端（9 帧）";
        default:return @"";
    }
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)p {
    NSInteger row=p.section==0?WGIManualSettingsRow(p.row):p.row; UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor; cell.textLabel.textColor=UIColor.labelColor; cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;
    if (p.section==0) {
        NSArray *titles=@[@"启用前缀触发",@"",@"手动模型 API Base URL",@"模型 API Key",@"接口接入模式",@"模型",@"触发前缀",@"比例 / 尺寸预设",@"清晰度",@"画质",@"输出格式",@"GIF 帧数（2–16）",@"获取模型并选择"];
        cell.textLabel.text=titles[row]; cell.detailTextLabel.text=[self valueForRow:row];
        if(row==0){UISwitch *sw=[[UISwitch alloc] init];sw.on=WGIIsEnabled();[sw addTarget:self action:@selector(enableChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=sw;cell.selectionStyle=UITableViewCellSelectionStyleNone;}
        else if(row==2||row==3||row==4||row==5||row==6||row==7||row>=8) cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else {
        NSArray *titles=@[@"查询模型 API 积分余额",@"清除模型 API Key",@"最近状态"];
        cell.textLabel.text=titles[row];
        if(row==2){cell.detailTextLabel.text=WGIGetStatus();cell.selectionStyle=UITableViewCellSelectionStyleNone;}
        else cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}
- (void)enableChanged:(UISwitch *)sender {
    if(!sender.on){[[NSUserDefaults standardUserDefaults] setBool:NO forKey:kEnabled];return;} sender.on=NO;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"启用AI绘图？" message:@"发送触发前缀后，提示词会发送到当前选择的图片 API。生成可能消耗积分；结果会发送到触发时的聊天。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"启用" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[[NSUserDefaults standardUserDefaults] setBool:YES forKey:kEnabled];[self.table reloadData];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)showMessage:(NSString *)message title:(NSString *)title { UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];[self presentViewController:a animated:YES completion:nil]; }
- (void)presentOptions:(NSArray *)options title:(NSString *)title key:(NSString *)key current:(NSString *)current {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for(NSDictionary *o in options){NSString *v=o[@"value"],*label=o[@"title"];if([v isEqual:current])label=[label stringByAppendingString:@" ✓"];
        [a addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[[NSUserDefaults standardUserDefaults] setObject:v forKey:key];[self.table reloadData];}]];}
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pop=a.popoverPresentationController;if(pop){pop.sourceView=self.table;pop.sourceRect=CGRectMake(self.table.bounds.size.width/2,self.table.contentOffset.y+120,1,1);}
    [self presentViewController:a animated:YES completion:nil];
}
- (void)chooseSize {
    NSArray *opts=WGIModelSizeOptions(); NSString *key=kSize; NSString *current=WGIGetSize();
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"比例与尺寸预设" message:@"预设来自 API 文档；像素尺寸与清晰度档可分开选择。" preferredStyle:UIAlertControllerStyleActionSheet];
    for(NSDictionary *o in opts){NSString *v=o[@"value"],*label=o[@"title"];if([v isEqual:current])label=[label stringByAppendingString:@" ✓"];
        [a addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[[NSUserDefaults standardUserDefaults] setObject:v forKey:key];[self.table reloadData];}]];}
    [a addAction:[UIAlertAction actionWithTitle:@"自定义尺寸…" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self editCustomSize];}]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pop=a.popoverPresentationController;if(pop){pop.sourceView=self.table;pop.sourceRect=CGRectMake(self.table.bounds.size.width/2,self.table.contentOffset.y+120,1,1);}
    [self presentViewController:a animated:YES completion:nil];
}
- (void)chooseFrames {
    NSString *current=WGIGetGIFFrames();
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"GIF 帧数" message:@"可选 2–16 帧；默认跟随服务端（通常 9 帧）。帧数越多，生成越慢、文件越大。仅对 GIF 输出生效。" preferredStyle:UIAlertControllerStyleActionSheet];
    NSString *autoLabel=current.length?@"跟随服务端默认（9 帧）":@"跟随服务端默认（9 帧） ✓";
    [a addAction:[UIAlertAction actionWithTitle:autoLabel style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[[NSUserDefaults standardUserDefaults] setObject:@"" forKey:kGIFFrames];[self.table reloadData];}]];
    for(NSString *v in @[@"2",@"4",@"6",@"8",@"9",@"10",@"12",@"16"]){
        NSString *label=[NSString stringWithFormat:@"%@ 帧",v];
        if([v isEqualToString:current])label=[label stringByAppendingString:@" ✓"];
        [a addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[[NSUserDefaults standardUserDefaults] setObject:v forKey:kGIFFrames];[self.table reloadData];}]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"自定义帧数（2–16）…" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[self editCustomFrames];});}]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pop=a.popoverPresentationController;if(pop){pop.sourceView=self.table;pop.sourceRect=CGRectMake(self.table.bounds.size.width/2,self.table.contentOffset.y+120,1,1);}
    [self presentViewController:a animated:YES completion:nil];
}
- (void)editCustomFrames {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"自定义 GIF 帧数" message:@"请输入 2–16 之间的整数；留空表示跟随服务端默认。" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=WGIGetGIFFrames();f.clearButtonMode=UITextFieldViewModeWhileEditing;f.keyboardType=UIKeyboardTypeNumberPad;f.placeholder=@"2–16";}];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){NSString *v=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!v.length){[[NSUserDefaults standardUserDefaults] setObject:@"" forKey:kGIFFrames];[self.table reloadData];return;}if(!WGIValidFrameCount(v)){[self showMessage:@"帧数须为 2–16 之间的整数。" title:@"参数无效"];return;}[[NSUserDefaults standardUserDefaults] setObject:v forKey:kGIFFrames];[self.table reloadData];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)editCustomSize {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"自定义尺寸" message:@"填写宽x高，例如 1920x1080；也可填 auto。" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=WGIGetSize();f.clearButtonMode=UITextFieldViewModeWhileEditing;f.keyboardType=UIKeyboardTypeNumbersAndPunctuation;}];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){NSString *v=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!WGIValidSize(v)){[self showMessage:@"尺寸须为宽x高数字，或 auto。" title:@"参数无效"];return;}[[NSUserDefaults standardUserDefaults] setObject:v forKey:kSize];[self.table reloadData];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)editTextRow:(NSInteger)row {
    NSString *title=@"",*key=nil,*current=@"";BOOL secure=NO;
    switch(row){case 2:title=@"手动模型 API Base URL";key=kBaseURL;current=WGIGetBase();break;case 3:title=@"模型 API Key";secure=YES;break;case 5:title=@"模型";key=kModel;current=WGIGetModel();break;case 6:title=@"触发前缀";key=kPrefix;current=WGIGetPrefix();break;default:return;}
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:(row==3?@"此密钥单独保存到本机钥匙串，不写入偏好文件或日志。":nil) preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=current;f.clearButtonMode=UITextFieldViewModeWhileEditing;f.secureTextEntry=secure;f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.autocorrectionType=UITextAutocorrectionTypeNo;if(secure)f.placeholder=@"手动输入 API Key（留空不修改）";}];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){NSString *v=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(row==3){if(v.length&&!WGISetApiKey(v)){[self showMessage:@"钥匙串保存失败。" title:@"保存失败"];return;}}
        else if(row==2){NSURLComponents *c=[NSURLComponents componentsWithString:v];if(![c.scheme.lowercaseString isEqualToString:@"https"]||!c.host.length||c.user.length||c.password.length||c.query.length||c.fragment.length){[self showMessage:@"请输入有效 HTTPS Base URL。" title:@"URL 无效"];return;}while([v hasSuffix:@"/"])v=[v substringToIndex:v.length-1];[[NSUserDefaults standardUserDefaults] setObject:v forKey:key];}
        else if(row==5){if(!v.length||v.length>120){[self showMessage:@"请输入有效模型名。" title:@"参数无效"];return;}[[NSUserDefaults standardUserDefaults] setObject:v forKey:key];}
        else {if(!v.length||v.length>120||[v rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound){[self showMessage:@"前缀请设置为不含空格的短标记，例如 #gif。" title:@"参数无效"];return;}[[NSUserDefaults standardUserDefaults] setObject:v forKey:key];}
        [self.table reloadData];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)clearKeyForAccount:(NSString *)account title:(NSString *)title {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:@"只删除所选接口自己的钥匙串密钥，不影响另一接口。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"清除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){BOOL ok=WGISetKeyForAccount(account,@"");if(!ok)[self showMessage:@"删除钥匙串项目失败。" title:@"操作失败"];[self.table reloadData];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)chooseModelFromAPI {
    WGIModelPickerController413 *picker=[[WGIModelPickerController413 alloc] initWithStyle:UITableViewStyleInsetGrouped];
    __weak WGISettingsController412 *weakSelf=self;
    picker.didChooseModel=^{ [weakSelf.table reloadData]; };
    [self.navigationController pushViewController:picker animated:YES];
}
- (void)checkBalance {
    NSString *key=WGIGetApiKey();NSURL *url=WGIURLForPath(@"balance",NO);if(!key.length||!url){[self showMessage:@"先设置模型 API 的 HTTPS Base URL 与 API Key。" title:@"无法查询"];return;}
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];[r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *d,NSURLResponse *resp,NSError *err){NSInteger code=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)resp).statusCode:0;NSString *msg=nil;if(err)msg=@"网络请求失败，请检查连接。";else if(code!=200)msg=[NSString stringWithFormat:@"余额接口返回 HTTP %ld。",(long)code];else{id o=d.length?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil;id b=[o isKindOfClass:NSDictionary.class]?o[@"balance"]:nil;msg=b?[NSString stringWithFormat:@"当前余额：%@ 积分。",b]:@"响应中没有 balance 字段。";}dispatch_async(dispatch_get_main_queue(),^{[self showMessage:msg title:@"模型 API 积分余额"];});}];[t resume];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tableView deselectRowAtIndexPath:p animated:YES];
    NSInteger row=p.section==0?WGIManualSettingsRow(p.row):p.row;
    if(p.section==0){switch(row){case 4:[self presentOptions:@[@{@"title":@"自动识别",@"value":@"auto"},@{@"title":@"手动 tasks 异步",@"value":@"tasks"},@{@"title":@"手动 OpenAI 标准同步",@"value":@"openai"}] title:@"接口接入模式" key:kAPIMode current:WGIGetAPIMode()];break;case 11:[self chooseFrames];break;case 12:[self chooseModelFromAPI];break;case 2:case 3:case 5:case 6:[self editTextRow:row];break;case 7:[self chooseSize];break;case 8:[self presentOptions:@[@{@"title":@"1K",@"value":@"1K"},@{@"title":@"2K",@"value":@"2K"},@{@"title":@"4K",@"value":@"4K"}] title:@"清晰度档" key:kResolution current:WGIGetResolution()];break;case 9:[self presentOptions:@[@{@"title":@"low",@"value":@"low"},@{@"title":@"medium",@"value":@"medium"},@{@"title":@"high",@"value":@"high"},@{@"title":@"auto",@"value":@"auto"}] title:@"画质" key:kQuality current:WGIGetQuality()];break;case 10:[self presentOptions:@[@{@"title":@"静态图 · 服务端默认格式",@"value":@"png"},@{@"title":@"GIF · 动图循环",@"value":@"gif"},@{@"title":@"透明底 PNG",@"value":@"transparent"}] title:@"输出格式" key:kOutputFormat current:WGIGetOutputFormat()];break;default:break;}return;}
    if(p.row==0)[self checkBalance];else if(p.row==1)[self clearKeyForAccount:kKeyAccount title:@"清除模型 API Key？"];;
}
@end

static id WGIGetIvar(id object,const char *name) {
    for (Class c=object_getClass(object); c; c=class_getSuperclass(c)) {
        Ivar iv=class_getInstanceVariable(c,name);
        if (iv) return object_getIvar(object,iv);
    }
    return nil;
}
static UIViewController *WGITopController(void) {
    UIApplication *app=UIApplication.sharedApplication; UIWindow *window=nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) { window=w; break; }
        if (window) break;
    }
    if (!window) { /* diagnostic build avoids deprecated keyWindow fallback */ }
    UIViewController *vc=window.rootViewController;
    while (vc) {
        if (vc.presentedViewController) { vc=vc.presentedViewController; continue; }
        if ([vc isKindOfClass:UINavigationController.class]) { vc=((UINavigationController *)vc).visibleViewController; continue; }
        if ([vc isKindOfClass:UITabBarController.class]) { vc=((UITabBarController *)vc).selectedViewController; continue; }
        break;
    }
    return vc;
}
static void WGIShowAlert(NSString *title,NSString *message) {
    dispatch_async(dispatch_get_main_queue(),^{
        UIViewController *vc=WGITopController(); if (!vc || vc.presentedViewController) return;
        UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
    });
}
static void WGIReleaseChat(NSString *chat,NSString *status,NSString *error) {
    dispatch_async(dispatch_get_main_queue(),^{
        @synchronized(gActiveChats) { [gActiveChats removeObject:chat ?: @""]; }
        WGISetStatus(status ?: @"完成");
        if (error.length) WGIShowAlert(@"AI绘图",error);
    });
}
static BOOL WGIHasTrigger(NSString *text) {
    NSString *prefix=WGIGetPrefix();
    if (![text isKindOfClass:NSString.class] || !prefix.length || ![text hasPrefix:prefix]) return NO;
    if (text.length==prefix.length) return YES;
    unichar c=[text characterAtIndex:prefix.length];
    return [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c] || c==':' || c==0xff1a || c=='/' || c=='-';
}
static BOOL WGIHookMethod(Class cls,SEL sel,IMP replacement,IMP *original) {
    Method m=class_getInstanceMethod(cls,sel); if (!m) return NO;
    IMP old=method_getImplementation(m); if (!old || old==replacement) return NO;
    unsigned int count=0; Method *methods=class_copyMethodList(cls,&count); BOOL local=NO;
    for (unsigned int i=0;i<count;i++) if (method_getName(methods[i])==sel) { local=YES; break; }
    free(methods);
    if (!local) {
        if (!class_addMethod(cls,sel,replacement,method_getTypeEncoding(m))) return NO;
        *original=old; return YES;
    }
    *original=method_setImplementation(m,replacement);
    return *original!=NULL;
}
static UIViewController *WGITopViewController(void) {
    // Call UIKit directly: this host's respondsToSelector: is not trustworthy.
    Class appCls=NSClassFromString(@"UIApplication");
    id app=appCls?((id(*)(id,SEL))objc_msgSend)(appCls,@selector(sharedApplication)):nil;
    id root=app?((id(*)(id,SEL))objc_msgSend)(app,NSSelectorFromString(@"keyWindow")):nil;
    if (root) root=((id(*)(id,SEL))objc_msgSend)(root,NSSelectorFromString(@"rootViewController"));
    UIViewController *cur=[root isKindOfClass:UIViewController.class]?root:nil;
    Class navCls=NSClassFromString(@"UINavigationController");
    for (int i=0;i<8&&cur;i++) {
        id presented=((id(*)(id,SEL))objc_msgSend)(cur,NSSelectorFromString(@"presentedViewController"));
        if (![presented isKindOfClass:UIViewController.class]) break;
        cur=presented;
    }
    for (int i=0;i<8&&cur&&navCls;i++) {
        if (![cur isKindOfClass:navCls]) break;
        id top=((id(*)(id,SEL))objc_msgSend)(cur,NSSelectorFromString(@"topViewController"));
        if (![top isKindOfClass:UIViewController.class]) break;
        cur=top;
    }
    return cur;
}
@interface WGITarget : NSObject
+ (instancetype)shared;
- (void)wgiOpenGifSettings;
@end
@implementation WGITarget
+ (instancetype)shared { static WGITarget *s; static dispatch_once_t once; dispatch_once(&once,^{ s=[WGITarget new]; }); return s; }
// Own override: answers for our selector even if the host replaced NSObject's implementation.
- (BOOL)respondsToSelector:(SEL)sel {
    if (sel==@selector(wgiOpenGifSettings)) { (void)0; return YES; }
    return [super respondsToSelector:sel];
}
- (void)wgiOpenGifSettings {

    UIViewController *host=WGITopViewController();

    if (!host) { (void)0; return; }
    WGISettingsController412 *vc=[WGISettingsController412 new];
    id n=((id(*)(id,SEL))objc_msgSend)(host,NSSelectorFromString(@"navigationController"));
    Class navCls=NSClassFromString(@"UINavigationController");
    if (navCls && [n isKindOfClass:navCls]) {
        ((void(*)(id,SEL,id,BOOL))objc_msgSend)(n,@selector(pushViewController:animated:),vc,YES);

    } else {
        UINavigationController *wrap=[[UINavigationController alloc] initWithRootViewController:vc];
        ((void(*)(id,SEL,id,BOOL,id))objc_msgSend)(host,@selector(presentViewController:animated:completion:),wrap,YES,nil);

    }
}
@end
static void WGISettingsOpenCompat(id self,SEL cmd) { (void)self;(void)cmd; [[WGITarget shared] wgiOpenGifSettings]; }
static BOOL WGIInsertSettingsRow(id self) {
    Class owner=object_getClass(self); SEL open=NSSelectorFromString(@"wgi_openGifSettings");


    // 0.1.4 evidence: method exists, argc=2, yet [self respondsToSelector:] returned 0.


    BOOL added=class_addMethod(owner,open,(IMP)WGISettingsOpenCompat,"v@:");


    if (!added) class_replaceMethod(owner,open,(IMP)WGISettingsOpenCompat,"v@:");
    Method action=class_getInstanceMethod(owner,open);


    // Real gate: dispatch through our own object, whose respondsToSelector: we control.
    SEL action_sel=@selector(wgiOpenGifSettings);
    id target=[WGITarget shared];
    Method ownMethod=class_getInstanceMethod(object_getClass(target),action_sel);
    BOOL ownResponds=[target respondsToSelector:action_sel];


    BOOL actionReady=ownMethod!=NULL && ownResponds;

    if (!actionReady) return NO;
    id info=nil;
    @try { info=[self valueForKey:@"m_tableViewInfo"]; } @catch (__unused NSException *e) {}
    if (!info) { @try { info=[self valueForKey:@"m_tableViewMgr"]; } @catch (__unused NSException *e) {} }
    if (!info) info=WGIGetIvar(self,"m_tableViewInfo") ?: WGIGetIvar(self,"m_tableViewMgr");

    if (!info) return NO;
    Class sectionClass=NSClassFromString(@"WCTableViewSectionManager");
    Class cellClass=NSClassFromString(@"WCTableViewCellManager");
    SEL makeSection=NSSelectorFromString(@"sectionInfoDefaut");
    SEL makeCell=NSSelectorFromString(@"normalCellForSel:target:title:");
    SEL addCell=NSSelectorFromString(@"addCell:"), insert=NSSelectorFromString(@"insertSection:At:");
    // Runtime lookups, not -respondsToSelector: (which this host answers unreliably).
    BOOL apiReady=sectionClass && cellClass
        && class_getInstanceMethod(object_getClass(sectionClass),makeSection)
        && class_getInstanceMethod(object_getClass(cellClass),makeCell)
        && class_getInstanceMethod(object_getClass(info),insert);

    if (!apiReady) return NO;
    id cell=((id(*)(id,SEL,SEL,id,id))objc_msgSend)(cellClass,makeCell,action_sel,target,@"AI绘图");

    id section=((id(*)(id,SEL))objc_msgSend)(sectionClass,makeSection);


    if (!cell || !section || !class_getInstanceMethod(object_getClass(section),addCell)) return NO;
    ((void(*)(id,SEL,id))objc_msgSend)(section,addCell,cell);
    ((void(*)(id,SEL,id,unsigned int))objc_msgSend)(info,insert,section,0);

    SEL getTable=NSSelectorFromString(@"getTableView");
    if (class_getInstanceMethod(object_getClass(info),getTable)) {
        id table=((id(*)(id,SEL))objc_msgSend)(info,getTable);
        BOOL reloadReady=table && class_getInstanceMethod(object_getClass(table),@selector(reloadData));

        if (reloadReady) ((void(*)(id,SEL))objc_msgSend)(table,@selector(reloadData));
    } else (void)0;

    return YES;
}
static void WGISettingsReload(id self,SEL cmd) {

    if (gOrigSettingsReload) { (void)0; ((void(*)(id,SEL))gOrigSettingsReload)(self,cmd); (void)0; }
    static char insertedKey;
    BOOL marked=objc_getAssociatedObject(self,&insertedKey)!=nil;

    if (marked) { (void)0; return; }
    BOOL ok=WGIInsertSettingsRow(self);

    if (ok) objc_setAssociatedObject(self,&insertedKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSString *WGIErrorText(NSData *data,NSString *fallback) {
    id obj=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    id v=[obj isKindOfClass:NSDictionary.class]?(obj[@"detail"]?:obj[@"error"]):nil;
    if([v isKindOfClass:NSDictionary.class])v=v[@"message"]?:v[@"detail"];
    if(![v isKindOfClass:NSString.class]||![(NSString *)v length])return fallback?:@"请求失败。";
    NSString *s=[(NSString *)v stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return s.length>240?[[s substringToIndex:240] stringByAppendingString:@"…"]:s;
}
static BOOL WGILooksLikeImage(NSData *d);
static BOOL WGIIsGif(NSData *d) { if(d.length<6)return NO;const unsigned char *b=d.bytes;return !memcmp(b,"GIF87a",6)||!memcmp(b,"GIF89a",6); }

static BOOL WGITryImageWrap(Class cls,NSString *to,NSData *gif,UIImage *preview,id *out) {
    if (!cls) return NO;
    SEL form3=NSSelectorFromString(@"FormImageMsg:withImage:withData:");
    SEL form2=NSSelectorFromString(@"FormImageMsg:withImage:");
    Method m3=class_getInstanceMethod(cls,form3), m2=class_getInstanceMethod(cls,form2);


    if (!m3) return NO;
    id inst=((id(*)(id,SEL))objc_msgSend)(cls,@selector(alloc));
    inst=inst?((id(*)(id,SEL))objc_msgSend)(inst,@selector(init)):nil;

    if (!inst) return NO;
    id wrap=((id(*)(id,SEL,id,id,id))objc_msgSend)(inst,form3,to,preview,gif);

    if (!wrap) return NO;
    *out=wrap; return YES;
}
// 0.3.6 evidence: m_dtImg already held the full GIF (699603 bytes) and the bubble was still static,
// so the cell is not reading m_dtImg for display. Give it a genuinely animated UIImage instead.
static UIImage *WGIMakeAnimatedImage(NSData *gif) {
    CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)gif,NULL);
    if(!src) return nil;
    size_t n=CGImageSourceGetCount(src);
    if(n<2){CFRelease(src);return nil;}
    if(n>60)n=60;
    NSMutableArray *frames=[NSMutableArray arrayWithCapacity:n];
    double total=0;
    for(size_t i=0;i<n;i++){
        CGImageRef img=CGImageSourceCreateImageAtIndex(src,i,NULL);
        if(!img) continue;
        [frames addObject:[UIImage imageWithCGImage:img]];
        CGImageRelease(img);
        NSDictionary *props=(__bridge NSDictionary *)CGImageSourceCopyPropertiesAtIndex(src,i,NULL);
        double delay=0.1;
        id gifDict=props[(__bridge NSString *)kCGImagePropertyGIFDictionary];
        if([gifDict isKindOfClass:NSDictionary.class]){
            id d=gifDict[(__bridge NSString *)kCGImagePropertyGIFUnclampedDelayTime];
            if(!d) d=gifDict[(__bridge NSString *)kCGImagePropertyGIFDelayTime];
            if(d) delay=[d doubleValue];
        }
        if(delay<0.02)delay=0.02;
        total+=delay;
    }
    CFRelease(src);

    if(frames.count<2) return nil;
    return [UIImage animatedImageWithImages:frames duration:total];
}
// 0.3.7 evidence: m_dtImg held the full GIF AND the preview was a real 9-frame animated UIImage,
// yet the bubble stayed static. Neither field drives the bubble, so list the real field names.

static NSString *WGISelfUsrName(void);
// >>> WGI NATIVE EMOTICON SEND 0.4.11 BEGIN
// Runtime-confirmed on 8.0.64.36 (metadata pass, PID 27783):
//   +[CEmoticonMgr emoticonMsgForImageData:errorMsg:] -> id
//   +[CEmoticonMgr genEmoticonMsgForEmoticonWrap:imageData:] -> id
//   -[CMessageMgr AddEmoticonMsg:MsgWrap:] -> void   (NOT BOOL)
// The old build read AddEmoticonMsg's return as BOOL; that was an ABI lie.
// This adapter only feeds a locally downloaded GIF through WeChat's own emoticon
// message factory, then asks WeChat to send that message. Failure never falls back
// to a static type-3 image.
static id WGICEmoticonMgrInstance(void) {
    Class centerCls = NSClassFromString(@"MMServiceCenter");
    Class mgrCls = NSClassFromString(@"CEmoticonMgr");
    if (!centerCls || !mgrCls) return nil;
    SEL service = NSSelectorFromString(@"getService:");
    for (NSString *mk in @[@"defaultCenter", @"sharedCenter", @"sharedInstance"]) {
        SEL sel = NSSelectorFromString(mk);
        if (!class_getInstanceMethod(object_getClass(centerCls), sel)) continue;
        id center = ((id(*)(id,SEL))objc_msgSend)(centerCls, sel);
        if (center && class_getInstanceMethod(object_getClass(center), service)) {
            id mgr = ((id(*)(id,SEL,id))objc_msgSend)(center, service, mgrCls);
            if (mgr) return mgr;
        }
    }
    return nil;
}
// Presence mask only: never the value of a field.

// Returns YES only when the emoticon factory produced a message AND WeChat's send call was made.
static BOOL WGIEmojiNativeSend(NSString *to, NSData *gif, NSString **why) {
    Class mgrCls = NSClassFromString(@"CEmoticonMgr");
    SEL gen = NSSelectorFromString(@"emoticonMsgForImageData:errorMsg:");
    if (!mgrCls || !class_getInstanceMethod(object_getClass(mgrCls), gen)) {

        if (why) *why = @"当前微信没有的表情消息构造接口。";
        return NO;
    }
    id errObj = nil;
    id wrap = nil;
    @try { wrap = ((id(*)(id,SEL,id,id*))objc_msgSend)(mgrCls, gen, gif, (id *)&errObj); }
    @catch (__unused NSException *e) { (void)0; if (why) *why = @"表情消息构造异常。"; return NO; }


    if (!wrap) {
        NSString *msg = nil;
        if ([errObj isKindOfClass:NSString.class]) msg = errObj;
        else if ([errObj isKindOfClass:NSError.class]) msg = [(NSError *)errObj localizedDescription];
        if (why) *why = msg.length ? msg : @"微信无法把这段 GIF 转成表情消息。";
        return NO;
    }
    BOOL accepted = NO;
    @try {
        if (class_getInstanceVariable(object_getClass(wrap), "m_nsToUsr")) { [wrap setValue:to forKey:@"m_nsToUsr"]; accepted = YES; }
        NSString *selfUsr = WGISelfUsrName();
        if (selfUsr && class_getInstanceVariable(object_getClass(wrap), "m_nsFromUsr")) [wrap setValue:selfUsr forKey:@"m_nsFromUsr"];
        if (class_getInstanceVariable(object_getClass(wrap), "m_uiCreateTime")) [wrap setValue:@((unsigned int)[NSDate date].timeIntervalSince1970) forKey:@"m_uiCreateTime"];
    } @catch (__unused NSException *e) { (void)0; }
    if (!accepted) { (void)0; if (why) *why = @"表情消息缺少会话目标字段。"; return NO; }
    Class msgMgrCls = NSClassFromString(@"CMessageMgr");
    SEL send = NSSelectorFromString(@"AddEmoticonMsg:MsgWrap:");
    if (!msgMgrCls || !class_getInstanceMethod(msgMgrCls, send)) {

        if (why) *why = @"当前微信没有表情消息发送接口。";
        return NO;
    }
    id mgr = gMsgMgr;
    if (!mgr || !class_getInstanceMethod(object_getClass(mgr), send)) mgr = WGICEmoticonMgrInstance();
    if (!mgr) { (void)0; if (why) *why = @"没有取到消息管理器。"; return NO; }

    @try {
        // Confirmed signature: void (id, SEL, id chat, id wrap). Never read a return value here.
        ((void(*)(id,SEL,id,id))objc_msgSend)(mgr, send, to, wrap);
    } @catch (__unused NSException *e) { (void)0; if (why) *why = @"表情消息发送异常。"; return NO; }

    if (why) *why = nil;
    return YES;
}
// <<< WGI NATIVE EMOTICON SEND 0.4.11 END
static BOOL WGISendGif(NSString *to,NSData *gif,NSString *path,NSString **why) {
    if(!to.length){(void)0;if(why)*why=@"没有取到聊天对象。";return NO;}
    if(!WGILooksLikeImage(gif)){(void)0;if(why)*why=@"下载到的内容不是图片。";return NO;}

    // Native first: WeChat's own GIF -> emoticon message factory. Failure never falls back to a static type-3 image.
    if(WGIIsGif(gif)) {
        if(WGIEmojiNativeSend(to,gif,why)) {

            return YES;
        }

        // Fail closed: never post a static type-3 image in place of the animation.
        return NO;
    }
    Class weixin=NSClassFromString(@"WeixinContentLogicController");
    Class base=NSClassFromString(@"BaseMsgContentLogicController");
    Class ctxClass=NSClassFromString(@"MMContext"), mgrClass=NSClassFromString(@"CMessageMgr");
    UIImage *preview=WGIMakeAnimatedImage(gif);
    if(!preview) preview=[UIImage imageWithData:gif];


    if(!preview){if(why)*why=@"GIF 无法解码为图片预览。";return NO;}
    id wrap=nil;
    BOOL ok=WGITryImageWrap(weixin,to,gif,preview,&wrap);
    if(!ok) { (void)0; ok=WGITryImageWrap(base,to,gif,preview,&wrap); }
    if(!ok) {
        if(why)*why=@"当前微信版本没有可用的图片消息构造接口。";
        return NO;
    }
    // The bubble renders what the wrap points at. Hand it the real GIF file and any animation flag
    // that this build actually exposes; only touch ivars that exist.
    Class wrapCls=object_getClass(wrap);
    // 0.3.8 field list: the bubble likely draws m_dtThumbnail, not m_dtImg. Give it the GIF too.
    {
        if(WGIIsGif(gif) && class_getInstanceVariable(wrapCls,"m_dtThumbnail")) {
            @try { [wrap setValue:gif forKey:@"m_dtThumbnail"]; (void)0; }
            @catch (__unused NSException *e) { (void)0; }
        }
    }
    if(path.length) {
        for (NSString *key in @[@"m_nsImgPath",@"m_nsMsgImgPath",@"m_nsPath",@"m_nsImgFilePath",@"m_nsOriginImgPath",@"m_nsThumbPath"]) {
            if (!class_getInstanceVariable(wrapCls,key.UTF8String)) continue;
            @try { [wrap setValue:path forKey:key]; (void)0; }
            @catch (__unused NSException *e) { (void)0; }
        }
        for (NSString *key in @[@"m_bIsGif",@"m_bIsAnimated",@"m_bIsEmoji",@"m_bIsGIF"]) {
            if (!class_getInstanceVariable(wrapCls,key.UTF8String)) continue;
            @try { [wrap setValue:@YES forKey:key]; (void)0; }
            @catch (__unused NSException *e) { (void)0; }
        }
    }
    // >>> WGI EXT BEGIN
// 0.3.2 evidence: CMessageWrap exposes no path/gif flag at all (only m_uiImgStatus,
    // m_uiEmojiStatFlag, _m_mediaToEmoji). The picture state must live in the extend info object.
    {

        id ei=class_getInstanceMethod(object_getClass(wrap),NSSelectorFromString(@"m_extendInfoWithMsgType"))
            ? ((id(*)(id,SEL))objc_msgSend)(wrap,NSSelectorFromString(@"m_extendInfoWithMsgType")) : nil;

        if(ei) {
            if(path.length) {
                for (NSString *key in @[@"m_nsImgPath",@"m_nsThumbPath",@"m_nsOriginImgPath",@"m_nsSavedPath",@"m_nsImgKey",@"m_bIsGif",@"m_bIsAnimated",@"m_bIsOriginImage"]) {
                    if(!class_getInstanceVariable(object_getClass(ei),key.UTF8String)) continue;
                    id val=[key hasPrefix:@"m_b"]?@YES:path;
                    @try { [ei setValue:val forKey:key]; (void)0; }
                    @catch (__unused NSException *e) { (void)0; }
                }
            }
        }
    }
    // <<< WGI EXT END
    // NEW in 0.3.4: put the raw GIF bytes into the extend info's m_dtImg and fix the size fields.
    {
        id ei=WGIKVC(wrap,@"m_extendInfoWithMsgType");
        if(ei && WGIIsGif(gif)) {
            if(class_getInstanceVariable(object_getClass(ei),"m_dtImg")) {
                @try { [ei setValue:gif forKey:@"m_dtImg"]; (void)0; }
                @catch (__unused NSException *e) { (void)0; }
            }
            for (NSString *key in @[@"m_uiNormalImgSize",@"m_uiHDImgSize",@"m_uiMsgThumbSize"]) {
                if(!class_getInstanceVariable(object_getClass(ei),key.UTF8String)) continue;
                @try { [ei setValue:@((unsigned int)gif.length) forKey:key]; (void)0; }
                @catch (__unused NSException *e) { (void)0; }
            }
        }
    }
    SEL extSel=NSSelectorFromString(@"m_extendInfoWithMsgType"), setSel=NSSelectorFromString(@"setImage:withData:isOriginImage:");
    id ext=class_getInstanceMethod(object_getClass(wrap),extSel)?((id(*)(id,SEL))objc_msgSend)(wrap,extSel):nil;
    if(ext&&class_getInstanceMethod(object_getClass(ext),setSel))((void(*)(id,SEL,id,id,BOOL))objc_msgSend)(ext,setSel,preview,gif,YES);
    // 0.2.1 evidence: ctx_found=0. activeUserContext is a CLASS method, but class_respondsToSelector
    // checks the instance side. Test the metaclass instead, and keep MMServiceCenter as a second route.
    SEL active=NSSelectorFromString(@"activeUserContext"), service=NSSelectorFromString(@"getService:"), add=NSSelectorFromString(@"AddMsg:MsgWrap:");
    id mgr=nil;
    Class centerCls=NSClassFromString(@"MMServiceCenter");

    if(ctxClass) (void)0;
    for (NSString *name in @[@"defaultCenter",@"sharedCenter",@"sharedInstance"]) {
        SEL mk=NSSelectorFromString(name);
        if(!centerCls||!class_getInstanceMethod(object_getClass(centerCls),mk)) continue;
        id center=((id(*)(id,SEL))objc_msgSend)(centerCls,mk);

        if(center && class_getInstanceMethod(object_getClass(center),service)) {
            mgr=((id(*)(id,SEL,id))objc_msgSend)(center,service,mgrClass);

            if(mgr) break;
        }
    }
    if(!mgr && ctxClass && class_getInstanceMethod(object_getClass(ctxClass),active)) {
        id ctx=((id(*)(id,SEL))objc_msgSend)(ctxClass,active);

        if(ctx && class_getInstanceMethod(object_getClass(ctx),service)) {
            mgr=((id(*)(id,SEL,id))objc_msgSend)(ctx,service,mgrClass);

        }
    }
    if(!mgr && mgrClass) {
        for (NSString *name in @[@"sharedInstance",@"sharedMgr",@"defaultMgr"]) {
            SEL mk=NSSelectorFromString(name);
            if(!class_getInstanceMethod(object_getClass(mgrClass),mk)) continue;
            id cand=((id(*)(id,SEL))objc_msgSend)(mgrClass,mk);

            if(cand && class_getInstanceMethod(object_getClass(cand),add)) { mgr=cand; break; }
        }
    }
    if(gMsgMgr){

        if(class_getInstanceMethod(object_getClass(gMsgMgr),add)) mgr=gMsgMgr;
    }

    if(!mgr||!class_getInstanceMethod(object_getClass(mgr),add)){
        if(why)*why=@"当前微信版本没有可用的图片发送接口。";return NO;
    }


    ((void(*)(id,SEL,id,id))objc_msgSend)(mgr,add,to,wrap); (void)0;
    return YES;
}

static void WGIDownloadGif(NSString *urlString,NSString *to,NSString *taskID,NSDictionary *job);
static void WGIFinishDownload(NSData *data,NSString *to,NSString *taskID,NSDictionary *job);

static void WGIPollTask(NSString *taskID,NSString *to,NSDate *deadline,NSDictionary *job) {
    if([deadline timeIntervalSinceNow]<=0){WGIReleaseChat(to,@"生成超时",@"任务超过 15 分钟仍未完成；可在服务端核对任务状态。");return;}
    NSURL *url=WGIURLForTask(job[@"base"],taskID); NSString *key=job[@"apiKey"];
    if(!url||!key.length){WGIReleaseChat(to,@"配置错误",@"Base URL 或 API Key 无效，请检查生图设置。");return;}
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        NSInteger code=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)resp).statusCode:0;
        if(err||code!=200){if(code==401||code==403){WGIReleaseChat(to,@"查询失败",@"鉴权失败，请检查 API Key。");return;}dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{WGIPollTask(taskID,to,deadline,job);});return;}
        id root=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil; NSArray *items=[root isKindOfClass:NSDictionary.class]?root[@"items"]:nil;
        NSDictionary *item=([items isKindOfClass:NSArray.class]&&[items.firstObject isKindOfClass:NSDictionary.class])?items.firstObject:nil;
        if(!item){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{WGIPollTask(taskID,to,deadline,job);});return;}
        NSString *status=[item[@"status"] isKindOfClass:NSString.class]?[item[@"status"] lowercaseString]:@"";
        if([status isEqualToString:@"success"]){NSArray *payload=item[@"data"];NSString *imageURL=([payload isKindOfClass:NSArray.class]&&[payload.firstObject isKindOfClass:NSDictionary.class])?payload.firstObject[@"url"]:nil;if(![imageURL isKindOfClass:NSString.class]||!imageURL.length){WGIReleaseChat(to,@"结果错误",@"任务成功但没有返回图片下载地址。");return;}WGIDownloadGif(imageURL,to,taskID,job);return;}
        if([status isEqualToString:@"error"]||[status isEqualToString:@"canceled"]){NSData *e=[NSJSONSerialization dataWithJSONObject:item options:0 error:nil];WGIReleaseChat(to,@"生成失败",WGIErrorText(e,@"服务端生成任务失败。"));return;}
        dispatch_async(dispatch_get_main_queue(),^{WGISetStatus([status isEqualToString:@"running"]?@"生成中…":@"排队中…");});
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{WGIPollTask(taskID,to,deadline,job);});
    }];[t resume];
}
static BOOL WGIHasExactTasksRouteError(NSData *data) {
    if(!data.length)return NO;
    NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if(!text.length)return NO;
    return [text rangeOfString:@"Invalid URL (POST /api/image-tasks/generations)" options:NSCaseInsensitiveSearch].location!=NSNotFound;
}
static BOOL WGIResponseContainsModelFailure(NSData *data) {
    if(!data.length)return NO;
    NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if(!text.length)return NO;
    NSString *lower=text.lowercaseString;
    return ([lower rangeOfString:@"model"].location!=NSNotFound &&
            ([lower rangeOfString:@"not found"].location!=NSNotFound ||
             [lower rangeOfString:@"does not exist"].location!=NSNotFound ||
             [lower rangeOfString:@"not exist"].location!=NSNotFound ||
             [lower rangeOfString:@"doesn't exist"].location!=NSNotFound ||
             [lower rangeOfString:@"unsupported"].location!=NSNotFound ||
             [lower rangeOfString:@"unknown model"].location!=NSNotFound ||
             [lower rangeOfString:@"not available"].location!=NSNotFound));
}
static BOOL WGIResponseHasSuccessEvidence(id obj) {
    if(![obj isKindOfClass:NSDictionary.class])return NO;
    if([obj[@"id"] isKindOfClass:NSString.class]&&[obj[@"id"] length])return YES;
    if([obj[@"data"] isKindOfClass:NSArray.class]&&[obj[@"data"] count])return YES;
    if([obj[@"items"] isKindOfClass:NSArray.class]&&[obj[@"items"] count])return YES;
    for(NSString *key in @[@"url",@"b64_json",@"output",@"image",@"task_id",@"taskId",@"taskID",@"client_task_id",@"request_id",@"requestId"])
        if([obj[key] isKindOfClass:NSString.class]&&[obj[key] length])return YES;
    NSString *status=[obj[@"status"] isKindOfClass:NSString.class]?[obj[@"status"] lowercaseString]:@"";
    return status.length&&![status isEqualToString:@"error"];
}
static BOOL WGIShouldAutoFallback(NSInteger code,NSData *data) {
    id obj=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    NSDictionary *dict=[obj isKindOfClass:NSDictionary.class]?obj:nil;
    if(WGIResponseHasSuccessEvidence(obj)||WGIResponseContainsModelFailure(data))return NO;
    if(code==401||code==403||code==429||(code>=500&&code!=501))return NO;
    if(code==404)return WGIHasExactTasksRouteError(data);
    if(code==405||code==501)return YES;
    // Some proxies return HTTP 200 with an error-only body. Only the exact route
    // diagnostic permits one fallback; generic "invalid URL" text is insufficient.
    if(code==200) {
        if(!dict||dict.count!=1||!dict[@"error"])return NO;
        return WGIHasExactTasksRouteError(data);
    }
    return NO;
}
static NSData *WGIStrictBase64Decode(NSString *encoded) {
    const NSUInteger maxEncoded=((25*1024*1024+2)/3)*4;
    if(![encoded isKindOfClass:NSString.class]||!encoded.length||encoded.length>maxEncoded||encoded.length%4!=0)return nil;
    NSUInteger padCount=0;
    if([encoded hasSuffix:@"="])padCount++;
    if(encoded.length>1&&[encoded characterAtIndex:encoded.length-2]=='=')padCount++;
    NSUInteger payloadLength=encoded.length-padCount;
    for(NSUInteger i=0;i<payloadLength;i++) {
        unichar c=[encoded characterAtIndex:i];
        BOOL ok=(c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='+'||c=='/';
        if(!ok)return nil;
    }
    for(NSUInteger i=payloadLength;i<encoded.length;i++)if([encoded characterAtIndex:i]!='=')return nil;
    if((padCount==0&&payloadLength%4!=0)||(padCount==1&&payloadLength%4!=3)||(padCount==2&&payloadLength%4!=2))return nil;
    NSData *d=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if(!d.length||![[d base64EncodedStringWithOptions:0] isEqualToString:encoded])return nil;
    return d;
}
static void WGIHandleStandardResponse(NSData *data,NSString *to,NSDictionary *job) {
    id root=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    NSArray *items=[root isKindOfClass:NSDictionary.class]?root[@"data"]:nil;
    NSDictionary *item=([items isKindOfClass:NSArray.class]&&items.firstObject&&[items.firstObject isKindOfClass:NSDictionary.class])?items.firstObject:nil;
    if(!item){WGIReleaseChat(to,@"响应错误",@"标准图片接口没有返回 data[0] 图片结果。");return;}
    NSString *url=[item[@"url"] isKindOfClass:NSString.class]?item[@"url"]:nil;
    if(url.length){WGIDownloadGif(url,to,job[@"fileID"],job);return;}
    NSString *encoded=[item[@"b64_json"] isKindOfClass:NSString.class]?item[@"b64_json"]:nil;
    NSData *decoded=WGIStrictBase64Decode(encoded);
    if(!decoded){WGIReleaseChat(to,@"响应错误",@"标准图片接口返回的 b64_json 无效、超限或无法严格解码。");return;}
    WGIFinishDownload(decoded,to,job[@"fileID"],job);
}
static void WGIStartStandard(NSString *to,NSDictionary *job) {
    NSURL *url=[NSURL URLWithString:job[@"standardEndpoint"]?:job[@"endpoint"]];
    NSString *apiKey=job[@"apiKey"]; NSDictionary *body=job[@"standardBody"]?:job[@"body"];
    if(!url||!apiKey.length||![body isKindOfClass:NSDictionary.class]){WGIReleaseChat(to,@"配置错误",@"提交时保存的标准接口配置无效。");return;}
    NSError *je=nil;NSData *json=[NSJSONSerialization dataWithJSONObject:body options:0 error:&je];
    if(!json||je){WGIReleaseChat(to,@"参数错误",@"请求参数无法编码。");return;}
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:300];
    r.HTTPMethod=@"POST";r.HTTPBody=json;
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:[@"Bearer " stringByAppendingString:apiKey] forHTTPHeaderField:@"Authorization"];
    if([WGIGetStatus() rangeOfString:@"切换"].location==NSNotFound)WGISetStatus(@"正在提交（标准同步）…");
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *response,NSURLResponse *resp,NSError *err){
        NSInteger code=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)resp).statusCode:0;
        if(err||code<200||code>=300){WGIReleaseChat(to,@"标准接口提交失败",WGIErrorText(response,[NSString stringWithFormat:@"提交失败（HTTP %ld）。",(long)code]));return;}
        WGIHandleStandardResponse(response,to,job);
    }];
    [t resume];
}
static void WGIStartTask(NSString *to,NSDictionary *job,NSUInteger retry) {
    NSString *mode=job[@"mode"];
    if([mode isEqualToString:@"openai"]){WGIStartStandard(to,job);return;}
    NSURL *url=[NSURL URLWithString:job[@"endpoint"]];NSString *apiKey=job[@"apiKey"];NSDictionary *body=job[@"body"];
    if(!url||!apiKey.length){WGIReleaseChat(to,@"配置错误",@"提交时保存的模型 API 配置无效。");return;}
    NSError *je=nil;NSData *json=[NSJSONSerialization dataWithJSONObject:body options:0 error:&je];if(!json||je){WGIReleaseChat(to,@"参数错误",@"请求参数无法编码。");return;}
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:35];r.HTTPMethod=@"POST";r.HTTPBody=json;
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];[r setValue:[@"Bearer " stringByAppendingString:apiKey] forHTTPHeaderField:@"Authorization"];
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        NSInteger code=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)resp).statusCode:0;
        // Auto never retries or submits twice after an uncertain/network response.
        if([mode isEqualToString:@"auto"]&&err){WGIReleaseChat(to,@"提交失败",@"网络错误；为避免重复计费，未切换或重试。");return;}
        if(err||code<200||code>=300){
            if([mode isEqualToString:@"auto"]&&WGIShouldAutoFallback(code,data)){WGISetStatus(@"已切换标准接口，继续提交…");WGIStartStandard(to,job);return;}
            if(err||code==0||code==502||code==503||code==504) {
                if([mode isEqualToString:@"tasks"]&&retry){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{WGIStartTask(to,job,retry-1);});return;}
            }
            WGIReleaseChat(to,@"提交失败",WGIErrorText(data,[NSString stringWithFormat:@"提交失败（HTTP %ld）。",(long)code]));return;
        }
        id obj=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        NSString *tid=([obj isKindOfClass:NSDictionary.class]&&[obj[@"id"] isKindOfClass:NSString.class])?obj[@"id"]:nil;
        if(!tid.length){
            if([mode isEqualToString:@"auto"]&&WGIShouldAutoFallback(code,data)){WGISetStatus(@"已切换标准接口，继续提交…");WGIStartStandard(to,job);return;}
            WGIReleaseChat(to,@"响应错误",@"任务提交响应缺少 id。");return;
        }
        NSString *status=[obj[@"status"] isKindOfClass:NSString.class]?[obj[@"status"] lowercaseString]:@"queued";
        if([status isEqualToString:@"error"]||[status isEqualToString:@"canceled"]){WGIReleaseChat(to,@"提交失败",WGIErrorText(data,@"服务端未能开始任务。"));return;}
        dispatch_async(dispatch_get_main_queue(),^{WGISetStatus(@"已提交，等待生成…");});WGIPollTask(tid,to,[NSDate dateWithTimeIntervalSinceNow:900],job);
    }];
    WGISetStatus(@"正在提交（tasks 异步）…");
    [t resume];
}

static NSString *WGIImageExtension(NSData *d) {
    const unsigned char *b=d.bytes;
    if(d.length>=6 && (!memcmp(b,"GIF87a",6)||!memcmp(b,"GIF89a",6))) return @"gif";
    if(d.length>=3 && b[0]==0xff && b[1]==0xd8 && b[2]==0xff) return @"jpg";
    if(d.length>=8 && !memcmp(b,"\x89PNG\r\n\x1a\n",8)) return @"png";
    if(d.length>=12 && !memcmp(b,"RIFF",4) && !memcmp(b+8,"WEBP",4)) return @"webp";
    return nil;
}
static BOOL WGILooksLikeImage(NSData *d) { return WGIImageExtension(d)!=nil; }
static BOOL WGIIsDecodableImage(NSData *d) {
    if(!WGILooksLikeImage(d))return NO;
    CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)d,NULL);
    if(!source)return NO;
    size_t count=CGImageSourceGetCount(source);
    CGImageRef image=count?CGImageSourceCreateImageAtIndex(source,0,NULL):NULL;
    BOOL ok=image!=NULL;
    if(image)CGImageRelease(image);
    CFRelease(source);
    return ok;
}
static void WGIFinishDownload(NSData *data,NSString *to,NSString *taskID,NSDictionary *job) {
    if(data.length>25*1024*1024||!WGIIsDecodableImage(data)){WGIReleaseChat(to,@"图片无效",@"结果不是有效图片，或超过 25 MB。");return;}
    NSString *expected=job[@"format"];
    if([expected isEqualToString:@"gif"]&&!WGIIsGif(data)){WGIReleaseChat(to,@"格式错误",@"选择了 GIF，但服务端返回的不是 GIF；已阻止发送静态替代图。");return;}
    if([expected isEqualToString:@"transparent"]&&![WGIImageExtension(data) isEqualToString:@"png"]){WGIReleaseChat(to,@"格式错误",@"选择了透明底 PNG，但服务端返回的不是 PNG；已阻止发送。");return;}
    NSString *ext=WGIImageExtension(data)?:@"bin";
    NSArray *dirs=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES);
    NSString *root=[(dirs.firstObject?:NSTemporaryDirectory()) stringByAppendingPathComponent:@"WeChatGIFGenerated"];
    NSError *e=nil;[[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:&e];
    NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@",taskID,ext]];
    if(e||![data writeToFile:path options:NSDataWritingAtomic error:&e]){WGIReleaseChat(to,@"保存失败",@"无法把生成结果保存到微信缓存目录。");return;}
    [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    dispatch_async(dispatch_get_main_queue(),^{WGISetStatus(@"正在发送到微信…");NSString *why=nil;if(WGISendGif(to,data,path,&why))WGIReleaseChat(to,WGIIsGif(data)?@"GIF 已通过微信表情通道发送":@"静态图片已加入微信发送队列",nil);else WGIReleaseChat(to,@"发送失败",why?:@"微信未能创建图片消息。");});
}
static void WGIDownloadAttempt(NSURL *url,NSString *to,NSString *taskID,int attempt,NSDictionary *job) {
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:120];
    [r setValue:@"image/gif,image/png,image/jpeg,image/webp,*/*;q=0.1" forHTTPHeaderField:@"Accept"];
    if(attempt==1) [r setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.5 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        NSInteger code=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)resp).statusCode:0;


        if(err) (void)0;
        BOOL tooBig=data.length>25*1024*1024;
        if(!err&&code==200&&!tooBig&&WGILooksLikeImage(data)) { WGIFinishDownload(data,to,taskID,job); return; }
        if(attempt==1&&!err&&code==200&&!tooBig&&data.length) { (void)0; WGIDownloadAttempt(url,to,taskID,2,job); return; }
        NSString *why=tooBig?@"下载结果超过 25 MB，已拒绝。" : (err?[NSString stringWithFormat:@"下载失败（网络错误 %ld）。",(long)err.code] : [NSString stringWithFormat:@"下载结果不是图片（HTTP %ld，%ld 字节）。",(long)code,(long)data.length]);
        WGIReleaseChat(to,@"下载失败",why);
    }];[t resume];
}
static void WGIDownloadGif(NSString *urlString,NSString *to,NSString *taskID,NSDictionary *job) {
    // 0.3.1 evidence: no download event at all, so the URL was rejected before any request.
    // Accept the shapes image APIs actually return: bare https, protocol-relative //host, or a path.
    NSString *raw=[urlString isKindOfClass:NSString.class]?[urlString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;

    int kind=0;NSString *url=raw;
    if(raw.length){
        if([raw.lowercaseString hasPrefix:@"https://"])kind=1;
        else if([raw.lowercaseString hasPrefix:@"http://"]){kind=2;url=[@"https://" stringByAppendingString:[raw substringFromIndex:7]];}
        else if([raw hasPrefix:@"//"]){kind=3;url=[@"https:" stringByAppendingString:raw];}
        else {NSURLComponents *base=[NSURLComponents componentsWithString:job[@"base"]];base.path=@"/";base.query=nil;base.fragment=nil;NSURL *resolved=[NSURL URLWithString:raw relativeToURL:base.URL];url=resolved.absoluteURL.absoluteString;kind=4;}
    }

    NSURLComponents *c=url.length?[NSURLComponents componentsWithString:url]:nil;
    BOOL ok=c && [c.scheme.lowercaseString isEqualToString:@"https"] && c.host.length && !c.user.length && !c.password.length;

    if(!ok){WGIReleaseChat(to,@"下载失败",[NSString stringWithFormat:@"图片链接无法解析为 HTTPS 地址（类型 %d，长度 %ld）。",kind,(long)raw.length]);return;}
    WGISetStatus(@"正在下载生成结果…");
    WGIDownloadAttempt(c.URL,to,taskID,1,job);
}
static void WGIHandleCommandTo(NSString *text,NSString *peer) {
    NSString *prefix=WGIGetPrefix();NSString *prompt=[text substringFromIndex:prefix.length];
    prompt=[prompt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while([prompt hasPrefix:@":"]||[prompt hasPrefix:@"："]||[prompt hasPrefix:@"/"]||[prompt hasPrefix:@"-"])prompt=[[prompt substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!prompt.length){WGIShowAlert(@"AI绘图",[NSString stringWithFormat:@"用法：%@ 描述你想生成的图片。",prefix]);return;}
    NSString *to=peer.length?peer:nil;
    if(![to isKindOfClass:NSString.class]||!to.length){WGIShowAlert(@"AI绘图",@"未能从当前会话读取聊天对象；已阻止发送。");return;}
    WGISetStatus(@"已识别生成任务，正在准备提交…");
    NSString *localID=NSUUID.UUID.UUIDString,*why=nil;NSDictionary *job=WGISnapshotJob(prompt,localID,&why);
    if(!job){WGISetStatus(@"提交失败：配置无效");WGIShowAlert(@"AI绘图",why?:@"生图配置无效，请检查设置。");return;}
    @synchronized(gActiveChats){if([gActiveChats containsObject:to]){WGISetStatus(@"提交失败：当前聊天已有任务");WGIShowAlert(@"AI绘图",@"当前聊天已有一个生成任务在处理。");return;}[gActiveChats addObject:to];}
    WGISetStatus([NSString stringWithFormat:@"正在提交（%@）…",WGIAPIModeTitle(job[@"mode"])]);
    WGIStartTask(to,job,1);
}
static void WGIHandleCommand(NSString *text,id logic) {
    NSString *to=nil;id contact=nil;@try{contact=[logic valueForKey:@"m_contact"];}@catch(__unused NSException *e){}
    if(contact){@try{to=[contact valueForKey:@"m_nsUsrName"];}@catch(__unused NSException *e){}}
    WGIHandleCommandTo(text,to);
}
// --- message-wrap helpers (read only; never log content) ---
static id WGIKVC(id obj,NSString *key) {
    id v=nil; @try { if(obj) v=[obj valueForKey:key]; } @catch (__unused NSException *e) {}
    return v;
}
static NSString *WGIMsgText(id wrap) {
    for (NSString *key in @[@"m_nsContent",@"content",@"m_nsRealContent"]) {
        id v=WGIKVC(wrap,key);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
    }
    return nil;
}
static int WGIMsgDirection(id wrap) {
    for (NSString *key in @[@"m_bIsSend",@"isSend",@"m_bIsSender"]) {
        id v=WGIKVC(wrap,key);
        if (v) return [v boolValue]?1:0;
    }
    return -1;
}
static NSString *WGIMsgPeer(id wrap) {
    for (NSString *key in @[@"m_nsToUsr",@"m_nsToUsrName",@"m_nsChatRoomUserName",@"m_nsFromUsr"]) {
        id v=WGIKVC(wrap,key);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
    }
    return nil;
}

// Only messages the user sends may trigger. Direction flags on the wrap are unreliable here
// (m_bIsSend does not exist), so compare the sender against the account's own wxid.
static NSString *WGISelfUsrName(void) {
    static NSString *cached=nil; static int tried=0;
    if(cached||tried) return cached;
    tried=1;
    // 1) MMContext activeUserContext (class method).
    Class ctx=NSClassFromString(@"MMContext"); SEL act=NSSelectorFromString(@"activeUserContext");
    if(ctx&&class_getInstanceMethod(object_getClass(ctx),act)){
        id c=((id(*)(id,SEL))objc_msgSend)(ctx,act);

        if(c){
            for(NSString *k in @[@"m_userName",@"m_nsUsrName",@"m_usrName",@"m_nsUserName",@"m_uinStr"]){
                id v=WGIKVC(c,k);
                if([v isKindOfClass:NSString.class]&&[(NSString *)v length]){cached=v;break;}
            }
        }
    }
    // 2) MMServiceCenter -> contact manager -> self contact
    if(!cached){
        Class sc=NSClassFromString(@"MMServiceCenter");
        SEL def=NSSelectorFromString(@"defaultCenter"), get=NSSelectorFromString(@"getService:");
        id center=(sc&&class_getInstanceMethod(object_getClass(sc),def))?((id(*)(id,SEL))objc_msgSend)(sc,def):nil;
        for(NSString *cn in @[@"CContactMgr",@"MMContactMgr",@"ContactMgr"]){
            Class cc=NSClassFromString(cn);
            if(!cc||!center) continue;
            if(!class_getInstanceMethod(object_getClass(center),get)) break;
            id mgr=((id(*)(id,SEL,id))objc_msgSend)(center,get,cc);
            if(!mgr) continue;
            SEL ss=NSSelectorFromString(@"getSelfContact");
            if(!class_getInstanceMethod(object_getClass(mgr),ss)) continue;
            id contact=((id(*)(id,SEL))objc_msgSend)(mgr,ss);
            if(!contact) continue;
            for(NSString *k in @[@"m_nsUsrName",@"m_nsUserName",@"m_usrName"]){
                id v=WGIKVC(contact,k);
                if([v isKindOfClass:NSString.class]&&[(NSString *)v length]){cached=v;break;}
            }
            if(cached) break;
        }
    }
    // 3) the message manager itself often carries the account name
    if(!cached){
        for(NSString *k in @[@"m_nsUsrName",@"m_nsUserName",@"m_usrName"]){
            id v=gMsgMgr?WGIKVC(gMsgMgr,k):nil;
            if([v isKindOfClass:NSString.class]&&[(NSString *)v length]){cached=v;break;}
        }
    }

    return cached;
}
static BOOL WGITryMessage(id wrap,const char *path) {

    NSString *text=WGIMsgText(wrap);
    if (!text.length) return NO;
    int dir=WGIMsgDirection(wrap);
    BOOL hasPrefix=WGIHasTrigger(text);
    
    if (!hasPrefix || !WGIIsEnabled() || dir==0) return NO;
    // Fail closed: never let somebody else's message start a paid generation.
    NSString *fromUsr=WGIKVC(wrap,@"m_nsFromUsr");
    NSString *selfUsr=WGISelfUsrName();
    if(!selfUsr){ (void)0; return NO; }
    if(![fromUsr isKindOfClass:NSString.class] || ![fromUsr isEqualToString:selfUsr]) {
        (void)0; return NO;
    }
    // Dedupe: the same send can arrive through more than one entry point.
    static NSString *lastText; static NSTimeInterval lastAt;
    NSTimeInterval now=[NSDate date].timeIntervalSince1970;
    if (lastText && [lastText isEqualToString:text] && now-lastAt<3.0) { (void)0; return NO; }
    lastText=[text copy]; lastAt=now;
    NSString *peer=WGIMsgPeer(wrap);


    WGIHandleCommandTo(text,peer);
    return YES;
}
static IMP gOrigSend3,gOrigSend1,gOrigAddOn,gOrigAdd;
static void WGIHookSend3(id self,SEL cmd,NSString *text,id reply,BOOL pasted){


    if(WGIIsEnabled()&&WGIHasTrigger(text)){WGIHandleCommand(text,self);return;}
    if(gOrigSend3)((void(*)(id,SEL,NSString *,id,BOOL))gOrigSend3)(self,cmd,text,reply,pasted);
}
static void WGIHookSend1(id self,SEL cmd,NSString *text){


    if(WGIIsEnabled()&&WGIHasTrigger(text)){WGIHandleCommand(text,self);return;}
    if(gOrigSend1)((void(*)(id,SEL,NSString *))gOrigSend1)(self,cmd,text);
}
// Real message entry points. Original is always called first, so the typed text still sends.
static void WGIHookAddOn(id self,SEL cmd,id msg,id wrap){
    if(!gMsgMgr&&self){gMsgMgr=self;(void)0;}

    if(gOrigAddOn)((void(*)(id,SEL,id,id))gOrigAddOn)(self,cmd,msg,wrap);


    @try { WGITryMessage(wrap,"msg_on"); } @catch (__unused NSException *e) { (void)0; }
}
static void WGIHookAdd(id self,SEL cmd,id msg,id wrap){
    if(!gMsgMgr&&self){gMsgMgr=self;(void)0;}

    if(gOrigAdd)((void(*)(id,SEL,id,id))gOrigAdd)(self,cmd,msg,wrap);


    @try { WGITryMessage(wrap,"msg_add"); } @catch (__unused NSException *e) { (void)0; }
}

static void WGIInstallHooks(void){
    Class settings=NSClassFromString(@"NewSettingViewController");SEL reload=NSSelectorFromString(@"reloadTableData");
    BOOL settingsReady=settings && class_getInstanceMethod(settings,reload);

    if(settingsReady&&!gOrigSettingsReload) {
        BOOL ok=WGIHookMethod(settings,reload,(IMP)WGISettingsReload,&gOrigSettingsReload);

    }
    SEL send3=NSSelectorFromString(@"SendTextMessage:replyingMessage:isPasted:"),send1=NSSelectorFromString(@"SendTextMessage:");
    Class logic=NSClassFromString(@"WeixinContentLogicController");if(!logic||!class_getInstanceMethod(logic,send3))logic=NSClassFromString(@"BaseMsgContentLogicController");
    BOOL send3Ready=logic && class_getInstanceMethod(logic,send3);
    BOOL send1Ready=logic && class_getInstanceMethod(logic,send1);


    if(send3Ready&&!gOrigSend3) {
        BOOL ok=WGIHookMethod(logic,send3,(IMP)WGIHookSend3,&gOrigSend3);

    }
    if(send1Ready&&!gOrigSend1) {
        BOOL ok=WGIHookMethod(logic,send1,(IMP)WGIHookSend1,&gOrigSend1);

    }
    Class msgMgr=NSClassFromString(@"CMessageMgr");
    SEL pre=NSSelectorFromString(@"AsyncPreAddMsg:MsgWrap:"), on=NSSelectorFromString(@"AsyncOnAddMsg:MsgWrap:");
    SEL add=NSSelectorFromString(@"AddMsg:MsgWrap:");
    BOOL onReady=msgMgr&&class_getInstanceMethod(msgMgr,on), addReady=msgMgr&&class_getInstanceMethod(msgMgr,add);


    if(onReady&&!gOrigAddOn) WGIHookMethod(msgMgr,on,(IMP)WGIHookAddOn,&gOrigAddOn);
    if(addReady&&!gOrigAdd) WGIHookMethod(msgMgr,add,(IMP)WGIHookAdd,&gOrigAdd);
    (void)pre;
}
static void WGIInstallRetry(NSUInteger n){
    WGIInstallHooks();

    if((!gOrigSettingsReload||(!gOrigSend3&&!gOrigSend1))&&n<8)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{WGIInstallRetry(n+1);});
}
__attribute__((constructor)) static void WGIInit(void){

    @autoreleasepool{
        NSString *bundle=NSBundle.mainBundle.bundleIdentifier;
        BOOL host=[bundle isEqualToString:@"com.tencent.xin"];

        if(!host){(void)0;return;}
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{kEnabled:@NO,kBaseURL:@"",kModel:@"gpt-image-2.6",kPrefix:@"/生图",kSize:@"1024x1024",kResolution:@"1K",kQuality:@"auto",kOutputFormat:@"gif",kAPIMode:@"auto",kGIFFrames:@""}];
        gActiveChats=[NSMutableSet set];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{(void)0;WGIInstallRetry(0);});
    }
}

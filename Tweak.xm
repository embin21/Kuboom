#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <stdint.h>
#import <math.h>
#import <QuartzCore/QuartzCore.h>

// ==========================================
// 1. CẤU HÌNH RVA
// ==========================================
uintptr_t g_base = 0;

#define RVA_PLAYER_UPDATE    0x33FE94C // PlayerController.Update()
#define RVA_GET_TRANSFORM    0x4EEA7D0 // Component.get_transform()
#define RVA_GET_POSITION     0x4EFB5FC // Transform.get_position()
#define RVA_GET_MAIN_CAM     0x4EB69B4 // Camera.get_main()
#define RVA_WORLD_TO_SCREEN  0x4EB606C // Camera.WorldToScreenPoint()
#define RVA_VALIDATE_PVP     0x3360DEC // ValidatePVPDamage

// ==========================================
// 2. LOGIC & BIẾN TOÀN CỤC
// ==========================================
typedef struct { float x, y, z; } Vector3;

bool g_ESP = false;
bool g_Aimbot = false;
bool g_Bypass = false;

static volatile int g_updateCalls = 0;
static volatile int g_validateCalls = 0;
static BOOL g_hookInstalled = NO;
static NSString *g_hookStatusText = @"Hook: Dang cho khoi tao...";

// Bán kính vòng tròn tâm (có thể tăng/giảm trong menu)
static CGFloat g_circleRadius = 18.0;
static const CGFloat kMinCircleRadius = 6.0;
static const CGFloat kMaxCircleRadius = 140.0;
static const CGFloat kCircleStep = 6.0;

#define MAX_PLAYERS 32
static void* g_playerControllers[MAX_PLAYERS];
static int g_playerCount = 0;

// Gọi hàm từ game
static void* GetTransform(void* instance) {
    if (!g_base || !instance) return NULL;
    return ((void*(*)(void*))(g_base + RVA_GET_TRANSFORM))(instance);
}

static Vector3 GetPosition(void* transform) {
    Vector3 zero = {0, 0, 0};
    if (!g_base || !transform) return zero;
    return ((Vector3(*)(void*))(g_base + RVA_GET_POSITION))(transform);
}

static void* GetMainCamera(void) {
    if (!g_base) return NULL;
    return ((void*(*)(void))(g_base + RVA_GET_MAIN_CAM))();
}

static Vector3 WorldToScreen(void* cam, Vector3 pos) {
    Vector3 zero = {0, 0, 0};
    if (!g_base || !cam) return zero;
    return ((Vector3(*)(void*, Vector3))(g_base + RVA_WORLD_TO_SCREEN))(cam, pos);
}

// Hook Update
static void (*orig_PlayerController_Update)(void* instance);
static void hook_PlayerController_Update(void* instance) {
    g_updateCalls++;
    if (instance != NULL) {
        bool found = false;
        for (int i = 0; i < g_playerCount; i++) {
            if (g_playerControllers[i] == instance) { found = true; break; }
        }
        if (!found && g_playerCount < MAX_PLAYERS) {
            g_playerControllers[g_playerCount++] = instance;
        }
    }
    if (orig_PlayerController_Update) {
        orig_PlayerController_Update(instance);
    }
}

// Hook Bypass
static bool (*orig_ValidatePVPDamage)(void* instance, void* a, void* b);
static bool hook_ValidatePVPDamage(void* instance, void* a, void* b) {
    g_validateCalls++;
    if (g_Bypass && instance != NULL) return true;
    if (orig_ValidatePVPDamage) {
        return orig_ValidatePVPDamage(instance, a, b);
    }
    return false;
}

static void InstallHooks(void) {
    if (g_hookInstalled) return;

    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "UnityFramework")) {
            g_base = (uintptr_t)_dyld_get_image_header(i);
            break;
        }
    }
    if (g_base == 0) {
        g_hookStatusText = @"Hook: Loi - Khong tim thay UnityFramework";
        NSLog(@"[Kuboom] Loi: Khong tim thay UnityFramework!");
        return;
    }

    MSHookFunction((void*)(g_base + RVA_PLAYER_UPDATE), (void*)hook_PlayerController_Update, (void**)&orig_PlayerController_Update);
    MSHookFunction((void*)(g_base + RVA_VALIDATE_PVP), (void*)hook_ValidatePVPDamage, (void**)&orig_ValidatePVPDamage);

    g_hookInstalled = YES;
    g_hookStatusText = [NSString stringWithFormat:@"Hook: OK (Base 0x%lx)", g_base];
    NSLog(@"[Kuboom] Da Hook PlayerUpdate va Bypass! Base: 0x%lx", g_base);
}

// ==========================================
// 3. GIAO DIỆN MENU
// ==========================================
@interface TweakRootVC : UIViewController
@end
@implementation TweakRootVC
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
@end

static UIButton *g_fab = nil;
static UIView *g_menuPanel = nil;
static UIView *g_espOverlay = nil;
static UILabel *g_debugLabel = nil; // Label hiển thị trạng thái trong menu
static UILabel *g_circleLabel = nil; // Label hiển thị bán kính Circle
static UILabel *g_hookBannerLabel = nil; // Thông báo hook hiển thị trên màn hình
static CAShapeLayer *g_centerCircleLayer = nil; // Vòng tròn tâm xác nhận overlay

@interface PassthroughWindow : UIWindow
@end
@implementation PassthroughWindow
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (g_fab && !g_fab.hidden && [g_fab pointInside:[g_fab convertPoint:point fromView:nil] withEvent:event]) return YES;
    if (g_menuPanel && !g_menuPanel.hidden && [g_menuPanel pointInside:[g_menuPanel convertPoint:point fromView:nil] withEvent:event]) return YES;
    return NO;
}
@end

static PassthroughWindow *g_win = nil;

@interface KuboomMenu : NSObject
+ (instancetype)shared;
- (void)setupUI;
- (void)setupESPOverlay;
- (void)toggleMenu;
- (void)decreaseCircle;
- (void)increaseCircle;
- (void)handleDrag:(UIPanGestureRecognizer *)gesture;
@end

@implementation KuboomMenu

+ (instancetype)shared {
    static KuboomMenu *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [KuboomMenu new]; });
    return inst;
}

- (void)handleDrag:(UIPanGestureRecognizer *)gesture {
    UIView *target = gesture.view;
    if (!target || !target.superview) return;

    CGPoint translation = [gesture translationInView:target.superview];
    CGPoint newCenter = CGPointMake(target.center.x + translation.x, target.center.y + translation.y);

    CGFloat halfW = target.bounds.size.width * 0.5;
    CGFloat halfH = target.bounds.size.height * 0.5;
    CGFloat maxW = target.superview.bounds.size.width;
    CGFloat maxH = target.superview.bounds.size.height;

    newCenter.x = MAX(halfW + 6.0, MIN(maxW - halfW - 6.0, newCenter.x));
    newCenter.y = MAX(halfH + 6.0, MIN(maxH - halfH - 6.0, newCenter.y));

    target.center = newCenter;
    [gesture setTranslation:CGPointZero inView:target.superview];
}

- (void)setupHookBanner {
    if (!g_win || g_hookBannerLabel) return;

    g_hookBannerLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, 340, 26)];
    g_hookBannerLabel.backgroundColor = [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:0.75];
    g_hookBannerLabel.textColor = [UIColor greenColor];
    g_hookBannerLabel.font = [UIFont fontWithName:@"Menlo-Bold" size:11] ?: [UIFont boldSystemFontOfSize:11];
    g_hookBannerLabel.layer.cornerRadius = 6;
    g_hookBannerLabel.layer.borderWidth = 1;
    g_hookBannerLabel.layer.borderColor = [UIColor greenColor].CGColor;
    g_hookBannerLabel.clipsToBounds = YES;
    g_hookBannerLabel.textAlignment = NSTextAlignmentLeft;
    g_hookBannerLabel.text = [NSString stringWithFormat:@" %@ | Upd:%d Val:%d", g_hookStatusText, g_updateCalls, g_validateCalls];
    g_hookBannerLabel.userInteractionEnabled = NO;

    [g_win.rootViewController.view addSubview:g_hookBannerLabel];
    [g_win.rootViewController.view bringSubviewToFront:g_hookBannerLabel];
}

- (void)refreshHookBanner {
    if (!g_hookBannerLabel) return;
    g_hookBannerLabel.text = [NSString stringWithFormat:@" %@ | Upd:%d Val:%d Plr:%d",
        g_hookStatusText, g_updateCalls, g_validateCalls, g_playerCount];
}

- (void)setupUI {
    if (g_win && g_fab && g_fab.superview) return;
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]] && sc.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)sc;
            break;
        }
    }
    if (!scene) return;

    if (!g_win) {
        g_win = [[PassthroughWindow alloc] initWithWindowScene:scene];
        g_win.windowLevel = UIWindowLevelNormal + 100;
        g_win.backgroundColor = [UIColor clearColor];
        g_win.rootViewController = [[TweakRootVC alloc] init];
        g_win.rootViewController.view.backgroundColor = [UIColor clearColor];
        [g_win makeKeyAndVisible];
    }

    [self setupHookBanner];

    CGFloat screenW = g_win.bounds.size.width;
    if (!g_fab) {
        g_fab = [UIButton buttonWithType:UIButtonTypeCustom];
        g_fab.frame = CGRectMake(screenW - 70, 50, 50, 50);
        g_fab.backgroundColor = [UIColor colorWithRed:0.1 green:0.1 blue:0.12 alpha:0.85];
        g_fab.layer.cornerRadius = 25;
        g_fab.layer.borderColor = [UIColor greenColor].CGColor;
        g_fab.layer.borderWidth = 2;
        [g_fab setTitle:@"K" forState:UIControlStateNormal];
        [g_fab setTitleColor:[UIColor greenColor] forState:UIControlStateNormal];
        [g_fab addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];

        UIPanGestureRecognizer *fabPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDrag:)];
        [g_fab addGestureRecognizer:fabPan];
    }
    [g_win.rootViewController.view addSubview:g_fab];
    [g_win.rootViewController.view bringSubviewToFront:g_fab];
    [self refreshHookBanner];
}

- (void)refreshCircleLabel {
    if (g_circleLabel) {
        g_circleLabel.text = [NSString stringWithFormat:@"Circle Size (R: %.0f)", g_circleRadius];
    }
    [self updateCenterCircleInOverlay];
}

- (void)decreaseCircle {
    g_circleRadius = MAX(kMinCircleRadius, g_circleRadius - kCircleStep);
    [self refreshCircleLabel];
}

- (void)increaseCircle {
    g_circleRadius = MIN(kMaxCircleRadius, g_circleRadius + kCircleStep);
    [self refreshCircleLabel];
}

- (void)toggleMenu {
    if (!g_menuPanel) {
        CGFloat w = 340, h = 415;
        g_menuPanel = [[UIView alloc] initWithFrame:CGRectMake((g_win.bounds.size.width - w)/2, (g_win.bounds.size.height - h)/2, w, h)];
        g_menuPanel.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.1 alpha:0.95];
        g_menuPanel.layer.cornerRadius = 12;
        g_menuPanel.layer.borderWidth = 1;
        g_menuPanel.layer.borderColor = [UIColor greenColor].CGColor;

        UIPanGestureRecognizer *panelPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDrag:)];
        [g_menuPanel addGestureRecognizer:panelPan];

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 15, w, 30)];
        title.text = @"KUBOOM MENU";
        title.textColor = [UIColor greenColor];
        title.textAlignment = NSTextAlignmentCenter;
        title.font = [UIFont boldSystemFontOfSize:20];
        [g_menuPanel addSubview:title];

        // Nút Close
        UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        closeBtn.frame = CGRectMake(w - 50, 10, 40, 30);
        [closeBtn setTitle:@"X" forState:UIControlStateNormal];
        [closeBtn setTitleColor:[UIColor redColor] forState:UIControlStateNormal];
        closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [closeBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:closeBtn];

        CGFloat startY = 60;

        // 1. ESP
        UILabel *lblESP = [[UILabel alloc] initWithFrame:CGRectMake(20, startY, 200, 30)];
        lblESP.text = @"ESP (Box + Line)"; lblESP.textColor = [UIColor whiteColor]; lblESP.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblESP];
        UISwitch *swESP = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY, 51, 31)];
        swESP.onTintColor = [UIColor greenColor]; [swESP addTarget:self action:@selector(toggleESP:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swESP];

        // 2. Aimbot
        UILabel *lblAim = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 40, 200, 30)];
        lblAim.text = @"Silent Aimbot"; lblAim.textColor = [UIColor whiteColor]; lblAim.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblAim];
        UISwitch *swAim = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY + 40, 51, 31)];
        swAim.onTintColor = [UIColor greenColor]; [swAim addTarget:self action:@selector(toggleAimbot:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swAim];

        // 3. Bypass
        UILabel *lblBypass = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 80, 200, 30)];
        lblBypass.text = @"Bypass Server Check"; lblBypass.textColor = [UIColor whiteColor]; lblBypass.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblBypass];
        UISwitch *swBypass = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY + 80, 51, 31)];
        swBypass.onTintColor = [UIColor greenColor]; [swBypass addTarget:self action:@selector(toggleBypass:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swBypass];

        // 4. Tăng / Giảm Circle tâm
        g_circleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 122, 195, 30)];
        g_circleLabel.text = [NSString stringWithFormat:@"Circle Size (R: %.0f)", g_circleRadius];
        g_circleLabel.textColor = [UIColor whiteColor];
        g_circleLabel.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:g_circleLabel];

        UIButton *btnMinus = [UIButton buttonWithType:UIButtonTypeSystem];
        btnMinus.frame = CGRectMake(w - 115, startY + 122, 42, 30);
        btnMinus.backgroundColor = [UIColor colorWithRed:0.2 green:0.2 blue:0.24 alpha:1.0];
        btnMinus.layer.cornerRadius = 6;
        [btnMinus setTitle:@"-" forState:UIControlStateNormal];
        [btnMinus setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btnMinus.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [btnMinus addTarget:self action:@selector(decreaseCircle) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:btnMinus];

        UIButton *btnPlus = [UIButton buttonWithType:UIButtonTypeSystem];
        btnPlus.frame = CGRectMake(w - 65, startY + 122, 42, 30);
        btnPlus.backgroundColor = [UIColor colorWithRed:0.2 green:0.2 blue:0.24 alpha:1.0];
        btnPlus.layer.cornerRadius = 6;
        [btnPlus setTitle:@"+" forState:UIControlStateNormal];
        [btnPlus setTitleColor:[UIColor greenColor] forState:UIControlStateNormal];
        btnPlus.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [btnPlus addTarget:self action:@selector(increaseCircle) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:btnPlus];

        // --- TAB DEBUG (TRẠNG THÁI) ---
        g_debugLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 162, w - 40, 120)];
        g_debugLabel.numberOfLines = 6;
        g_debugLabel.textColor = [UIColor yellowColor];
        g_debugLabel.font = [UIFont fontWithName:@"Courier" size:12];
        g_debugLabel.text = @"[Debug]\nDang cho hook...";
        [g_menuPanel addSubview:g_debugLabel];

        [g_win.rootViewController.view addSubview:g_menuPanel];

        // Cập nhật Debug & banner hook mỗi 1 giây
        [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
            [self refreshHookBanner];
            g_debugLabel.text = [NSString stringWithFormat:
                @"[Debug]\nBase: 0x%lx\nPlayers: %d | Upd: %d | Val: %d\nESP: %@ | Aim: %@ | R: %.0f\nBypass: %@",
                g_base, g_playerCount, g_updateCalls, g_validateCalls,
                g_ESP?@"ON":@"OFF", g_Aimbot?@"ON":@"OFF", g_circleRadius, g_Bypass?@"ON":@"OFF"];
        }];
    }
    g_menuPanel.hidden = !g_menuPanel.hidden;
    if (!g_menuPanel.hidden) [g_win.rootViewController.view bringSubviewToFront:g_menuPanel];
}

- (void)toggleESP:(UISwitch *)s { g_ESP = s.isOn; }
- (void)toggleAimbot:(UISwitch *)s { g_Aimbot = s.isOn; }
- (void)toggleBypass:(UISwitch *)s { g_Bypass = s.isOn; }

- (void)updateCenterCircleInOverlay {
    if (!g_espOverlay || !g_win) return;
    g_espOverlay.frame = g_win.bounds;

    if (!g_centerCircleLayer) {
        g_centerCircleLayer = [CAShapeLayer layer];
        g_centerCircleLayer.strokeColor = [UIColor greenColor].CGColor;
        g_centerCircleLayer.fillColor = [UIColor clearColor].CGColor;
        g_centerCircleLayer.lineWidth = 1.5;
    }

    CGFloat screenW = g_espOverlay.bounds.size.width;
    CGFloat screenH = g_espOverlay.bounds.size.height;
    CGPoint center = CGPointMake(screenW * 0.5, screenH * 0.5);

    UIBezierPath *circlePath = [UIBezierPath bezierPathWithArcCenter:center
                                                            radius:g_circleRadius
                                                        startAngle:0
                                                          endAngle:M_PI * 2
                                                         clockwise:YES];
    g_centerCircleLayer.path = circlePath.CGPath;
    if (g_centerCircleLayer.superlayer != g_espOverlay.layer) {
        [g_espOverlay.layer addSublayer:g_centerCircleLayer];
    }
}

// --- LỚP VẼ ESP ---
- (void)setupESPOverlay {
    if (g_espOverlay) return;
    g_espOverlay = [[UIView alloc] initWithFrame:g_win.bounds];
    g_espOverlay.backgroundColor = [UIColor clearColor];
    g_espOverlay.userInteractionEnabled = NO;
    [g_win.rootViewController.view insertSubview:g_espOverlay atIndex:0];
    [self updateCenterCircleInOverlay];
    [self setupHookBanner];

    [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer * _Nonnull timer) {
        // Xóa khung cũ
        for (UIView *v in g_espOverlay.subviews) { [v removeFromSuperview]; }
        if (g_espOverlay.layer.sublayers) {
            NSArray *sublayersCopy = [g_espOverlay.layer.sublayers copy];
            for (CALayer *layer in sublayersCopy) {
                if (layer != g_centerCircleLayer) {
                    [layer removeFromSuperlayer];
                }
            }
        }
        [self updateCenterCircleInOverlay];
        [self refreshHookBanner];

        if (!g_ESP || g_base == 0) return;

        void* cam = GetMainCamera();
        if (!cam) return;
        void* camTrans = GetTransform(cam);
        if (!camTrans) return;
        Vector3 camPos = GetPosition(camTrans);

        CGFloat screenH = g_espOverlay.bounds.size.height;
        CGFloat screenW = g_espOverlay.bounds.size.width;

        for (int i = 0; i < g_playerCount; i++) {
            void* player = g_playerControllers[i];
            if (!player) continue;

            void* trans = GetTransform(player);
            if (!trans) continue;

            Vector3 pos = GetPosition(trans);

            // Lọc bản thân (khoảng cách < 1.5m)
            float dist = sqrtf(powf(pos.x - camPos.x, 2) + powf(pos.y - camPos.y, 2) + powf(pos.z - camPos.z, 2));
            if (dist < 1.5f) continue;

            pos.y += 1.5f; // Ngắm đầu
            Vector3 screenPos = WorldToScreen(cam, pos);

            if (screenPos.z > 0 && screenPos.x > 0 && screenPos.x < screenW) {
                CGFloat x = screenPos.x;
                CGFloat y = screenH - screenPos.y; // Lật trục Y

                // 1. Vẽ Box
                UIView *box = [[UIView alloc] initWithFrame:CGRectMake(x - 20, y - 40, 40, 80)];
                box.layer.borderColor = [UIColor redColor].CGColor;
                box.layer.borderWidth = 1.5;
                [g_espOverlay addSubview:box];

                // 2. Vẽ Line (Từ tâm dưới màn hình đến Box)
                CAShapeLayer *line = [CAShapeLayer layer];
                UIBezierPath *path = [UIBezierPath bezierPath];
                [path moveToPoint:CGPointMake(screenW / 2, screenH)]; // Tâm dưới
                [path addLineToPoint:CGPointMake(x, y + 40)]; // Đáy box
                line.path = path.CGPath;
                line.strokeColor = [UIColor redColor].CGColor;
                line.lineWidth = 1.0;
                [g_espOverlay.layer addSublayer:line];
            }
        }
    }];
}
@end

// ==========================================
// 4. KHỞI TẠO
// ==========================================
%ctor {
    @autoreleasepool {
        NSLog(@"[KuboomMenu] Loaded!");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            InstallHooks();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[KuboomMenu shared] setupUI];
            [[KuboomMenu shared] setupESPOverlay];
        });
    }
}

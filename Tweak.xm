#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <stdint.h>
#import <math.h>

// ==========================================
// 1. CẤU HÌNH RVA TỪ DUMP CỦA BIN
// ==========================================
uintptr_t g_base = 0;

#define RVA_PLAYER_UPDATE    0x33FE94C // PlayerController.Update()
#define RVA_GET_TRANSFORM    0x4EEA7D0 // Component.get_transform()
#define RVA_GET_POSITION     0x4EFB5FC // Transform.get_position()
#define RVA_GET_MAIN_CAM     0x4EB69B4 // Camera.get_main()
#define RVA_WORLD_TO_SCREEN  0x4EB606C // Camera.WorldToScreenPoint()
#define RVA_VALIDATE_PVP     0x3360DEC // ValidatePVPDamage

// ==========================================
// 2. LOGIC THU THẬP & VẼ ESP
// ==========================================
typedef struct { float x, y, z; } Vector3;

bool g_ESP = false;
bool g_Aimbot = false;
bool g_Bypass = false;

#define MAX_PLAYERS 32
static void* g_playerControllers[MAX_PLAYERS];
static int g_playerCount = 0;

// Gọi hàm từ game qua RVA
static void* GetTransform(void* instance) { return ((void*(*)(void*))(g_base + RVA_GET_TRANSFORM))(instance); }
static Vector3 GetPosition(void* transform) { return ((Vector3(*)(void*))(g_base + RVA_GET_POSITION))(transform); }
static void* GetMainCamera() { return ((void*(*)())(g_base + RVA_GET_MAIN_CAM))(); }
static Vector3 WorldToScreen(void* cam, Vector3 pos) { return ((Vector3(*)(void*, Vector3))(g_base + RVA_WORLD_TO_SCREEN))(cam, pos); }

// Hook Update để lưu lại danh sách Player
static void (*orig_PlayerController_Update)(void* instance);
static void hook_PlayerController_Update(void* instance) {
    if (instance != NULL) {
        bool found = false;
        for (int i = 0; i < g_playerCount; i++) {
            if (g_playerControllers[i] == instance) { found = true; break; }
        }
        if (!found && g_playerCount < MAX_PLAYERS) {
            g_playerControllers[g_playerCount++] = instance;
        }
    }
    orig_PlayerController_Update(instance);
}

// Hook Bypass
static bool (*orig_ValidatePVPDamage)(void* instance, void* a, void* b);
static bool hook_ValidatePVPDamage(void* instance, void* a, void* b) {
    if (g_Bypass && instance != NULL) return true; 
    return orig_ValidatePVPDamage(instance, a, b);
}

static void InstallHooks() {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (strstr(_dyld_get_image_name(i), "UnityFramework")) {
            g_base = (uintptr_t)_dyld_get_image_header(i); break;
        }
    }
    if (g_base == 0) return;

    MSHookFunction((void*)(g_base + RVA_PLAYER_UPDATE), (void*)hook_PlayerController_Update, (void**)&orig_PlayerController_Update);
    MSHookFunction((void*)(g_base + RVA_VALIDATE_PVP), (void*)hook_ValidatePVPDamage, (void**)&orig_ValidatePVPDamage);
    
    NSLog(@"[Kuboom] Da Hook PlayerUpdate va Bypass!");
}

// ==========================================
// 3. GIAO DIỆN MENU (GIỮ NGUYÊN)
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
@end

@implementation KuboomMenu

+ (instancetype)shared {
    static KuboomMenu *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [KuboomMenu new]; });
    return inst;
}

- (void)setupUI {
    if (g_win && g_fab && g_fab.superview) return;
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]] && sc.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)sc; break; }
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
    }
    [g_win.rootViewController.view addSubview:g_fab];
    [g_win.rootViewController.view bringSubviewToFront:g_fab];
}

- (void)toggleMenu {
    if (!g_menuPanel) {
        CGFloat w = 320, h = 280;
        g_menuPanel = [[UIView alloc] initWithFrame:CGRectMake((g_win.bounds.size.width - w)/2, (g_win.bounds.size.height - h)/2, w, h)];
        g_menuPanel.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.1 alpha:0.95];
        g_menuPanel.layer.cornerRadius = 12;
        g_menuPanel.layer.borderWidth = 1;
        g_menuPanel.layer.borderColor = [UIColor greenColor].CGColor;

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 15, w, 30)];
        title.text = @"KUBOOM MENU";
        title.textColor = [UIColor greenColor];
        title.textAlignment = NSTextAlignmentCenter;
        title.font = [UIFont boldSystemFontOfSize:20];
        [g_menuPanel addSubview:title];

        CGFloat startY = 60;
        
        // 1. ESP
        UILabel *lblESP = [[UILabel alloc] initWithFrame:CGRectMake(20, startY, 200, 30)];
        lblESP.text = @"ESP (Box)"; lblESP.textColor = [UIColor whiteColor]; lblESP.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblESP];
        UISwitch *swESP = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY, 51, 31)];
        swESP.onTintColor = [UIColor greenColor]; [swESP addTarget:self action:@selector(toggleESP:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swESP];

        // 2. Aimbot
        UILabel *lblAim = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 40, 200, 30)];
        lblAim.text = @"Silent Aimbot (Beta)"; lblAim.textColor = [UIColor whiteColor]; lblAim.font = [UIFont systemFontOfSize:14];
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

        // Nút Close
        UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        closeBtn.frame = CGRectMake(w - 50, 10, 40, 30);
        [closeBtn setTitle:@"X" forState:UIControlStateNormal];
        [closeBtn setTitleColor:[UIColor redColor] forState:UIControlStateNormal];
        closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [closeBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:closeBtn];

        [g_win.rootViewController.view addSubview:g_menuPanel];
    }
    g_menuPanel.hidden = !g_menuPanel.hidden;
    if (!g_menuPanel.hidden) [g_win.rootViewController.view bringSubviewToFront:g_menuPanel];
}

- (void)toggleESP:(UISwitch *)s { g_ESP = s.isOn; }
- (void)toggleAimbot:(UISwitch *)s { g_Aimbot = s.isOn; }
- (void)toggleBypass:(UISwitch *)s { g_Bypass = s.isOn; }

// --- LỚP VẼ ESP ---
- (void)setupESPOverlay {
    if (g_espOverlay) return;
    g_espOverlay = [[UIView alloc] initWithFrame:g_win.bounds];
    g_espOverlay.backgroundColor = [UIColor clearColor];
    g_espOverlay.userInteractionEnabled = NO; 
    [g_win.rootViewController.view insertSubview:g_espOverlay atIndex:0]; 
    
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer * _Nonnull timer) {
        // Xóa khung cũ
        for (UIView *v in g_espOverlay.subviews) { [v removeFromSuperview]; }
        
        if (!g_ESP || g_base == 0) return;

        void* cam = GetMainCamera();
        if (!cam) return;
        void* camTrans = GetTransform(cam);
        if (!camTrans) return;
        Vector3 camPos = GetPosition(camTrans);

        for (int i = 0; i < g_playerCount; i++) {
            void* player = g_playerControllers[i];
            if (!player) continue;
            
            void* trans = GetTransform(player);
            if (!trans) continue;
            
            Vector3 pos = GetPosition(trans);
            
            // LỌC LOCAL PLAYER: Tính khoảng cách từ Camera đến Player
            // Nếu khoảng cách < 1.5m => Đây là bản thân Bin -> Bỏ qua
            float distToCam = sqrtf(powf(pos.x - camPos.x, 2) + powf(pos.y - camPos.y, 2) + powf(pos.z - camPos.z, 2));
            if (distToCam < 1.5f) continue; 

            pos.y += 1.5f; // Đẩy toạ độ lên phần đầu
            Vector3 screenPos = WorldToScreen(cam, pos);
            
            // Nếu người chơi nằm trước Camera (Z > 0)
            if (screenPos.z > 0) {
                CGFloat screenX = screenPos.x;
                CGFloat screenY = g_win.bounds.size.height - screenPos.y; // Lật trục Y trên iOS
                
                // Vẽ khung đỏ
                UIView *box = [[UIView alloc] initWithFrame:CGRectMake(screenX - 20, screenY - 40, 40, 80)];
                box.layer.borderColor = [UIColor redColor].CGColor;
                box.layer.borderWidth = 1.5;
                [g_espOverlay addSubview:box];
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[KuboomMenu shared] setupUI];
            [[KuboomMenu shared] setupESPOverlay];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            InstallHooks();
        });
    }
}

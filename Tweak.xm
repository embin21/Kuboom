#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>

// ==========================================
// 1. FIX LỖI XOAY MÀN HÌNH (ÉP NGANG)
// ==========================================
@interface TweakRootVC : UIViewController
@end
@implementation TweakRootVC
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
@end

// ==========================================
// 2. FIX LỖI CHẶN CẢM ỨNG (XUYÊN THẤU)
// ==========================================
static UIButton *g_fab = nil;
static UIView *g_menuPanel = nil;

@interface PassthroughWindow : UIWindow
@end
@implementation PassthroughWindow
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (g_fab && !g_fab.hidden) {
        if ([g_fab pointInside:[g_fab convertPoint:point fromView:nil] withEvent:event]) return YES;
    }
    if (g_menuPanel && !g_menuPanel.hidden) {
        if ([g_menuPanel pointInside:[g_menuPanel convertPoint:point fromView:nil] withEvent:event]) return YES;
    }
    return NO; // Nhường cảm ứng cho game
}
@end

static PassthroughWindow *g_win = nil;

// ==========================================
// 3. TẠO GIAO DIỆN MENU
// ==========================================
@interface KuboomMenu : NSObject
+ (instancetype)shared;
- (void)setupUI;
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
    // Nếu Menu đã được tạo và vẫn đang hiển thị thì bỏ qua
    if (g_win && g_fab && g_fab.superview) return;

    // Lấy UIWindowScene (Bắt buộc trên iOS 15+)
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]] && sc.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)sc;
            break;
        }
    }
    if (!scene) return;

    // Tạo Cửa sổ đè lên game
    if (!g_win) {
        g_win = [[PassthroughWindow alloc] initWithWindowScene:scene];
        g_win.windowLevel = UIWindowLevelNormal + 100;
        g_win.backgroundColor = [UIColor clearColor];
        g_win.rootViewController = [[TweakRootVC alloc] init];
        g_win.rootViewController.view.backgroundColor = [UIColor clearColor];
        [g_win makeKeyAndVisible];
    }

    CGFloat screenW = g_win.bounds.size.width;
    CGFloat screenH = g_win.bounds.size.height;

    // Tạo Nút Nổi (Floating Button)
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
        CGFloat w = 300, h = 200;
        g_menuPanel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
        g_menuPanel.center = g_win.center;
        g_menuPanel.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.1 alpha:0.95];
        g_menuPanel.layer.cornerRadius = 12;
        g_menuPanel.layer.borderWidth = 1;
        g_menuPanel.layer.borderColor = [UIColor greenColor].CGColor;

        UILabel *lbl = [[UILabel alloc] initWithFrame:g_menuPanel.bounds];
        lbl.text = @"KUBOOM MENU";
        lbl.textColor = [UIColor greenColor];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.font = [UIFont boldSystemFontOfSize:20];
        [g_menuPanel addSubview:lbl];

        [g_win.rootViewController.view addSubview:g_menuPanel];
    }
    g_menuPanel.hidden = !g_menuPanel.hidden;
    if (!g_menuPanel.hidden) {
        [g_win.rootViewController.view bringSubviewToFront:g_menuPanel];
    }
}

@end

// ==========================================
// 4. KHỞI TẠO & DUY TRÌ MENU (CHỐNG BỊ ẨN)
// ==========================================
%ctor {
    @autoreleasepool {
        NSLog(@"[KuboomMenu] Tweak Loaded!");

        // Gắn Menu lần đầu sau 3 giây (chờ game load)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[KuboomMenu shared] setupUI];
        });

        // VÒNG LẶP BẢO VỆ: Cứ mỗi 2 giây kiểm tra lại, nếu bị game ẩn thì gắn lại
        [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
            [[KuboomMenu shared] setupUI];
        }];
    }
}

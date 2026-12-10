#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <string.h>
#import <stdint.h>
#import <math.h>
#import <QuartzCore/QuartzCore.h>

// ==========================================
// 1. CẤU HÌNH RVA DỰ PHÒNG (FALLBACK)
// ==========================================
uintptr_t g_base = 0;

#define RVA_PLAYER_UPDATE    0x3355D30 // Update() fallback
#define RVA_GET_TRANSFORM    0x4EEA7D0 // Component.get_transform() fallback
#define RVA_GET_POSITION     0x4EFB5FC // Transform.get_position() fallback
#define RVA_GET_MAIN_CAM     0x4EB69B4 // Camera.get_main() fallback
#define RVA_WORLD_TO_SCREEN  0x4EB606C // Camera.WorldToScreenPoint() fallback
#define RVA_VALIDATE_PVP     0x3360DEC // ValidatePVPDamage() fallback
#define RVA_APPLY_DAMAGE     0x3351970 // ApplyDamage() fallback

// RVA Aimbot / Vũ khí
#define RVA_CAN_AIM          0x33BE758 // CanAim()
#define RVA_CREATE_SHOT      0x3354264 // CreateShot()
#define RVA_WEAPON_SHOT      0x33B2E94 // WeaponShot()

// Hệ số bù lệch trục X nếu cần canh thêm
static const CGFloat kEspOffsetX = 0.0;

// ==========================================
// 2. LOGIC & BIẾN TOÀN CỤC
// ==========================================
typedef struct { float x, y, z; } Vector3;

bool g_ESP = false;
bool g_Aimbot = false;
bool g_Bypass = false;
bool g_AutoUpdate = true;

static volatile int g_updateCalls = 0;
static volatile int g_validateCalls = 0;
static volatile int g_applyDamageCalls = 0;
static volatile int g_aimCalls = 0;
static volatile int g_shotCalls = 0;
static int g_autoRefreshCount = 0;
static BOOL g_hookInstalled = NO;

static uintptr_t g_addrUpdate = 0;
static uintptr_t g_addrValidate = 0;
static uintptr_t g_addrApplyDmg = 0;
static NSString *g_addrModeText = @"Addr: --";

static NSString *g_hookStatusText = @"Hook: Dang cho khoi tao...";
static NSString *g_scannedClassesSummary = @"Scan: Chua quet";
static NSString *g_autoStatusSummary = @"Auto: San sang";

// Bán kính vòng tròn tâm
static CGFloat g_circleRadius = 48.0;
static const CGFloat kMinCircleRadius = 12.0;
static const CGFloat kMaxCircleRadius = 180.0;
static const CGFloat kCircleStep = 6.0;

// Mục tiêu đang được Aimbot chọn trong vòng tròn
static BOOL g_hasAimTarget = NO;
static CGPoint g_aimTargetScreen = {0, 0};
static Vector3 g_aimTargetWorld = {0, 0, 0};
static int g_aimTargetIdx = -1;

#define MAX_PLAYERS 32
static void* g_playerControllers[MAX_PLAYERS];
static int g_playerCount = 0;

// ==========================================
// 2B. IL2CPP RUNTIME RESOLVER & SCANNER
// ==========================================
typedef void Il2CppDomain;
typedef void Il2CppAssembly;
typedef void Il2CppImage;
typedef void Il2CppClass;
typedef void Il2CppType;
typedef void Il2CppObject;
typedef void Il2CppArray;
typedef void MethodInfo;

typedef Il2CppDomain* (*fn_il2cpp_domain_get)(void);
typedef const Il2CppAssembly** (*fn_il2cpp_domain_get_assemblies)(const Il2CppDomain* domain, size_t* size);
typedef const Il2CppImage* (*fn_il2cpp_assembly_get_image)(const Il2CppAssembly* assembly);
typedef const char* (*fn_il2cpp_image_get_name)(const Il2CppImage* image);
typedef size_t (*fn_il2cpp_image_get_class_count)(const Il2CppImage* image);
typedef Il2CppClass* (*fn_il2cpp_image_get_class)(const Il2CppImage* image, size_t index);
typedef Il2CppClass* (*fn_il2cpp_class_from_name)(const Il2CppImage* image, const char* namespaze, const char* name);
typedef const char* (*fn_il2cpp_class_get_name)(Il2CppClass* klass);
typedef const char* (*fn_il2cpp_class_get_namespace)(Il2CppClass* klass);
typedef const Il2CppType* (*fn_il2cpp_class_get_type)(Il2CppClass* klass);
typedef Il2CppObject* (*fn_il2cpp_type_get_object)(const Il2CppType* type);
typedef const MethodInfo* (*fn_il2cpp_class_get_method_from_name)(Il2CppClass* klass, const char* name, int argsCount);
typedef Il2CppObject* (*fn_il2cpp_runtime_invoke)(const MethodInfo* method, void* obj, void** params, Il2CppObject** exc);
typedef uint32_t (*fn_il2cpp_array_length)(Il2CppArray* array);
typedef void* (*fn_il2cpp_object_unbox)(Il2CppObject* obj);

static BOOL g_il2cppApiReady = NO;
static fn_il2cpp_domain_get p_domain_get = NULL;
static fn_il2cpp_domain_get_assemblies p_domain_get_assemblies = NULL;
static fn_il2cpp_assembly_get_image p_assembly_get_image = NULL;
static fn_il2cpp_image_get_name p_image_get_name = NULL;
static fn_il2cpp_image_get_class_count p_image_get_class_count = NULL;
static fn_il2cpp_image_get_class p_image_get_class = NULL;
static fn_il2cpp_class_from_name p_class_from_name = NULL;
static fn_il2cpp_class_get_name p_class_get_name = NULL;
static fn_il2cpp_class_get_namespace p_class_get_namespace = NULL;
static fn_il2cpp_class_get_type p_class_get_type = NULL;
static fn_il2cpp_type_get_object p_type_get_object = NULL;
static fn_il2cpp_class_get_method_from_name p_class_get_method_from_name = NULL;
static fn_il2cpp_runtime_invoke p_runtime_invoke = NULL;
static fn_il2cpp_array_length p_array_length = NULL;
static fn_il2cpp_object_unbox p_object_unbox = NULL;

static void InitIl2CppScanAPI(void) {
    if (g_il2cppApiReady) return;

    p_domain_get = (fn_il2cpp_domain_get)dlsym(RTLD_DEFAULT, "il2cpp_domain_get");
    p_domain_get_assemblies = (fn_il2cpp_domain_get_assemblies)dlsym(RTLD_DEFAULT, "il2cpp_domain_get_assemblies");
    p_assembly_get_image = (fn_il2cpp_assembly_get_image)dlsym(RTLD_DEFAULT, "il2cpp_assembly_get_image");
    p_image_get_name = (fn_il2cpp_image_get_name)dlsym(RTLD_DEFAULT, "il2cpp_image_get_name");
    p_image_get_class_count = (fn_il2cpp_image_get_class_count)dlsym(RTLD_DEFAULT, "il2cpp_image_get_class_count");
    p_image_get_class = (fn_il2cpp_image_get_class)dlsym(RTLD_DEFAULT, "il2cpp_image_get_class");
    p_class_from_name = (fn_il2cpp_class_from_name)dlsym(RTLD_DEFAULT, "il2cpp_class_from_name");
    p_class_get_name = (fn_il2cpp_class_get_name)dlsym(RTLD_DEFAULT, "il2cpp_class_get_name");
    p_class_get_namespace = (fn_il2cpp_class_get_namespace)dlsym(RTLD_DEFAULT, "il2cpp_class_get_namespace");
    p_class_get_type = (fn_il2cpp_class_get_type)dlsym(RTLD_DEFAULT, "il2cpp_class_get_type");
    p_type_get_object = (fn_il2cpp_type_get_object)dlsym(RTLD_DEFAULT, "il2cpp_type_get_object");
    p_class_get_method_from_name = (fn_il2cpp_class_get_method_from_name)dlsym(RTLD_DEFAULT, "il2cpp_class_get_method_from_name");
    p_runtime_invoke = (fn_il2cpp_runtime_invoke)dlsym(RTLD_DEFAULT, "il2cpp_runtime_invoke");
    p_array_length = (fn_il2cpp_array_length)dlsym(RTLD_DEFAULT, "il2cpp_array_length");
    p_object_unbox = (fn_il2cpp_object_unbox)dlsym(RTLD_DEFAULT, "il2cpp_object_unbox");

    if (p_domain_get && p_domain_get_assemblies && p_assembly_get_image &&
        p_image_get_name && p_image_get_class_count && p_image_get_class &&
        p_class_get_name && p_class_get_type && p_type_get_object &&
        p_class_get_method_from_name && p_runtime_invoke && p_array_length) {
        g_il2cppApiReady = YES;
    }
}

static BOOL IsValidVec3(Vector3 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z) &&
           fabsf(v.x) < 100000.0f && fabsf(v.y) < 100000.0f && fabsf(v.z) < 100000.0f;
}

static const MethodInfo* FindMethodInImage(const char *imageFilter, const char *namespaze, const char *className, const char *methodName, int argsCount) {
    InitIl2CppScanAPI();
    if (!g_il2cppApiReady || !p_domain_get || !p_domain_get_assemblies || !p_assembly_get_image || !p_image_get_name || !p_class_from_name || !p_class_get_method_from_name) {
        return NULL;
    }

    Il2CppDomain *domain = p_domain_get();
    if (!domain) return NULL;

    size_t asmCount = 0;
    const Il2CppAssembly **assemblies = p_domain_get_assemblies(domain, &asmCount);
    if (!assemblies) return NULL;

    for (size_t i = 0; i < asmCount; i++) {
        const Il2CppImage *img = p_assembly_get_image(assemblies[i]);
        if (!img) continue;
        const char *imgName = p_image_get_name(img);
        if (!imgName || strstr(imgName, imageFilter) == NULL) continue;

        Il2CppClass *klass = p_class_from_name(img, namespaze ?: "", className);
        if (!klass) continue;

        const MethodInfo *method = p_class_get_method_from_name(klass, methodName, argsCount);
        if (method) return method;
    }
    return NULL;
}

static BOOL ContainsKeywordCaseInsensitive(const char *str) {
    if (!str) return NO;
    const char *keywords[] = {
        "PlayerScript", "Pawn", "Player", "Character", "Bot", "Unit", "Actor",
        "Controller", "Health", "Damage", "Weapon", "Match", "Battle"
    };
    size_t count = sizeof(keywords) / sizeof(keywords[0]);
    for (size_t i = 0; i < count; i++) {
        if (strcasestr(str, keywords[i]) != NULL) {
            return YES;
        }
    }
    return NO;
}

static const MethodInfo* GetFindObjectsOfTypeMethod(void) {
    return FindMethodInImage("UnityEngine.CoreModule", "UnityEngine", "Object", "FindObjectsOfType", 1);
}

static BOOL LooksLikeHeapPointer64(uintptr_t ptr) {
    return (ptr >= 0x100000000ULL && ptr <= 0x3000000000ULL && ((ptr & 0x7) == 0));
}

// ==========================================
// 2B-1. KIỂM TRA MÁU / TRẠNG THÁI SỐNG (Pawn / PlayerScript)
// ==========================================
static int32_t GetEntityHealth(void* instance) {
    if (!LooksLikeHeapPointer64((uintptr_t)instance)) return -1;

    InitIl2CppScanAPI();
    if (!g_il2cppApiReady || !p_domain_get || !p_domain_get_assemblies ||
        !p_assembly_get_image || !p_image_get_name || !p_class_from_name ||
        !p_class_get_method_from_name || !p_runtime_invoke || !p_object_unbox) {
        return -1;
    }

    static const MethodInfo *mGetHP = NULL;
    static BOOL searchedHP = NO;
    if (!searchedHP) {
        searchedHP = YES;
        Il2CppDomain *domain = p_domain_get();
        size_t asmCount = 0;
        const Il2CppAssembly **assemblies = domain ? p_domain_get_assemblies(domain, &asmCount) : NULL;
        for (size_t i = 0; assemblies && i < asmCount; i++) {
            const Il2CppImage *img = p_assembly_get_image(assemblies[i]);
            const char *imgName = img ? p_image_get_name(img) : NULL;
            if (!imgName || strstr(imgName, "Assembly-CSharp") == NULL) continue;

            Il2CppClass *klass = p_class_from_name(img, "", "PlayerScript");
            if (!klass) klass = p_class_from_name(img, "", "Pawn");
            if (klass) {
                mGetHP = p_class_get_method_from_name(klass, "GetHealth", 0);
                if (mGetHP) break;
            }
        }
    }

    if (mGetHP) {
        Il2CppObject *exc = NULL;
        Il2CppObject *res = p_runtime_invoke(mGetHP, instance, NULL, &exc);
        if (!exc && res) {
            void *unboxed = p_object_unbox(res);
            if (unboxed) {
                return *(int32_t *)unboxed;
            }
        }
    }
    return -1;
}

static BOOL IsEntityAlive(void* instance, int32_t *outHP) {
    int32_t hp = GetEntityHealth(instance);
    if (outHP) *outHP = hp;
    if (hp >= 0) {
        return (hp > 0) ? YES : NO;
    }
    return YES;
}

static int PopulatePlayersFromIl2CppArray(Il2CppArray *arr, uint32_t len) {
    if (!arr || len == 0) return 0;

    const ptrdiff_t candidateOffsets[] = { 0x20, 0x18 };
    int bestCount = 0;
    void* bestList[MAX_PLAYERS];

    for (size_t o = 0; o < sizeof(candidateOffsets) / sizeof(candidateOffsets[0]); o++) {
        int currentCount = 0;
        const uint8_t *baseData = ((const uint8_t *)arr) + candidateOffsets[o];
        uint32_t cap = MIN(len, (uint32_t)MAX_PLAYERS);

        for (uint32_t idx = 0; idx < cap; idx++) {
            uintptr_t rawVal = 0;
            memcpy(&rawVal, baseData + (idx * sizeof(uintptr_t)), sizeof(uintptr_t));
            if (LooksLikeHeapPointer64(rawVal)) {
                bestList[currentCount++] = (void *)rawVal;
            }
        }

        if (currentCount > bestCount) {
            bestCount = currentCount;
            for (int k = 0; k < bestCount; k++) {
                g_playerControllers[k] = bestList[k];
            }
        }
    }

    if (bestCount > 0) {
        g_playerCount = bestCount;
    }
    return bestCount;
}

static uintptr_t ResolveMethodPointerDynamic(const char *imageFilter, const char *namespaze, const char *className, const char *methodName, int argsCount, BOOL *outFromDyn) {
    if (outFromDyn) *outFromDyn = NO;
    typedef void* (*fn_il2cpp_method_get_pointer)(const MethodInfo* method);
    static fn_il2cpp_method_get_pointer p_method_get_pointer = NULL;
    if (!p_method_get_pointer) {
        p_method_get_pointer = (fn_il2cpp_method_get_pointer)dlsym(RTLD_DEFAULT, "il2cpp_method_get_pointer");
    }
    if (!p_method_get_pointer) return 0;

    const MethodInfo *method = FindMethodInImage(imageFilter, namespaze, className, methodName, argsCount);
    if (!method) return 0;

    void *ptr = p_method_get_pointer(method);
    if (ptr) {
        if (outFromDyn) *outFromDyn = YES;
        return (uintptr_t)ptr;
    }
    return 0;
}

static void AutoRefreshMatchEntities(void) {
    if (!g_AutoUpdate) {
        g_autoStatusSummary = @"Auto: OFF";
        return;
    }

    InitIl2CppScanAPI();
    const MethodInfo *findObjectsMethod = GetFindObjectsOfTypeMethod();
    if (!g_il2cppApiReady || !findObjectsMethod || !p_domain_get || !p_domain_get_assemblies || !p_assembly_get_image || !p_image_get_name) {
        g_autoStatusSummary = @"Auto: Cho IL2CPP";
        return;
    }

    Il2CppDomain *domain = p_domain_get();
    if (!domain) return;

    size_t asmCount = 0;
    const Il2CppAssembly **assemblies = p_domain_get_assemblies(domain, &asmCount);
    if (!assemblies) return;

    // Ưu tiên PlayerScript và Pawn trước
    const char *priorityClasses[] = {
        "PlayerScript", "Pawn", "ControllerMoveScript", "PlayerController", "BattleControllerScript"
    };

    int foundTotal = 0;
    int populatedCount = 0;
    NSString *activeTag = @"None";

    for (size_t i = 0; i < asmCount; i++) {
        const Il2CppImage *img = p_assembly_get_image(assemblies[i]);
        if (!img) continue;
        const char *imgName = p_image_get_name(img);
        if (!imgName || strstr(imgName, "Assembly-CSharp") == NULL) continue;

        for (size_t p = 0; p < sizeof(priorityClasses) / sizeof(priorityClasses[0]); p++) {
            Il2CppClass *klass = p_class_from_name ? p_class_from_name(img, "", priorityClasses[p]) : NULL;
            if (!klass) continue;

            const Il2CppType *clsType = p_class_get_type(klass);
            Il2CppObject *typeObj = clsType ? p_type_get_object(clsType) : NULL;
            if (!typeObj) continue;

            void *args[1] = { typeObj };
            Il2CppObject *exc = NULL;
            Il2CppArray *arr = (Il2CppArray *)p_runtime_invoke(findObjectsMethod, NULL, args, &exc);
            if (!exc && arr) {
                uint32_t len = p_array_length(arr);
                if (len > 0) {
                    foundTotal = (int)len;
                    if (strcmp(priorityClasses[p], "PlayerScript") == 0 ||
                        strcmp(priorityClasses[p], "Pawn") == 0 ||
                        strcmp(priorityClasses[p], "ControllerMoveScript") == 0 ||
                        strcmp(priorityClasses[p], "PlayerController") == 0) {
                        populatedCount = PopulatePlayersFromIl2CppArray(arr, len);
                    }
                    activeTag = [NSString stringWithFormat:@"%s(%u->%d)", priorityClasses[p], len, populatedCount];
                    break;
                }
            }
        }
        if (foundTotal > 0) break;
    }

    g_autoRefreshCount++;
    g_autoStatusSummary = [NSString stringWithFormat:@"Auto(#%d): %@", g_autoRefreshCount, activeTag];
}

static NSString* ScanActiveMatchClasses(void) {
    InitIl2CppScanAPI();
    if (!g_il2cppApiReady) {
        return @"Scan: Khong tim thay IL2CPP API";
    }

    Il2CppDomain *domain = p_domain_get();
    if (!domain) {
        return @"Scan: Domain NULL";
    }

    const MethodInfo *findObjectsMethod = GetFindObjectsOfTypeMethod();
    size_t asmCount = 0;
    const Il2CppAssembly **assemblies = p_domain_get_assemblies(domain, &asmCount);
    if (!assemblies) {
        return @"Scan: Assembly NULL";
    }

    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    int checkedClasses = 0;

    for (size_t i = 0; i < asmCount; i++) {
        const Il2CppImage *img = p_assembly_get_image(assemblies[i]);
        if (!img) continue;

        const char *imgName = p_image_get_name(img);
        if (!imgName || strstr(imgName, "Assembly-CSharp") == NULL) continue;

        size_t clsCount = p_image_get_class_count(img);
        for (size_t c = 0; c < clsCount; c++) {
            Il2CppClass *klass = p_image_get_class(img, c);
            if (!klass) continue;

            const char *clsName = p_class_get_name(klass);
            if (!ContainsKeywordCaseInsensitive(clsName)) continue;

            checkedClasses++;
            if (checkedClasses > 180) break;

            uint32_t instanceCount = 0;
            if (findObjectsMethod) {
                const Il2CppType *clsType = p_class_get_type(klass);
                Il2CppObject *typeObj = clsType ? p_type_get_object(clsType) : NULL;
                if (typeObj) {
                    void *args[1] = { typeObj };
                    Il2CppObject *exc = NULL;
                    Il2CppArray *arr = (Il2CppArray *)p_runtime_invoke(findObjectsMethod, NULL, args, &exc);
                    if (!exc && arr) {
                        instanceCount = p_array_length(arr);
                        if (instanceCount > 0 &&
                            (strcmp(clsName, "PlayerScript") == 0 || strcmp(clsName, "Pawn") == 0)) {
                            PopulatePlayersFromIl2CppArray(arr, instanceCount);
                        }
                    }
                }
            }

            if (instanceCount > 0) {
                [hits addObject:[NSString stringWithFormat:@"%s(%u)", clsName, instanceCount]];
                NSLog(@"[KuboomScan] Active Class: %s | Instances: %u", clsName, instanceCount);
                if (hits.count >= 6) break;
            }
        }
        if (checkedClasses > 180 || hits.count >= 6) break;
    }

    if (hits.count == 0) {
        return [NSString stringWithFormat:@"Scan (%d cls): 0 instance", checkedClasses];
    }
    return [NSString stringWithFormat:@"Scan: %@", [hits componentsJoinedByString:@", "]];
}

// ==========================================
// 2C. GỌI HÀM GAME AN TOÀN
// ==========================================
static void* GetTransform(void* instance) {
    if (!g_base || !LooksLikeHeapPointer64((uintptr_t)instance)) return NULL;

    static const MethodInfo *mGetTrans = NULL;
    if (!mGetTrans) mGetTrans = FindMethodInImage("UnityEngine.CoreModule", "UnityEngine", "Component", "get_transform", 0);
    if (mGetTrans && p_runtime_invoke) {
        Il2CppObject *exc = NULL;
        Il2CppObject *res = p_runtime_invoke(mGetTrans, instance, NULL, &exc);
        if (!exc && LooksLikeHeapPointer64((uintptr_t)res)) {
            return (void*)res;
        }
    }
    return ((void*(*)(void*))(g_base + RVA_GET_TRANSFORM))(instance);
}

static Vector3 GetPosition(void* transform) {
    Vector3 zero = {0, 0, 0};
    if (!g_base || !LooksLikeHeapPointer64((uintptr_t)transform)) return zero;

    static const MethodInfo *mGetPos = NULL;
    if (!mGetPos) mGetPos = FindMethodInImage("UnityEngine.CoreModule", "UnityEngine", "Transform", "get_position", 0);
    if (mGetPos && p_runtime_invoke && p_object_unbox) {
        Il2CppObject *exc = NULL;
        Il2CppObject *res = p_runtime_invoke(mGetPos, transform, NULL, &exc);
        if (!exc && res) {
            void *unboxed = p_object_unbox(res);
            if (unboxed) {
                Vector3 v = *(Vector3 *)unboxed;
                if (IsValidVec3(v)) return v;
            }
        }
    }
    Vector3 fallback = ((Vector3(*)(void*))(g_base + RVA_GET_POSITION))(transform);
    return IsValidVec3(fallback) ? fallback : zero;
}

static void* GetMainCamera(void) {
    if (!g_base) return NULL;

    static const MethodInfo *mGetCam = NULL;
    if (!mGetCam) mGetCam = FindMethodInImage("UnityEngine.CoreModule", "UnityEngine", "Camera", "get_main", 0);
    if (mGetCam && p_runtime_invoke) {
        Il2CppObject *exc = NULL;
        Il2CppObject *res = p_runtime_invoke(mGetCam, NULL, NULL, &exc);
        if (!exc && LooksLikeHeapPointer64((uintptr_t)res)) {
            return (void*)res;
        }
    }
    return ((void*(*)(void))(g_base + RVA_GET_MAIN_CAM))();
}

static Vector3 WorldToScreen(void* cam, Vector3 pos) {
    Vector3 zero = {0, 0, 0};
    if (!g_base || !LooksLikeHeapPointer64((uintptr_t)cam) || !IsValidVec3(pos)) return zero;

    Vector3 direct = ((Vector3(*)(void*, Vector3))(g_base + RVA_WORLD_TO_SCREEN))(cam, pos);
    if (IsValidVec3(direct)) return direct;

    return zero;
}

// Hook Update
static void (*orig_PlayerController_Update)(void* instance);
static void hook_PlayerController_Update(void* instance) {
    g_updateCalls++;
    if (LooksLikeHeapPointer64((uintptr_t)instance)) {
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

// Hook Bypass ValidatePVPDamage
static bool (*orig_ValidatePVPDamage)(void* instance, void* a, void* b);
static bool hook_ValidatePVPDamage(void* instance, void* a, void* b) {
    g_validateCalls++;
    if (g_Bypass && instance != NULL) return true;
    if (orig_ValidatePVPDamage) {
        return orig_ValidatePVPDamage(instance, a, b);
    }
    return false;
}

// Hook đếm ApplyDamage
static void (*orig_ApplyDamage)(void* instance, void* a, void* b, void* c);
static void hook_ApplyDamage(void* instance, void* a, void* b, void* c) {
    g_applyDamageCalls++;
    if (orig_ApplyDamage) {
        orig_ApplyDamage(instance, a, b, c);
    }
}

// Hook CanAim()
static bool (*orig_CanAim)(void* instance);
static bool hook_CanAim(void* instance) {
    g_aimCalls++;
    if (g_Aimbot && g_hasAimTarget && LooksLikeHeapPointer64((uintptr_t)instance)) {
        return true;
    }
    if (orig_CanAim) {
        return orig_CanAim(instance);
    }
    return false;
}

// Hook CreateShot() & WeaponShot()
static void (*orig_CreateShot)(void* instance, void* a, void* b);
static void hook_CreateShot(void* instance, void* a, void* b) {
    g_shotCalls++;
    if (orig_CreateShot) {
        orig_CreateShot(instance, a, b);
    }
}

static void (*orig_WeaponShot)(void* instance, void* a, void* b);
static void hook_WeaponShot(void* instance, void* a, void* b) {
    g_shotCalls++;
    if (orig_WeaponShot) {
        orig_WeaponShot(instance, a, b);
    }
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

    BOOL dynU = NO, dynV = NO, dynD = NO;
    g_addrUpdate = ResolveMethodPointerDynamic("Assembly-CSharp", "", "PlayerScript", "Update", 0, &dynU);
    if (!g_addrUpdate) g_addrUpdate = ResolveMethodPointerDynamic("Assembly-CSharp", "", "Pawn", "Update", 0, &dynU);
    if (!g_addrUpdate) g_addrUpdate = ResolveMethodPointerDynamic("Assembly-CSharp", "", "ControllerMoveScript", "PhyUpdate", 0, &dynU);
    if (!g_addrUpdate) g_addrUpdate = ResolveMethodPointerDynamic("Assembly-CSharp", "", "PlayerController", "Update", 0, &dynU);
    if (!g_addrUpdate) g_addrUpdate = g_base + RVA_PLAYER_UPDATE;

    g_addrValidate = ResolveMethodPointerDynamic("Assembly-CSharp", "", "DamageListener", "ValidatePVPDamage", 2, &dynV);
    if (!g_addrValidate) g_addrValidate = g_base + RVA_VALIDATE_PVP;

    g_addrApplyDmg = ResolveMethodPointerDynamic("Assembly-CSharp", "", "DamageListener", "ApplyDamage", 3, &dynD);
    if (!g_addrApplyDmg) g_addrApplyDmg = g_base + RVA_APPLY_DAMAGE;

    g_addrModeText = [NSString stringWithFormat:@"U:0x%lx(%@) V:0x%lx(%@)",
        (unsigned long)(g_addrUpdate - g_base), dynU ? @"dyn" : @"rva",
        (unsigned long)(g_addrValidate - g_base), dynV ? @"dyn" : @"rva"];

    MSHookFunction((void*)g_addrUpdate, (void*)hook_PlayerController_Update, (void**)&orig_PlayerController_Update);
    MSHookFunction((void*)g_addrValidate, (void*)hook_ValidatePVPDamage, (void**)&orig_ValidatePVPDamage);
    MSHookFunction((void*)g_addrApplyDmg, (void*)hook_ApplyDamage, (void**)&orig_ApplyDamage);

    MSHookFunction((void*)(g_base + RVA_CAN_AIM), (void*)hook_CanAim, (void**)&orig_CanAim);
    MSHookFunction((void*)(g_base + RVA_CREATE_SHOT), (void*)hook_CreateShot, (void**)&orig_CreateShot);
    MSHookFunction((void*)(g_base + RVA_WEAPON_SHOT), (void*)hook_WeaponShot, (void**)&orig_WeaponShot);

    g_hookInstalled = YES;
    g_hookStatusText = [NSString stringWithFormat:@"Hook: OK (Base 0x%lx)", g_base];
    NSLog(@"[Kuboom] Hooked Upd:0x%lx Val:0x%lx Dmg:0x%lx Aim:0x%x Shot:0x%x/0x%x | Base:0x%lx",
          g_addrUpdate, g_addrValidate, g_addrApplyDmg, RVA_CAN_AIM, RVA_CREATE_SHOT, RVA_WEAPON_SHOT, g_base);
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
static UILabel *g_debugLabel = nil;
static UILabel *g_circleLabel = nil;
static UILabel *g_hookBannerLabel = nil;
static CAShapeLayer *g_centerCircleLayer = nil;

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
- (void)scanMatchClasses;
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

    g_hookBannerLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, 395, 26)];
    g_hookBannerLabel.backgroundColor = [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:0.75];
    g_hookBannerLabel.textColor = [UIColor greenColor];
    g_hookBannerLabel.font = [UIFont fontWithName:@"Menlo-Bold" size:11] ?: [UIFont boldSystemFontOfSize:11];
    g_hookBannerLabel.layer.cornerRadius = 6;
    g_hookBannerLabel.layer.borderWidth = 1;
    g_hookBannerLabel.layer.borderColor = [UIColor greenColor].CGColor;
    g_hookBannerLabel.clipsToBounds = YES;
    g_hookBannerLabel.textAlignment = NSTextAlignmentLeft;
    g_hookBannerLabel.text = [NSString stringWithFormat:@" %@ | Plr:%d Aim:%d Shot:%d",
        g_hookStatusText, g_playerCount, g_aimCalls, g_shotCalls];
    g_hookBannerLabel.userInteractionEnabled = NO;

    [g_win.rootViewController.view addSubview:g_hookBannerLabel];
    [g_win.rootViewController.view bringSubviewToFront:g_hookBannerLabel];
}

- (void)refreshHookBanner {
    if (!g_hookBannerLabel) return;
    NSString *lockInfo = (g_Aimbot && g_hasAimTarget) ? [NSString stringWithFormat:@" Lock:#%d", g_aimTargetIdx] : @"";
    g_hookBannerLabel.text = [NSString stringWithFormat:@" %@ | Plr:%d Aim:%d Shot:%d%@",
        g_hookStatusText, g_playerCount, g_aimCalls, g_shotCalls, lockInfo];
}

- (void)refreshDebugText {
    if (!g_debugLabel) return;
    NSString *targetStr = (g_Aimbot && g_hasAimTarget)
        ? [NSString stringWithFormat:@"Lock: #%d (%.0f,%.0f)", g_aimTargetIdx, g_aimTargetScreen.x, g_aimTargetScreen.y]
        : @"Lock: None";
    g_debugLabel.text = [NSString stringWithFormat:
        @"[Debug]\nBase: 0x%lx | Plr: %d\nUpd:%d Val:%d Dmg:%d Aim:%d Shot:%d\n%@\nESP:%@ Aim:%@ R:%.0f Byp:%@\n%@\n%@\n%@",
        g_base, g_playerCount, g_updateCalls, g_validateCalls, g_applyDamageCalls, g_aimCalls, g_shotCalls,
        g_addrModeText,
        g_ESP?@"ON":@"OFF", g_Aimbot?@"ON":@"OFF", g_circleRadius, g_Bypass?@"ON":@"OFF",
        targetStr, g_autoStatusSummary, g_scannedClassesSummary];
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

- (void)scanMatchClasses {
    g_scannedClassesSummary = @"Scan: Dang quet...";
    [self refreshDebugText];
    dispatch_async(dispatch_get_main_queue(), ^{
        g_scannedClassesSummary = ScanActiveMatchClasses();
        [self refreshDebugText];
    });
}

- (void)toggleMenu {
    if (!g_menuPanel) {
        CGFloat w = 340, h = 490;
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

        UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        closeBtn.frame = CGRectMake(w - 50, 10, 40, 30);
        [closeBtn setTitle:@"X" forState:UIControlStateNormal];
        [closeBtn setTitleColor:[UIColor redColor] forState:UIControlStateNormal];
        closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [closeBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:closeBtn];

        CGFloat startY = 54;

        UILabel *lblESP = [[UILabel alloc] initWithFrame:CGRectMake(20, startY, 200, 28)];
        lblESP.text = @"ESP (Box + Line)"; lblESP.textColor = [UIColor whiteColor]; lblESP.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblESP];
        UISwitch *swESP = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY - 1, 51, 31)];
        swESP.onTintColor = [UIColor greenColor]; [swESP addTarget:self action:@selector(toggleESP:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swESP];

        UILabel *lblAim = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 35, 200, 28)];
        lblAim.text = @"Silent Aimbot"; lblAim.textColor = [UIColor whiteColor]; lblAim.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblAim];
        UISwitch *swAim = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY + 34, 51, 31)];
        swAim.onTintColor = [UIColor greenColor]; [swAim addTarget:self action:@selector(toggleAimbot:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swAim];

        UILabel *lblBypass = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 70, 200, 28)];
        lblBypass.text = @"Bypass Server Check"; lblBypass.textColor = [UIColor whiteColor]; lblBypass.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblBypass];
        UISwitch *swBypass = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY + 69, 51, 31)];
        swBypass.onTintColor = [UIColor greenColor]; [swBypass addTarget:self action:@selector(toggleBypass:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swBypass];

        UILabel *lblAuto = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 105, 200, 28)];
        lblAuto.text = @"Auto Update Match"; lblAuto.textColor = [UIColor whiteColor]; lblAuto.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:lblAuto];
        UISwitch *swAuto = [[UISwitch alloc] initWithFrame:CGRectMake(w - 70, startY + 104, 51, 31)];
        swAuto.on = g_AutoUpdate;
        swAuto.onTintColor = [UIColor greenColor]; [swAuto addTarget:self action:@selector(toggleAutoUpdate:) forControlEvents:UIControlEventValueChanged];
        [g_menuPanel addSubview:swAuto];

        g_circleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 142, 195, 28)];
        g_circleLabel.text = [NSString stringWithFormat:@"Circle Size (R: %.0f)", g_circleRadius];
        g_circleLabel.textColor = [UIColor whiteColor];
        g_circleLabel.font = [UIFont systemFontOfSize:14];
        [g_menuPanel addSubview:g_circleLabel];

        UIButton *btnMinus = [UIButton buttonWithType:UIButtonTypeSystem];
        btnMinus.frame = CGRectMake(w - 115, startY + 142, 42, 28);
        btnMinus.backgroundColor = [UIColor colorWithRed:0.2 green:0.2 blue:0.24 alpha:1.0];
        btnMinus.layer.cornerRadius = 6;
        [btnMinus setTitle:@"-" forState:UIControlStateNormal];
        [btnMinus setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btnMinus.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [btnMinus addTarget:self action:@selector(decreaseCircle) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:btnMinus];

        UIButton *btnPlus = [UIButton buttonWithType:UIButtonTypeSystem];
        btnPlus.frame = CGRectMake(w - 65, startY + 142, 42, 28);
        btnPlus.backgroundColor = [UIColor colorWithRed:0.2 green:0.2 blue:0.24 alpha:1.0];
        btnPlus.layer.cornerRadius = 6;
        [btnPlus setTitle:@"+" forState:UIControlStateNormal];
        [btnPlus setTitleColor:[UIColor greenColor] forState:UIControlStateNormal];
        btnPlus.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [btnPlus addTarget:self action:@selector(increaseCircle) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:btnPlus];

        UIButton *btnScan = [UIButton buttonWithType:UIButtonTypeSystem];
        btnScan.frame = CGRectMake(20, startY + 178, w - 40, 30);
        btnScan.backgroundColor = [UIColor colorWithRed:0.14 green:0.24 blue:0.16 alpha:1.0];
        btnScan.layer.cornerRadius = 6;
        btnScan.layer.borderWidth = 1;
        btnScan.layer.borderColor = [UIColor greenColor].CGColor;
        [btnScan setTitle:@"Scan Classes (In Match)" forState:UIControlStateNormal];
        [btnScan setTitleColor:[UIColor greenColor] forState:UIControlStateNormal];
        btnScan.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        [btnScan addTarget:self action:@selector(scanMatchClasses) forControlEvents:UIControlEventTouchUpInside];
        [g_menuPanel addSubview:btnScan];

        g_debugLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, startY + 214, w - 40, 205)];
        g_debugLabel.numberOfLines = 12;
        g_debugLabel.textColor = [UIColor yellowColor];
        g_debugLabel.font = [UIFont fontWithName:@"Courier" size:11];
        g_debugLabel.text = @"[Debug]\nDang cho hook...";
        [g_menuPanel addSubview:g_debugLabel];

        [g_win.rootViewController.view addSubview:g_menuPanel];

        [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
            AutoRefreshMatchEntities();
            [self refreshHookBanner];
            [self refreshDebugText];
        }];
    }
    g_menuPanel.hidden = !g_menuPanel.hidden;
    if (!g_menuPanel.hidden) [g_win.rootViewController.view bringSubviewToFront:g_menuPanel];
}

- (void)toggleESP:(UISwitch *)s { g_ESP = s.isOn; }
- (void)toggleAimbot:(UISwitch *)s {
    g_Aimbot = s.isOn;
    if (!g_Aimbot) g_hasAimTarget = NO;
}
- (void)toggleBypass:(UISwitch *)s { g_Bypass = s.isOn; }
- (void)toggleAutoUpdate:(UISwitch *)s {
    g_AutoUpdate = s.isOn;
    AutoRefreshMatchEntities();
    [self refreshDebugText];
}

- (void)updateCenterCircleInOverlay {
    if (!g_espOverlay || !g_win) return;
    g_espOverlay.frame = g_win.bounds;

    if (!g_centerCircleLayer) {
        g_centerCircleLayer = [CAShapeLayer layer];
        g_centerCircleLayer.fillColor = [UIColor clearColor].CGColor;
        g_centerCircleLayer.lineWidth = 1.5;
    }

    g_centerCircleLayer.strokeColor = (g_Aimbot && g_hasAimTarget) ? [UIColor redColor].CGColor : [UIColor greenColor].CGColor;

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

- (void)setupESPOverlay {
    if (g_espOverlay) return;
    g_espOverlay = [[UIView alloc] initWithFrame:g_win.bounds];
    g_espOverlay.backgroundColor = [UIColor clearColor];
    g_espOverlay.userInteractionEnabled = NO;
    [g_win.rootViewController.view insertSubview:g_espOverlay atIndex:0];
    [self updateCenterCircleInOverlay];
    [self setupHookBanner];

    [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer * _Nonnull timer) {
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

        g_hasAimTarget = NO;
        g_aimTargetIdx = -1;

        if ((!g_ESP && !g_Aimbot) || g_base == 0) return;

        void* cam = GetMainCamera();
        if (!cam) return;
        void* camTrans = GetTransform(cam);
        if (!camTrans) return;
        Vector3 camPos = GetPosition(camTrans);
        if (!IsValidVec3(camPos)) return;

        CGFloat screenH = g_espOverlay.bounds.size.height;
        CGFloat screenW = g_espOverlay.bounds.size.width;
        if (screenW <= 1.0 || screenH <= 1.0) return;

        CGPoint screenCenter = CGPointMake(screenW * 0.5, screenH * 0.5);
        CGFloat bestAimDist2D = g_circleRadius;

        for (int i = 0; i < g_playerCount; i++) {
            void* player = g_playerControllers[i];
            if (!LooksLikeHeapPointer64((uintptr_t)player)) continue;

            int32_t hp = -1;
            if (!IsEntityAlive(player, &hp)) continue;

            void* trans = GetTransform(player);
            if (!trans) continue;

            Vector3 pos = GetPosition(trans);
            if (!IsValidVec3(pos)) continue;

            float dx = pos.x - camPos.x;
            float dy = pos.y - camPos.y;
            float dz = pos.z - camPos.z;
            float dist = sqrtf(dx*dx + dy*dy + dz*dz);
            if (!isfinite(dist) || dist < 1.0f || dist > 250.0f) continue;

            Vector3 footWorld = { pos.x, pos.y, pos.z };
            Vector3 headWorld = { pos.x, pos.y + 1.65f, pos.z };

            Vector3 footScreen = WorldToScreen(cam, footWorld);
            if (footScreen.z <= 0.01f) continue;

            CGFloat footX = footScreen.x + kEspOffsetX;
            CGFloat footY = screenH - footScreen.y;
            if (!isfinite(footX) || !isfinite(footY)) continue;

            CGFloat boxH = MAX(18.0, MIN(220.0, 1800.0 / MAX(dist, 1.0f)));
            CGFloat boxW = MAX(12.0, boxH * 0.48);
            CGFloat centerX = footX;
            CGFloat topY = footY - boxH;

            if (centerX < -boxW || centerX > screenW + boxW) continue;

            CGPoint aimPt = CGPointMake(centerX, topY + boxH * 0.25);
            CGFloat dCenter = hypot(aimPt.x - screenCenter.x, aimPt.y - screenCenter.y);
            if (g_Aimbot && dCenter <= bestAimDist2D) {
                bestAimDist2D = dCenter;
                g_hasAimTarget = YES;
                g_aimTargetScreen = aimPt;
                g_aimTargetWorld = headWorld;
                g_aimTargetIdx = i;
            }

            if (g_ESP) {
                BOOL isLocked = (g_Aimbot && g_hasAimTarget && g_aimTargetIdx == i);
                UIColor *espColor = isLocked ? [UIColor greenColor] : [UIColor redColor];

                UIView *box = [[UIView alloc] initWithFrame:CGRectMake(centerX - boxW * 0.5, topY, boxW, boxH)];
                box.layer.borderColor = espColor.CGColor;
                box.layer.borderWidth = isLocked ? 2.0 : 1.5;

                UILabel *tag = [[UILabel alloc] initWithFrame:CGRectMake(0, -14, MAX(86.0, boxW + 46.0), 14)];
                if (hp >= 0) {
                    tag.text = [NSString stringWithFormat:@"#%d HP:%d %.0fm", i, hp, dist];
                } else {
                    tag.text = [NSString stringWithFormat:@"#%d %.0fm", i, dist];
                }
                tag.textColor = [UIColor yellowColor];
                tag.font = [UIFont systemFontOfSize:9];
                [box addSubview:tag];

                [g_espOverlay addSubview:box];

                CAShapeLayer *line = [CAShapeLayer layer];
                UIBezierPath *path = [UIBezierPath bezierPath];
                [path moveToPoint:CGPointMake(screenW * 0.5, 0.0)];
                [path addLineToPoint:CGPointMake(centerX, topY)];
                line.path = path.CGPath;
                line.strokeColor = espColor.CGColor;
                line.lineWidth = 1.0;
                [g_espOverlay.layer addSublayer:line];
            }
        }

        if (g_Aimbot && g_hasAimTarget) {
            CAShapeLayer *aimLine = [CAShapeLayer layer];
            UIBezierPath *aPath = [UIBezierPath bezierPath];
            [aPath moveToPoint:screenCenter];
            [aPath addLineToPoint:g_aimTargetScreen];
            aimLine.path = aPath.CGPath;
            aimLine.strokeColor = [UIColor greenColor].CGColor;
            aimLine.lineWidth = 1.5;
            [g_espOverlay.layer addSublayer:aimLine];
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

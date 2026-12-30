// AZA Telegram Extensiones - Grupo AZA
// Hace que las extensiones (Compartir) de un Telegram/Swiftgram re-firmado encuentren la cuenta.
//
// La app y sus extensiones piden la carpeta "group.<bundle id>", que no existe con otro certificado.
// Aqui se les da a todas la misma carpeta dentro de un App Group que la firma si tiene:
//     <App Group real>/AZATelegram/group.<bundle id>/
// Va inyectado en la app Y en la extension. Sin App Group en la firma no cambia nada.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

static NSString *const kData  = @"telegram-data";
static NSString *const kReady = @".aza-listo";
static NSString *const kShown = @"aza.ext.shown";

#pragma mark - Firma

static BOOL IsExtension(void) { return [NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]; }

// Ordenados, para que la app y la extension elijan siempre el mismo.
static NSArray<NSString *> *Groups(void) {
    static NSArray *groups;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray new];
        SecTaskRef task = SecTaskCreateFromSelf(NULL);
        if (task) {
            id value = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.application-groups"), NULL));
            if ([value isKindOfClass:NSArray.class]) {
                for (id g in value) if ([g isKindOfClass:NSString.class] && ![g containsString:@"*"]) [found addObject:g];
            }
            CFRelease(task);
        }
        groups = [found sortedArrayUsingSelector:@selector(compare:)];
    });
    return groups;
}

// El unico grupo que se redirige: "group." + bundle id de la app, que es como lo pide Telegram.
// Asi, si alguien inyecta este dylib en otra app (WhatsApp, por ejemplo), sus carpetas no se tocan.
static NSString *TelegramGroup(void) {
    NSString *base = NSBundle.mainBundle.bundleIdentifier;
    if (IsExtension()) base = base.stringByDeletingPathExtension;
    return [@"group." stringByAppendingString:base ?: @""];
}

#pragma mark - Carpeta compartida

typedef NSURL *(*ContainerIMP)(id, SEL, NSString *);
static ContainerIMP gFirst;   // la que habia al cargar este dylib
static ContainerIMP gNext;    // la ultima que no es nuestra (otro tweak puede engancharse despues)
static __thread int tDepth;   // evita el bucle si el otro tweak nos llama a nosotros

static NSURL *Previous(NSString *group) {
    tDepth++;
    NSURL *url = gNext(NSFileManager.defaultManager, @selector(containerURLForSecurityApplicationGroupIdentifier:), group);
    tDepth--;
    return url;
}

// <App Group real>/AZATelegram, o nil si la firma no da acceso a ninguno.
static NSURL *SharedRoot(void) {
    static NSURL *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSString *g in Groups()) {
            tDepth++;
            NSURL *url = gFirst(NSFileManager.defaultManager, @selector(containerURLForSecurityApplicationGroupIdentifier:), g);
            tDepth--;
            // Otro tweak puede devolver aqui una carpeta privada de la app: esa no sirve.
            if (![url.path containsString:@"/Shared/AppGroup/"]) url = Previous(g);
            if ([url.path containsString:@"/Shared/AppGroup/"]) {
                root = [url URLByAppendingPathComponent:@"AZATelegram" isDirectory:YES];
                [NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:nil];
                break;
            }
        }
    });
    return root;
}

static NSString *gResult = @"Telegram aún no ha pedido la carpeta";

static void Log(NSString *text) {
    NSLog(@"[AZAExt] %@", text);
    if (!IsExtension() || !SharedRoot()) return;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"dd/MM HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"%@ %@: %@", [f stringFromDate:NSDate.date], NSBundle.mainBundle.bundlePath.lastPathComponent, text];
    [line writeToURL:[SharedRoot() URLByAppendingPathComponent:@"extension.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static BOOL Exists(NSURL *url) { return [NSFileManager.defaultManager fileExistsAtPath:url.path]; }

// Solo en la app y antes de que Telegram abra sus datos. Mueve telegram-data a la carpeta compartida
// (un cambio de nombre: no copia ni borra) y deja un enlace en el sitio viejo, para que todo siga
// en su lugar si algun dia se quita este dylib. Devuelve nil si hay que seguir usando la de antes.
static NSURL *Prepare(NSString *group, NSURL *dest) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *ready = [dest URLByAppendingPathComponent:kReady];
    if (Exists(ready)) {
        gResult = @"Listo: la app y las extensiones usan la misma carpeta";
        return dest;
    }
    NSError *error = nil;
    if (![fm createDirectoryAtURL:dest withIntermediateDirectories:YES attributes:nil error:&error]) {
        gResult = [NSString stringWithFormat:@"No pude crear la carpeta compartida: %@", error.localizedDescription];
        return nil;
    }
    NSURL *oldData = [Previous(group) URLByAppendingPathComponent:kData isDirectory:YES];
    NSURL *newData = [dest URLByAppendingPathComponent:kData isDirectory:YES];
    NSString *oldType = oldData ? [fm attributesOfItemAtPath:oldData.path error:nil].fileType : nil;

    if (Exists(newData)) {
        // Se movio en un arranque anterior que no llego a terminar: los datos ya estan aqui.
        gResult = @"Listo: datos ya compartidos";
    } else if ([oldType isEqualToString:NSFileTypeDirectory]) {
        if (![fm moveItemAtURL:oldData toURL:newData error:&error]) {
            gResult = [NSString stringWithFormat:@"No pude mover los datos (siguen donde estaban): %@", error.localizedDescription];
            return nil;
        }
        gResult = @"Listo: datos pasados a la carpeta compartida";
    } else if (oldType) {
        gResult = @"Los datos de antes son un enlace que no reconozco; no toqué nada";
        return nil;
    } else {
        gResult = @"Listo: carpeta nueva (no había datos anteriores)";
    }
    if (oldData && !oldType) {
        // nada que enlazar
    } else if (oldData && ![fm attributesOfItemAtPath:oldData.path error:nil]) {
        [fm createSymbolicLinkAtURL:oldData withDestinationURL:newData error:nil];
    }
    [NSData.data writeToURL:ready atomically:YES];
    return dest;
}

static NSURL *hook_container(id self, SEL _cmd, NSString *group) {
    if (tDepth > 0) return gFirst(self, _cmd, group);
    if (![group isEqualToString:TelegramGroup()] || [Groups() containsObject:group]) {
        if (group && [Groups() containsObject:group]) gResult = @"Tu firma ya incluye el grupo de Telegram; no hizo falta cambiar nada";
        return Previous(group);
    }
    NSURL *root = SharedRoot();
    if (!root) {
        gResult = Groups().count ? @"La firma tiene App Groups, pero iOS no da acceso a su carpeta" : @"Esta firma no tiene App Groups: las extensiones no pueden funcionar";
        return Previous(group);
    }
    NSURL *dest = [root URLByAppendingPathComponent:group isDirectory:YES];
    if (IsExtension()) {
        if (Exists([dest URLByAppendingPathComponent:kReady])) {
            Log(@"encontró la carpeta compartida");
            return dest;
        }
        Log([NSString stringWithFormat:@"no hay datos para %@ (abre primero la app)", group]);
        return Previous(group);
    }
    static NSMutableDictionary<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary new]; });
    @synchronized (cache) {
        // La decision del primer uso vale para toda la sesion: nunca cambiar de carpeta con datos abiertos.
        if (!cache[group]) cache[group] = Prepare(group, dest) ?: (id)NSNull.null;
        return cache[group] == NSNull.null ? Previous(group) : cache[group];
    }
}

static void InstallHook(void) {
    Method m = class_getInstanceMethod(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:));
    IMP current = method_getImplementation(m);
    if (current == (IMP)hook_container) return;
    gNext = (ContainerIMP)current;
    if (!gFirst) gFirst = gNext;
    method_setImplementation(m, (IMP)hook_container);
}

// Se ejecuta cuando ya cargaron todos los dylibs y justo antes de que arranque Telegram:
// si otro tweak se engancho encima, aqui se vuelve a poner este.
static void (*orig_setDelegate)(id, SEL, id);
static void hook_setDelegate(id self, SEL _cmd, id delegate) {
    InstallHook();
    orig_setDelegate(self, _cmd, delegate);
}

#pragma mark - Informe

static NSString *Report(void) {
    NSMutableArray *plugins = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:NSBundle.mainBundle.builtInPlugInsPath ?: @"" error:nil]) {
        if ([name hasSuffix:@".appex"]) [plugins addObject:name.stringByDeletingPathExtension];
    }
    NSURL *file = [SharedRoot() URLByAppendingPathComponent:@"extension.txt"];
    NSString *last = file ? [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] : nil;
    return [NSString stringWithFormat:@"%@\n\nApp Groups de la firma: %lu\nExtensiones en la app: %@\nÚltimo uso: %@",
            gResult, (unsigned long)Groups().count,
            plugins.count ? [plugins componentsJoinedByString:@", "] : @"ninguna (el IPA no las trae o la firma las quitó)",
            last ?: @"todavía ninguno"];
}

static UIWindow *gWindow;

static void ShowReport(void) {
    if (gWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
    }
    gWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gWindow.windowLevel = UIWindowLevelAlert + 9;
    gWindow.rootViewController = [UIViewController new];
    gWindow.rootViewController.view.backgroundColor = UIColor.clearColor;
    gWindow.hidden = NO;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Extensiones AZA" message:Report() preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        gWindow.hidden = YES;
        gWindow = nil;
    }]];
    [gWindow.rootViewController presentViewController:a animated:YES completion:nil];
}

@interface AZAExtGesture : NSObject <UIGestureRecognizerDelegate>
@end
@implementation AZAExtGesture
- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) ShowReport();
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;
}
@end

static void AppActive(void) {
    static AZAExtGesture *target;
    static char kAdded;
    if (!target) target = [AZAExtGesture new];
    UIApplication *app = UIApplication.sharedApplication;
    UIWindow *window = [app.delegate respondsToSelector:@selector(window)] ? app.delegate.window : nil;
    if (!window) window = app.windows.firstObject;
    if (window && !objc_getAssociatedObject(window, &kAdded)) {
        objc_setAssociatedObject(window, &kAdded, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        g.numberOfTouchesRequired = 4;   // tres dedos es el menu de notificaciones
        g.minimumPressDuration = 0.8;
        g.cancelsTouchesInView = NO;
        g.delegate = target;
        [window addGestureRecognizer:g];
    }
    // Una sola vez tras instalar; despues, con cuatro dedos.
    if (![NSUserDefaults.standardUserDefaults boolForKey:kShown]) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:kShown];
        ShowReport();
    }
}

__attribute__((constructor)) static void AZAExtInit(void) {
    @autoreleasepool {
        // MTContext es la clase de red de Telegram: si no esta, esta app no es Telegram.
        if (!IsExtension() && !objc_getClass("MTContext")) {
            NSLog(@"[AZAExt] esta app no es Telegram; no hago nada");
            return;
        }
        InstallHook();
        if (IsExtension()) {
            Log([NSString stringWithFormat:@"se abrió (%lu App Groups)", (unsigned long)Groups().count]);
            return;
        }
        Method m = class_getInstanceMethod(UIApplication.class, @selector(setDelegate:));
        orig_setDelegate = (void (*)(id, SEL, id))method_getImplementation(m);
        method_setImplementation(m, (IMP)hook_setDelegate);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ AppActive(); });
        }];
    }
}

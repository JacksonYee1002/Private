//
// inject.m —— 小白版注入 + 自校验示例
// 编译成 vi_inject.dylib，注入到自己的 App 里，启动时会：
//   1) 打印日志
//   2) 把 App 包里 41 个资源文件逐个算 SHA-256 和 vi_expect.h 里的期望值比对
//   3) 弹一个窗告诉你结果（几项通过、有没有被改）
//
// 编译（macOS）：
//   xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=15.0 -fobjc-arc \
//       -dynamiclib inject.m -o vi_inject.dylib \
//       -framework Foundation -framework UIKit -isysroot "$(xcrun -sdk iphoneos --show-sdk-path)"
//   codesign -s - --force vi_inject.dylib
//
// 不想在 Mac 上折腾：把 inject.m 和 vi_expect.h 传到 GitHub 仓库，用附带的
// .github/workflows/build.yml 点一下 Actions，直接下载编译好的 dylib。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#include "vi_expect.h"

static NSString *vi_sha256(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

// 遍历 vi_expect.h 里的数组，返回 (通过数, 失败路径列表)
static void vi_check_all(int *passed, NSMutableArray<NSString *> *failed) {
    NSString *root = [NSBundle mainBundle].bundlePath;
    *passed = 0;
    for (int i = 0; i < VI_EXPECT_COUNT; i++) {
        NSString *rel = [NSString stringWithUTF8String:vi_expect[i].path];
        NSString *want = [NSString stringWithUTF8String:vi_expect[i].sha];
        NSString *full = [root stringByAppendingPathComponent:rel];
        NSString *got = vi_sha256(full);
        if (got && [got isEqualToString:want]) {
            (*passed)++;
        } else {
            [failed addObject:rel];
        }
    }
}

static void vi_show_alert(NSString *title, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = UIApplication.sharedApplication.keyWindow;
        if (!win) win = UIApplication.sharedApplication.windows.firstObject;
        UIViewController *vc = win.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        if (!vc) return;
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:title
                                                 message:message
                                          preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [vc presentViewController:alert animated:YES completion:nil];
    });
}

// 构造器：dylib 被 dyld 加载时会自动执行，不需要任何入口调用
__attribute__((constructor))
static void vi_on_load(void) {
    @autoreleasepool {
        NSLog(@"[VI] 注入成功，dylib 已加载");

        int passed = 0;
        NSMutableArray<NSString *> *failed = [NSMutableArray array];
        vi_check_all(&passed, failed);

        NSString *result;
        if (failed.count == 0) {
            result = [NSString stringWithFormat:@"%d/%d 个资源文件全部匹配 ✅", passed, VI_EXPECT_COUNT];
        } else {
            result = [NSString stringWithFormat:@"%d/%d 通过，以下文件被改动或缺失：\n%@",
                      passed, VI_EXPECT_COUNT, [failed componentsJoinedByString:@"\n"]];
        }
        NSLog(@"[VI] %@", result);

        // 等 App 界面起来（约 3 秒）再弹窗，避免 constructor 太早拿不到窗口
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            vi_show_alert(@"VI 自校验", result);
        });
    }
}

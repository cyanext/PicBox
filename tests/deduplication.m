#import <Cocoa/Cocoa.h>

// Exercise the app's reader and writer with a private pasteboard and a temporary home.
static NSString *testHome;
#define NSHomeDirectory() testHome
#define main picboxEntryPoint
#import "../src/main.m"
#undef main
#undef NSHomeDirectory

@interface AppDelegate (StorageTest)
- (void)waitForWrites;
@end

@implementation AppDelegate (StorageTest)
- (void)waitForWrites {
    dispatch_sync(_storageQueue, ^{});
}
@end

@interface TestApp : AppDelegate
@property BOOL failNextWrite;
@end

@implementation TestApp
- (void)addCard:(NSURL *)url image:(NSImage *)img {}

- (NSURL *)save:(NSData *)data ext:(NSString *)ext {
    if (self.failNextWrite) {
        self.failNextWrite = NO;
        return nil;
    }
    return [super save:data ext:ext];
}
@end

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        [NSException raise:@"DeduplicationTestFailure" format:@"%@", message];
    }
}

static NSData *onePixelPNG(unsigned char red, unsigned char blue) {
    NSBitmapImageRep *image = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:1 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    unsigned char *pixel = image.bitmapData;
    pixel[0] = red;
    pixel[1] = 0;
    pixel[2] = blue;
    pixel[3] = 255;
    return [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static void copyPNG(TestApp *app, NSPasteboard *pb, NSData *data) {
    [pb clearContents];
    require([pb setData:data forType:NSPasteboardTypePNG], @"Could not write PNG to test pasteboard");
    require([app readPasteboard:pb], @"App did not process PNG");
}

static void expectImages(TestApp *app, NSArray<NSData *> *expected, NSString *step) {
    [app waitForWrites];
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:saveDirPath() error:nil];
    // Timestamp first, then PicBox's numeric suffix for saves in the same second.
    files = [files sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [a.stringByDeletingPathExtension compare:b.stringByDeletingPathExtension options:NSNumericSearch];
    }];
    NSMutableArray *contents = [NSMutableArray array];
    for (NSString *file in files) {
        [contents addObject:[NSData dataWithContentsOfFile:[saveDirPath() stringByAppendingPathComponent:file]]];
    }
    require([contents isEqualToArray:expected], [NSString stringWithFormat:@"%@ — unexpected saved files: %@", step, files]);
    printf("PASS %s\n", step.UTF8String);
}

static void runCases(NSPasteboard *pb) {
    NSData *a = onePixelPNG(255, 0);
    NSData *b = onePixelPNG(0, 255);
    require(a.length && b.length && ![a isEqualToData:b], @"Expected two distinct PNG fixtures");
    TestApp *app = [TestApp new];
    [app startImageStorage];
    copyPNG(app, pb, a);
    copyPNG(app, pb, a);
    expectImages(app, @[a], @"Consecutive A");

    [pb clearContents];
    require([pb setString:@"text" forType:NSPasteboardTypeString], @"Could not write text");
    require([app readPasteboard:pb], @"App did not process text");
    [NSThread sleepForTimeInterval:5.5];
    copyPNG(app, pb, a);
    expectImages(app, @[a], @"Text, then A after the old five-second window");

    app.failNextWrite = YES;
    copyPNG(app, pb, b);
    expectImages(app, @[a], @"Failed B write");
    copyPNG(app, pb, b);
    copyPNG(app, pb, b);
    copyPNG(app, pb, a);
    expectImages(app, @[a, b, a], @"Retry B, duplicate B, then A");

    NSURL *file = [NSURL fileURLWithPath:[testHome stringByAppendingPathComponent:@"A.png"]];
    require([a writeToURL:file atomically:YES], @"Could not create input file");
    [app store:nil file:file];
    expectImages(app, @[a, b, a], @"Same PNG from a file");

    app = [TestApp new];
    [app startImageStorage];
    copyPNG(app, pb, a);
    expectImages(app, @[a, b, a], @"Restore A after restart");
    copyPNG(app, pb, b);
    expectImages(app, @[a, b, a, b], @"New B after restart");
}

int main(void) {
    @autoreleasepool {
        testHome = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSPasteboard *pb = [NSPasteboard pasteboardWithUniqueName];
        @try {
            runCases(pb);
        } @catch (NSException *exception) {
            fprintf(stderr, "%s\n", exception.reason.UTF8String);
            return 1;
        } @finally {
            [pb releaseGlobally];
            [NSFileManager.defaultManager removeItemAtPath:testHome error:nil];
        }
    }
    return 0;
}

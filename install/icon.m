// Draws the app icon: icon <folder.iconset>
#import <Cocoa/Cocoa.h>
int main(int c, char **v) {
    @autoreleasepool {
        for (int s = 16; s <= 1024; s *= 2) {
            NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:s pixelsHigh:s bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:r];
            NSAffineTransform *t = [NSAffineTransform transform]; [t scaleBy:s / 1024.0]; [t concat];
            [[NSColor colorWithSRGBRed:.07 green:.10 blue:.18 alpha:1] setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824) xRadius:185 yRadius:185] fill];
            NSBezierPath *ball = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(252, 252, 520, 520)]; [[NSColor colorWithWhite:.96 alpha:1] setFill]; [ball fill]; [ball addClip];
            [[NSColor colorWithSRGBRed:.86 green:.24 blue:.24 alpha:1] setStroke];
            for (int k = 0; k < 2; k++) { NSBezierPath *a = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(k ? 652 : -148, 252, 520, 520)]; a.lineWidth = 30; CGFloat d[] = { 34, 22 }; [a setLineDash:d count:2 phase:0]; [a stroke]; }
            NSData *png = [r representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; NSString *d = @(v[1]);
            if (s <= 512) [png writeToFile:[d stringByAppendingFormat:@"/icon_%dx%d.png", s, s] atomically:YES];
            if (s >= 32) [png writeToFile:[d stringByAppendingFormat:@"/icon_%dx%d@2x.png", s / 2, s / 2] atomically:YES];
        }
    }
}

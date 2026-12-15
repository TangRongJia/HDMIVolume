#import <AppKit/AppKit.h>

static NSColor *color(int rgb) {
    return [NSColor colorWithSRGBRed:((rgb>>16)&255)/255.0 green:((rgb>>8)&255)/255.0
                               blue:(rgb&255)/255.0 alpha:1];
}
static NSBezierPath *box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r) {
    return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,y,w,h) xRadius:r yRadius:r];
}
int main(void) { @autoreleasepool {
    NSArray *types = @[@"icp4", @"ic11", @"icp5", @"ic12", @"ic07", @"ic13", @"ic08", @"ic14", @"ic09", @"ic10"];
    NSUInteger index = 0;
    NSMutableData *icons = [NSMutableData dataWithBytes:"icns\0\0\0\0" length:8];
    for (int size=16; size<=512; size*=2) for(int scale=1; scale<=2; scale++) @autoreleasepool {
        if (size == 64) continue;
        int px = size*scale;
        NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:px
            pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:image];
        NSAffineTransform *t = [NSAffineTransform transform];
        [t scaleBy:px/1024.0];
        [t concat];
        NSGradient *bg = [[NSGradient alloc] initWithStartingColor:color(0x172977) endingColor:color(0x089fb9)];
        [bg drawInBezierPath:box(94,94,836,836,185) angle:70];
        NSBezierPath *screen = box(218,352,588,376,56);
        screen.lineWidth = 46;
        [NSColor.whiteColor setStroke];
        [screen stroke];
        [NSColor.whiteColor setFill];
        [box(376,232,272,44,22) fill];
        [box(490,258,44,82,12) fill];
        int heights[] = {70,142,234,108,172,76};
        [color(0x87ffee) setFill];
        for(int i=0;i<6;i++) [box(318+70*i,540-heights[i]/2,38,heights[i],19) fill];
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (!png) return 1;
        uint32_t length = CFSwapInt32HostToBig((uint32_t)png.length + 8);
        [icons appendData:[types[index++] dataUsingEncoding:NSASCIIStringEncoding]];
        [icons appendBytes:&length length:4];
        [icons appendData:png];
    }
    uint32_t total = CFSwapInt32HostToBig((uint32_t)icons.length);
    [icons replaceBytesInRange:NSMakeRange(4,4) withBytes:&total];
    return [icons writeToFile:@"Volume.icns" atomically:YES] ? 0 : 1;
}}

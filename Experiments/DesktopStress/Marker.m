// Only reduce a 240 x 40 point synthetic target to six bits. Use the
// acknowledged drawable's source, never the latest decoded buffer.
int ReadMarker(id<CompanionDesktopVideoSurface> surface, UIImage *frame, double width) {
    double scale = frame ? CGImageGetWidth(frame.CGImage) / width : 2;
    CGRect rect = CGRectMake(200 * scale, 240 * scale, 240 * scale, 40 * scale);
    UIImage *image = [surface snapshotForCrop:rect maximumDimension:120];
    CGImageRef pixels = image ? CGImageRetain(image.CGImage) :
        (frame ? CGImageCreateWithImageInRect(frame.CGImage, rect) : NULL);
    if (!pixels) return -1;
    unsigned char row[60] = {0};
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(row, 60, 1, 8, 60, gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) { CGImageRelease(pixels); return -1; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, 60, 1), pixels);
    CGContextRelease(ctx);
    CGImageRelease(pixels);
    int bits = 0;
    for (int i=0; i<6; ++i) {
        int luma = row[10*i+5];
        if (luma > 180) bits |= 1 << i;
        else if (luma > 70) return -1;
    }
    return (bits & 3) == 1 ? bits >> 2 : -1;
}

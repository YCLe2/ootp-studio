#import "Draw.h"
#include "photo.h"


NSColor *tier(int v) {   // a 20-80 rating: a colour per ten points above and below the average
    return v >= 70 ? tone(TONE_TIER70) : v >= 60 ? tone(TONE_TIER60) : v >= 50 ? tone(TONE_TIER50) : v >= 40 ? tone(TONE_TIER40) : v > 0 ? tone(TONE_TIER20) : C_FAINT;
}
CGFloat text(NSString *s, NSRect r, CGFloat size, NSFontWeight w, NSColor *c, NSTextAlignment a) {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = a; ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *at = @{ NSFontAttributeName: [NSFont systemFontOfSize:size weight:w], NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: ps };
    [s drawInRect:r withAttributes:at];
    return ceil([s sizeWithAttributes:at].width);
}
CGFloat wrap(NSString *s, CGFloat x, CGFloat y, CGFloat w, CGFloat size, NSColor *c) {   // returns the height it took
    NSDictionary *at = @{ NSFontAttributeName: [NSFont systemFontOfSize:size], NSForegroundColorAttributeName: c };
    NSRect b = [s boundingRectWithSize:NSMakeSize(w, 400) options:NSStringDrawingUsesLineFragmentOrigin attributes:at];
    [s drawWithRect:NSMakeRect(x, y, w, ceil(b.size.height) + 2) options:NSStringDrawingUsesLineFragmentOrigin attributes:at];
    return ceil(b.size.height);
}
void pill(NSRect r, CGFloat radius, NSColor *fill, NSColor *edge) {
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:radius yRadius:radius];
    if (fill) { [fill setFill]; [p fill]; }
    if (edge) { [edge setStroke]; p.lineWidth = 1; [p stroke]; }
}
NSRect card(CGFloat x, CGFloat y, CGFloat w, CGFloat h, NSString *title) {   // returns the area under the title
    pill(NSMakeRect(x, y, w, h), ROUND, N_CARD, N_EDGE);
    if (title) text(title, NSMakeRect(x + 14, y + 10, w - 28, 20), 13.5, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft);
    return NSMakeRect(x + 14, y + 38, w - 28, h - 48);
}
void chip(int v, CGFloat x, CGFloat y) {
    pill(NSMakeRect(x, y, CHIP_W, CHIP_H), 5, [tier(v) colorWithAlphaComponent:.15], [tier(v) colorWithAlphaComponent:.6]);
    text(v ? @(v).stringValue : @"-", NSMakeRect(x, y + 1.5, CHIP_W, 16), 12, NSFontWeightBold, tier(v), NSTextAlignmentCenter);
}
void bar(NSRect r, double share, NSColor *c) {
    pill(r, r.size.height / 2, N_TRACK, nil);
    if (share > 0) pill(NSMakeRect(r.origin.x, r.origin.y, fmax(r.size.height, r.size.width * fmin(1, share)), r.size.height), r.size.height / 2, c, nil);
}
double scale20(double v) { return (v - 20) / 60; }   // 20-80 as a share of the bar
NSString *num(double v, NSString *fmt) { return isnan(v) ? @"-" : [NSString stringWithFormat:fmt, v]; }
NSString *rate3(double v) { NSString *s = num(v, @"%.3f"); return [s hasPrefix:@"0"] ? [s substringFromIndex:1] : s; }
NSString *spot_short(int pos, int role) {
    static NSString *const n[] = { @"-", @"P", @"C", @"1B", @"2B", @"3B", @"SS", @"LF", @"CF", @"RF", @"DH" };
    return pos == 1 ? (role == 11 ? @"SP" : role == 13 ? @"CL" : @"RP") : pos >= 0 && pos <= 10 ? n[pos] : @"-";
}
NSString *short_pos(const Profile *p) { return spot_short(p->pitcher ? 1 : p->pos, p->role); }
NSString *hand(int h) { return h == 1 ? @"우" : h == 2 ? @"좌" : h == 3 ? @"양" : @"-"; }
CGFloat text_width(NSString *s, CGFloat size, NSFontWeight w) { return ceil([s sizeWithAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:size weight:w] }].width); }
CGFloat tag_width(NSString *s) { return text_width(s, 11, NSFontWeightSemibold) + 14; }
CGFloat tag(NSString *s, CGFloat x, CGFloat mid, NSColor *c, CGFloat radius, CGFloat most) {
    CGFloat w = fmin(tag_width(s), most); pill(NSMakeRect(x, mid - TAG_H / 2, w, TAG_H), fmin(radius, TAG_H / 2), [c colorWithAlphaComponent:.16], [c colorWithAlphaComponent:.5]);
    text(s, NSMakeRect(x + 7, mid - 7.5, w - 8, 15), 11, NSFontWeightSemibold, c, NSTextAlignmentLeft); return w;
}
void symbol(NSString *name, NSRect r, CGFloat points, NSColor *c) {
    NSImage *im = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:points weight:NSFontWeightMedium]];
    if (!im) return;
    NSSize s = im.size;
    NSImage *t = [NSImage imageWithSize:s flipped:NO drawingHandler:^BOOL(NSRect q) { [im drawInRect:q]; [c set]; NSRectFillUsingOperation(q, NSCompositingOperationSourceAtop); return YES; }];
    [t drawInRect:NSMakeRect(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2, s.width, s.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}

NSString *save_images(NSString *save) {
    if (!save.length) return nil;
    if (![save hasSuffix:@".lg"]) save = [save stringByAppendingString:@".lg"];
    return [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:
        @"Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games/%@/news/html/images", save.lastPathComponent]];
}
static NSString *photo_path(const Profile *p) { return p->id ? [save_images(S(p->save)) stringByAppendingPathComponent:[NSString stringWithFormat:@"person_pictures/player_%d.png", p->id]] : nil; }

NSImage *player_photo(const Profile *p, BOOL *large) {
    char path[1200]; *large = p->id > 0 && photo_large(p->id, path, sizeof path);
    NSString *file = *large ? S(path) : photo_path(p);
    return file ? [[NSImage alloc] initWithContentsOfFile:file] : nil;
}
void draw_photo(NSImage *photo, NSRect r, CGFloat radius) {
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] addClip];
    [[[NSGradient alloc] initWithStartingColor:tone(TONE_PHOTO) endingColor:C_CALLOUT] drawInRect:r angle:90];
    NSImageRep *rep = photo.representations.firstObject;
    if (rep.pixelsWide > 0) {   // as wide as the frame; the cap starts below the frame's top, the shirt runs out of it
        CGFloat h = r.size.width * rep.pixelsHigh / rep.pixelsWide;
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
        [photo drawInRect:NSMakeRect(r.origin.x, fmax(r.origin.y + 4, NSMaxY(r) - h), r.size.width, h) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    } else {
        CGFloat k = r.size.width / 140; [N_EDGE setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(r) - 32 * k, NSMinY(r) + 38 * k, 64 * k, 68 * k)] fill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(r) - 60 * k, NSMinY(r) + 114 * k, 120 * k, 120 * k)] fill];
    }
    [NSGraphicsContext restoreGraphicsState];
}
bool season_line(const ProfileSeason *s, char *out, size_t cap) {
    out[0] = 0;
    if (s->pitching ? !s->pit.outs : !s->pa) return false;
    if (s->pitching) { PitRate r = pit_rate(&s->pit); snprintf(out, cap, "%d-%d, %s%s", s->w, s->l, num(r.era, @"ERA %.2f").UTF8String, s->s ? [NSString stringWithFormat:@", %dSV", s->s].UTF8String : [NSString stringWithFormat:@", %dK", s->pit.k].UTF8String); }
    else { BatRate r = bat_rate(&s->bat); snprintf(out, cap, "%s, %dHR, OPS %s", rate3(r.avg).UTF8String, s->bat.hr, rate3(r.obp + r.slg).UTF8String); }
    return true;
}

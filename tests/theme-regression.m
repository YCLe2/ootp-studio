// The two themes: every text colour reads on every surface, colours follow a switch, and the pick is remembered.
#import "ui/Theme.h"
static double channel(double c) { return c <= .03928 ? c / 12.92 : pow((c + .055) / 1.055, 2.4); }
static NSColor *now(NSColor *c) { __block NSColor *r; [NSApp.effectiveAppearance performAsCurrentDrawingAppearance:^{ r = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }]; return r; }
static double light_of(NSColor *c) { c = now(c); return .2126 * channel(c.redComponent) + .7152 * channel(c.greenComponent) + .0722 * channel(c.blueComponent); }
static double contrast(NSColor *a, NSColor *b) { double x = light_of(a), y = light_of(b); return (fmax(x, y) + .05) / (fmin(x, y) + .05); }
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication]; int bad = 0;
        static const Tone words[] = { TONE_INK, TONE_SLATE, TONE_MUTED, TONE_SELECT, TONE_POT, TONE_GOOD, TONE_BAD, TONE_VIOLET, TONE_ORANGE, TONE_TIER70, TONE_TIER60, TONE_TIER50, TONE_TIER40, TONE_TIER20, TONE_TOP, TONE_LOW };
        static const Tone under[] = { TONE_PAGE, TONE_SIDEBAR, TONE_CARD, TONE_CALLOUT, TONE_RAISED, TONE_ACTIVE };
        for (int dark = 0; dark < 2; dark++) {
            theme_show(dark);
            if (theme_dark() != dark) { printf("FAIL the theme did not change\n"); bad++; }
            for (size_t i = 0; i < sizeof words / sizeof *words; i++) for (size_t j = 0; j < sizeof under / sizeof *under; j++) {
                double c = contrast(tone(words[i]), tone(under[j])); if (c < 4.5) { printf("FAIL %s: text %d on %d is %.2f\n", dark ? "dark" : "light", words[i], under[j], c); bad++; }   // WCAG AA
            }
            double b = contrast(NSColor.whiteColor, C_PRIMARY); if (b < 4.5) { printf("FAIL white on a button is %.2f\n", b); bad++; }
        }
        NSColor *kept = C_PAGE, *thin = [C_SELECT colorWithAlphaComponent:.2];
        theme_show(true); double p = light_of(kept), t = light_of(thin); theme_show(false);
        if (!(light_of(kept) > p + .5) || light_of(thin) == t) { printf("FAIL a kept colour does not follow the switch\n"); bad++; }
        theme_pick(false); theme_show(true); theme_start(); if (theme_dark()) { printf("FAIL light was not remembered\n"); bad++; }
        theme_pick(true); theme_show(false); theme_start(); if (!theme_dark()) { printf("FAIL dark was not remembered\n"); bad++; }
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"OOTP27EditorTheme"]; theme_start(); if (!theme_dark()) { printf("FAIL not dark at first\n"); bad++; }
        printf(bad ? "theme: %d failed\n" : "theme: ok\n", bad); return bad != 0;
    }
}

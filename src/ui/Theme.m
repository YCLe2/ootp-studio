#import "Theme.h"

static const struct { uint32_t dark, light; } palette[TONE_COUNT] = {
    [TONE_PAGE]       = { 0x181716, 0xf3f2ef }, [TONE_SIDEBAR]    = { 0x1c1b1a, 0xf9f8f6 },
    [TONE_CARD]       = { 0x211f1e, 0xfcfbfa }, [TONE_CALLOUT]    = { 0x242321, 0xfcfbfa },
    [TONE_SOFT]       = { 0x2c2a28, 0xe9e7e3 }, [TONE_RAISED]     = { 0x302e2c, 0xebe9e5 },
    [TONE_HAIR]       = { 0x3a3835, 0xd6d3cd }, [TONE_ACTIVE]     = { 0x2a3136, 0xe1ebf3 },
    [TONE_INK]        = { 0xdedede, 0x2b2927 }, [TONE_SLATE]      = { 0xc2c0bc, 0x45423e },
    [TONE_MUTED]      = { 0x9c9893, 0x66625d }, [TONE_FAINT]      = { 0x716d68, 0x97928b },
    [TONE_SELECT]     = { 0x7ab8e0, 0x1f6490 }, [TONE_PRIMARY]    = { 0x35759d, 0x2f739c },
    [TONE_POT]        = { 0xe6b95c, 0x855800 }, [TONE_GOOD]       = { 0x5cbf8f, 0x1a7147 },
    [TONE_BAD]        = { 0xee7f84, 0xb0353d }, [TONE_VIOLET]     = { 0xa89bf0, 0x5b48bd },
    [TONE_ORANGE]     = { 0xe8944f, 0xa34f0e },
    [TONE_TIER70]     = { 0x74b0f0, 0x1d5cae }, [TONE_TIER60]     = { 0x4fc4b7, 0x0a6e65 },
    [TONE_TIER50]     = { 0x79c974, 0x38731f }, [TONE_TIER40]     = { 0xe6b95c, 0x855800 },
    [TONE_TIER20]     = { 0xec8d84, 0xad3f36 }, [TONE_TOP]        = { 0xf0796f, 0xb8352d },
    [TONE_LOW]        = { 0x76acf0, 0x2a68ba },
    [TONE_GRASS]      = { 0x1d3029, 0xd9e8dc }, [TONE_GRASS_EDGE] = { 0x2c5042, 0xa6c9b0 },
    [TONE_DIRT]       = { 0x3a3324, 0xefe3cb }, [TONE_DIRT_EDGE]  = { 0x6b5c38, 0xcdb688 },
    [TONE_PHOTO]      = { 0x3e3c39, 0xd5d1ca }, [TONE_SCALE]      = { 0x7a5c10, 0xe9d9ab },
};
static NSString *const key = @"OOTP27EditorTheme", *const light_name = @"light";

static bool dark_in(NSAppearance *a) { return [[a bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqual:NSAppearanceNameDarkAqua]; }
NSColor *tone(Tone t) {
    static NSColor *made[TONE_COUNT];
    if (!made[t]) made[t] = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        uint32_t v = dark_in(a) ? palette[t].dark : palette[t].light;
        return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1];
    }];
    return made[t];
}
NSColor *mix(NSColor *a, NSColor *b, CGFloat share_b) {
    NSColorSpace *s = NSColorSpace.sRGBColorSpace;
    return [[a colorUsingColorSpace:s] blendedColorWithFraction:share_b ofColor:[b colorUsingColorSpace:s]];
}
void theme_resolve(NSView *v, void (^set)(void)) { [v.effectiveAppearance performAsCurrentDrawingAppearance:set]; }
bool theme_dark(void) { return dark_in(NSApp.effectiveAppearance); }
void theme_show(bool dark) { NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]; }
void theme_start(void) { theme_show(![[NSUserDefaults.standardUserDefaults stringForKey:key] isEqual:light_name]); }
void theme_pick(bool dark) { theme_show(dark); [NSUserDefaults.standardUserDefaults setObject:dark ? @"dark" : light_name forKey:key]; }

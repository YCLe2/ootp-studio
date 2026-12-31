#include "learner.h"
#include "../core.h"
#include "../planning/season.h"
#include "clubbook.h"
#import <Foundation/Foundation.h>
#include <limits.h>
#include <stdatomic.h>
#include <sys/stat.h>

enum { LEARNED = 4, KIN = 4 };   // the file's version: another way of learning, or another shape, is learned afresh; how many other saves are listened to
typedef struct { int version, size, season, from, until; off_t bytes; struct timespec modified; DevFit fit; struct DevNet net; LearnNote note; } Kept;
static struct DevNet current;    // the one in use
static atomic_bool busy, fresh;

static void place(const char *notes, char *out, size_t cap) { snprintf(out, cap, "%s.learned", notes); }
bool learner_ready(void) { return atomic_load(&fresh); }
bool learner_get(const char *notes, int season, int today, DevFit *fit, LearnNote *note, int *until) {
    atomic_store(&fresh, false);
    char path[1300]; struct stat st; place(notes, path, sizeof path); if (stat(notes, &st)) return false;
    Kept *k = malloc(sizeof *k); FILE *f = k ? fopen(path, "r") : NULL; bool ok = f && fread(k, sizeof *k, 1, f) == 1; if (f) fclose(f);
    ok = ok && k->version == LEARNED && k->size == (int)sizeof *k && k->season == season && today >= k->from && today < k->until && k->bytes == st.st_size &&
         k->modified.tv_sec == st.st_mtimespec.tv_sec && k->modified.tv_nsec == st.st_mtimespec.tv_nsec && k->fit.ok;
    if (ok) { current = k->net; *fit = k->fit; fit->net = k->note.share > 0 ? &current : NULL; *note = k->note; *until = k->until; }
    free(k); return ok;
}

// The other saves' notes, the longest first; those of the same kind of league (the KBO is rated on its own scale) before the rest.
static NSArray<NSString *> *kin(NSString *own) {
    NSString *dir = own.stringByDeletingLastPathComponent, *kind = own.pathExtension; NSMutableArray *found = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *e = name.pathExtension, *path = [dir stringByAppendingPathComponent:name]; if (([e isEqual:@"ratings"] || [e isEqual:@"kbo-ratings"]) && ![name isEqual:own.lastPathComponent]) [found addObject:path];
    }
    NSDictionary *(^facts)(NSString *) = ^(NSString *p) { return [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil] ?: @{}; };
    [found sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        BOOL x = [a.pathExtension isEqual:kind], y = [b.pathExtension isEqual:kind]; if (x != y) return x ? NSOrderedAscending : NSOrderedDescending;
        return [@(facts(b).fileSize) compare:@(facts(a).fileSize)];
    }];
    return found;
}
static const int *gone; static int ngone;   // only the one job under way reads them
static int gone_in(int id) { return id >= 0 && id < ngone ? gone[id] : 0; }
void learner_start(const char *notes, int season, int today, Ratings own, const int *retired, int nretired) {
    if (atomic_exchange(&busy, true)) { free(own.rows); free((void *)retired); return; }
    struct stat st; if (stat(notes, &st)) { free(own.rows); free((void *)retired); atomic_store(&busy, false); return; }
    NSString *mine = @(notes); gone = retired; ngone = retired ? nretired : 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ @autoreleasepool {
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); LearnPool *P = learn_pool(); int heard = 0; NSString *kind = nil;
        for (NSString *path in kin(mine)) {   // the other kind only where its own has nothing to teach
            if (heard == KIN || (kind && ![path.pathExtension isEqual:kind])) break;
            Ratings h = { 0 }; FILE *f = fopen(path.fileSystemRepresentation, "r"); if (!f) continue;
            if (ratings_read(f, INT_MAX, INT_MAX, &h) && learn_add(P, &h)) { heard++; kind = path.pathExtension; }
            fclose(f); free(h.rows);
        }
        Kept *k = calloc(1, sizeof *k);
        if (k && learn_growth(&k->fit, &k->net, &k->note, P, &own, season, gone_in)) {
            k->version = LEARNED; k->size = (int)sizeof *k; k->season = season; k->from = today; k->until = own.next_day; k->bytes = st.st_size; k->modified = st.st_mtimespec; k->fit.net = NULL;
            char path[1300]; place(mine.fileSystemRepresentation, path, sizeof path);
            model_keep(path, season, "", "before the next one was learned");
            if ([[NSData dataWithBytesNoCopy:k length:sizeof *k freeWhenDone:NO] writeToFile:@(path) atomically:YES]) { char note[160]; snprintf(note, sizeof note, "error %.4f -> %.4f, network share %.2f", k->note.plain, k->note.taught, k->note.share); model_keep(path, season, CLUB_ENGINE, note); atomic_store(&fresh, true); }
            LearnNote n = k->note;
            if (!n.own) ed_log("learn", "성장 예측 %.1f초: 이 세이브는 한 시즌이 지나야 배울 기록이 생겨, 다른 세이브 %d개의 %d건으로 만든 곡선을 써요", CFAbsoluteTimeGetCurrent() - t0, heard, n.other);
            else ed_log("learn", "성장 예측 학습 %.1f초: 이 세이브 %d건, 다른 세이브 %d개 %d건 · 처음 보는 선수 %d건의 오차 %.3f → %.3f (다른 세이브 %.0f%%) → %.3f (신경망 %.0f%%)",
                   CFAbsoluteTimeGetCurrent() - t0, n.own, heard, n.other, n.unseen, n.plain, n.blended, 100 * n.blend, n.taught, 100 * n.share);
        } else ed_log("learn", "성장 예측: 배울 시즌 간 기록이 아직 없어요");
        free(k); learn_free(P); free(own.rows); free((void *)gone); gone = NULL; ngone = 0; atomic_store(&busy, false);
    } });
}

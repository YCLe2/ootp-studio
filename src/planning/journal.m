#import "journal.h"
#include "../game.h"
#include "../store.h"
#include "../trade.h"
#include <pthread.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
// ---- decision log and execution journal ----------------------------------------------------
static pthread_mutex_t log_lock = PTHREAD_MUTEX_INITIALIZER;
NSString *trade_save_file(const char *save, const char *ext) {
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *c = (const unsigned char *)save; *c; c++) { h ^= *c; h *= 1099511628211ULL; }
    NSString *d = [NSString stringWithFormat:@"%@/trades", @(store_directory())];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return [NSString stringWithFormat:@"%@/%016llx%@", d, (unsigned long long)h, @(ext)];
}
static void append_line(NSString *path, NSDictionary *rec, bool durable) {
    NSData *line = [NSJSONSerialization dataWithJSONObject:rec options:0 error:NULL];
    if (!line) return;
    pthread_mutex_lock(&log_lock);
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        NSMutableData *d = [line mutableCopy]; [d appendBytes:"\n" length:1];
        (void)!write(fd, d.bytes, d.length);
        if (durable) fsync(fd);
        close(fd);
    }
    pthread_mutex_unlock(&log_lock);
}
void trade_log_append(const char *save, NSDictionary *rec) { append_line(trade_save_file(save, ".jsonl"), rec, false); }
// The files only grow, a line at a time, and every offer reads them through: what was read stays, and only new lines are parsed.
@interface JournalRead : NSObject { @public NSMutableArray *rows; ino_t file; off_t read; struct timespec changed; } @end
@implementation JournalRead @end
static off_t parse_lines(NSData *text, NSMutableArray *rows) {   // returns how much of it was whole lines
    const char *s = text.bytes, *end = s + text.length, *at = s;
    for (const char *nl; at < end && (nl = memchr(at, '\n', (size_t)(end - at))); at = nl + 1) {
        if (nl == at) continue;
        id v = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)at length:(NSUInteger)(nl - at) freeWhenDone:NO] options:0 error:NULL];
        if ([v isKindOfClass:NSDictionary.class]) [rows addObject:v];
    }
    return at - s;
}
NSArray *trade_read_lines(NSString *path) {
    static NSMutableDictionary<NSString *, JournalRead *> *known; NSArray *out = @[];
    pthread_mutex_lock(&log_lock);
    int fd = open(path.fileSystemRepresentation, O_RDONLY); struct stat st;
    if (fd >= 0 && !fstat(fd, &st)) {
        JournalRead *j = known[path]; bool same = j && j->file == st.st_ino && st.st_size >= j->read;
        if (same && st.st_size == j->read) same = !memcmp(&j->changed, &st.st_mtimespec, sizeof j->changed);   // rewritten in place
        if (!same) { j = [JournalRead new]; j->rows = [NSMutableArray array]; j->file = st.st_ino; if (!known) known = [NSMutableDictionary dictionary]; known[path] = j; }
        if (st.st_size > j->read) @autoreleasepool {
            NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(st.st_size - j->read)]; ssize_t got = pread(fd, d.mutableBytes, d.length, j->read);
            if (got > 0) { d.length = (NSUInteger)got; j->read += parse_lines(d, j->rows); }
        }
        j->changed = st.st_mtimespec; out = [j->rows copy];
    }
    if (fd >= 0) close(fd);
    pthread_mutex_unlock(&log_lock);
    return out;
}
char *trade_log_json(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL;
    if (!save) return NULL;
    @autoreleasepool {
        pthread_mutex_lock(&log_lock);
        NSString *text = [NSString stringWithContentsOfFile:trade_save_file(save, ".jsonl") encoding:NSUTF8StringEncoding error:NULL];
        pthread_mutex_unlock(&log_lock);
        if (!text.length) return NULL;
        NSMutableString *out = [NSMutableString stringWithString:@"["];
        BOOL first = YES;
        for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
            if (!l.length) continue;
            if (!first) [out appendString:@","];
            [out appendString:l]; first = NO;
        }
        [out appendString:@"]"];
        return strdup(out.UTF8String);
    }
}
// Execution journal (spec 14): one durable line per stage of an action, keyed by save + trade id +
// revision + decision. An action whose request went out without an observed result is uncertain:
// it is never sent again on its own.
NSString *trade_journal_last(const char *save, NSString *key) {
    NSString *last = nil;
    for (NSDictionary *r in trade_read_lines(trade_save_file(save, "-journal.jsonl"))) if ([r[@"key"] isEqual:key]) last = r[@"stage"];
    return last;
}
void trade_journal(const char *save, NSString *key, NSString *stage, NSDictionary *extra) {
    int y, m, d; g_date(&y, &m, &d);
    NSMutableDictionary *r = [@{ @"key": key, @"stage": stage, @"date": [NSString stringWithFormat:@"%04d-%02d-%02d", y, m, d],
                                 @"time": @((long long)time(NULL)) } mutableCopy];
    if (extra) [r addEntriesFromDictionary:extra];
    append_line(trade_save_file(save, "-journal.jsonl"), r, true);
}
